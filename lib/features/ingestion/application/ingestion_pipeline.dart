import '../../../core/clock.dart';
import '../../../core/hashing.dart';
import '../../../core/storage/document_store.dart';
import '../../accounts/data/accounts_repository.dart';
import '../../accounts/domain/bank_account.dart';
import '../../accounts/domain/credit_card.dart';
import '../../events/application/financial_event_processor.dart';
import '../../events/domain/financial_event_index_entry.dart';
import '../../events/domain/financial_event_type.dart';
import '../data/ingestion_repository.dart';
import '../domain/financial_message_parser.dart';
import '../domain/merchant_rules.dart';
import '../domain/message_filter.dart';
import '../domain/message_source.dart';
import '../domain/parsed_event.dart';
import '../domain/review_models.dart';
import 'event_classifier.dart';
import 'review_rules.dart';

enum IngestionOutcome {
  /// Every rule was certain; balances and aggregates were updated.
  applied,

  /// Stored in the index and waiting in the review queue.
  queuedForReview,

  /// This exact source message was processed before.
  duplicate,

  /// Another source already reported the same financial event.
  mergedAcrossSources,

  excludedOtp,
  excludedNonFinancial,

  /// Financial, but not understood. A failure marker was recorded.
  failed,

  /// A card statement was created.
  statementRecorded,
}

/// Processes one source message: filter, parse, normalise, deduplicate,
/// classify, reconcile and persist. Everything a message causes is written
/// in a single transaction, so processing a message twice, after a crash or
/// in an overlapping window, has no further effect.
class IngestionPipeline {
  IngestionPipeline({
    required this._store,
    required this._accounts,
    required this._repository,
    required this._processor,
    required this._clock,
    this.filter = const MessageFilter(),
    this.parser = const FinancialMessageParser(),
    this.classifier = const EventClassifier(),
  });

  /// Two sources report the same event at most this far apart.
  static const Duration crossSourceWindow = Duration(minutes: 15);

  /// Window used when one side only knows the day, as statements do.
  static const Duration dateOnlyWindow = Duration(hours: 36);

  /// A dividend recorded by hand and its bank credit may be days apart.
  static const Duration dividendWindow = Duration(days: 3);

  final DocumentStore _store;
  final AccountsRepository _accounts;
  final IngestionRepository _repository;
  final FinancialEventProcessor _processor;
  final Clock _clock;
  final MessageFilter filter;
  final FinancialMessageParser parser;
  final EventClassifier classifier;

  static String sourceReferenceHash(String sourceId, String nativeId) =>
      hashParts(['src', sourceId, nativeId]);

  Future<IngestionOutcome> process(
    MessageSource source,
    SourceMessage message,
  ) async {
    switch (filter.classify(message)) {
      case MessageRelevance.otp:
        return IngestionOutcome.excludedOtp;
      case MessageRelevance.nonFinancial:
        return IngestionOutcome.excludedNonFinancial;
      case MessageRelevance.financial:
        break;
    }
    final outcome = message.preParsed ?? parser.parse(message);
    final reference = sourceReferenceHash(source.sourceId, message.nativeId);
    return _store.runTransaction(
      (tx) => _record(tx, source, message, reference, outcome),
    );
  }

  Future<IngestionOutcome> _record(
    StoreTransaction tx,
    MessageSource source,
    SourceMessage message,
    String reference,
    ParseOutcome outcome,
  ) async {
    if (await _processor.eventOfSourceReference(tx, reference) != null) {
      return IngestionOutcome.duplicate;
    }
    final failure = await _repository.failure(reference, tx);
    if (failure?.status == FailureStatus.unsupported) {
      return IngestionOutcome.duplicate;
    }

    ProcessingFailure marker(String reason) =>
        failure?.copyWith(
          reason: reason,
          attempts: failure.attempts + 1,
          parserVersion: FinancialMessageParser.version,
        ) ??
        ProcessingFailure(
          id: reference,
          sourceId: source.sourceId,
          nativeId: message.nativeId,
          receivedAtUtc: message.receivedAtUtc,
          reason: reason,
          parserVersion: FinancialMessageParser.version,
        );

    switch (outcome) {
      case ParseFailure(:final reason):
        _repository.putFailure(tx, marker(reason));
        return IngestionOutcome.failed;
      case ParsedStatementOutcome(:final statement):
        final context = await _loadContext(tx);
        final card = context.cardByLast4(statement.cardLast4);
        if (card == null) {
          _repository.putFailure(tx, marker('statement_card_not_found'));
          return IngestionOutcome.failed;
        }
        if (failure != null) _repository.deleteFailure(tx, reference);
        return _recordStatement(tx, card, statement, context.statements);
      case ParsedEventOutcome(:final event):
        if (failure != null) _repository.deleteFailure(tx, reference);
        return _recordEvent(tx, source, reference, event);
    }
  }

  Future<IngestionOutcome> _recordStatement(
    StoreTransaction tx,
    CreditCard card,
    ParsedStatement statement,
    List<CreditCardStatement> existing,
  ) async {
    final id =
        'stmt-${hashParts([card.id, statement.dueDateUtc.toIso8601String(), statement.totalDueMinor]).substring(0, 24)}';
    if (existing.any((item) => item.id == id)) {
      return IngestionOutcome.duplicate;
    }
    _accounts.putStatement(
      tx,
      CreditCardStatement(
        id: id,
        creditCardId: card.id,
        statementDate: statement.statementDateUtc,
        dueDate: statement.dueDateUtc,
        totalDueMinor: statement.totalDueMinor,
        minimumDueMinor: statement.minimumDueMinor,
        currency: statement.currency,
      ),
    );
    return IngestionOutcome.statementRecorded;
  }

  Future<IngestionOutcome> _recordEvent(
    StoreTransaction tx,
    MessageSource source,
    String reference,
    ParsedEvent event,
  ) async {
    final context = await _loadContext(tx);
    final account = context.accountByLast4(event.accountLast4);
    final direction = event.isOutflow
        ? EventDirection.outflow
        : EventDirection.inflow;
    final referenceHash = event.reference == null
        ? null
        : hashParts(['ref', event.reference!.toUpperCase()]);
    final sameAmount = await _processor.sameAmount(
      tx,
      event.currency,
      event.amountMinor,
    );

    final classified = classifier.classify(
      event,
      context,
      oppositeLegs: account == null
          ? const []
          : _oppositeLegs(sameAmount, event, account, direction, context),
    );

    // Deduplicate: the same event reported again by another source, or the
    // second leg of a transfer that is already known.
    final twin =
        _twinByReference(sameAmount, referenceHash, direction) ??
        _twinAcrossSources(sameAmount, source, event, classified, direction) ??
        _mirrorTransferLeg(sameAmount, event, account, direction);
    if (twin != null) {
      await _processor.put(
        tx,
        twin.copyWith(
          sourceReferenceHashes: [...twin.sourceReferenceHashes, reference],
          sourceIds: {...twin.sourceIds, source.sourceId}.toList(),
          reconciliationGroupId:
              twin.eventType == FinancialEventType.internalTransfer &&
                  twin.reconciliationGroupId == null &&
                  twin.counterAccountId == account?.id
              ? 'mirror-${twin.eventFingerprint}'
              : twin.reconciliationGroupId,
        ),
      );
      return IngestionOutcome.mergedAcrossSources;
    }

    final fingerprint = hashParts([
      'evt',
      referenceHash == null ? 'src' : 'ref',
      referenceHash ?? reference,
      event.amountMinor,
      event.currency,
      direction.name,
    ]);
    if (await _processor.find(tx, fingerprint) != null) {
      return IngestionOutcome.duplicate;
    }

    final now = _clock.nowUtc();
    final entry = FinancialEventIndexEntry(
      eventFingerprint: fingerprint,
      sourceReferenceHashes: [reference],
      sourceIds: [source.sourceId],
      referenceHash: referenceHash,
      occurredAt: event.occurredAtUtc,
      amountMinor: event.amountMinor,
      currency: event.currency,
      eventType: classified.type,
      direction: direction,
      accountId: classified.accountId,
      counterAccountId: classified.type == FinancialEventType.cashWithdrawal
          ? await _accounts.ensureCashWallet(tx, event.currency, now)
          : classified.counterAccountId,
      creditCardId: classified.creditCardId,
      merchantId: classified.type.usesCategory ? classified.merchantId : null,
      categoryId: classified.categoryId,
    );
    await _rememberMerchant(tx, classified);

    if (classified.needsReview) {
      await _processor.put(tx, entry);
      _repository.putPending(
        tx,
        PendingReviewItem(
          id: fingerprint,
          amountMinor: event.amountMinor,
          currency: event.currency,
          occurredAt: event.occurredAtUtc,
          suggestedType: classified.type,
          confidence: classified.confidence,
          reason: classified.reviewReason!,
          sourceReference: source.sourceType.name,
          paymentSource: classified.paymentSource,
          createdAt: now,
          outflow: direction == EventDirection.outflow,
          cardSide: ReviewRules.isCardSide(entry),
          merchantName: classified.merchantName,
          merchantId: classified.merchantId,
          merchantKey: classified.merchantKey,
          accountId: classified.accountId,
          creditCardId: classified.creditCardId,
          suggestedCategoryId: classified.categoryId,
          suggestedCreditCardId: classified.suggestedCreditCardId,
          suggestedCounterAccountId: classified.suggestedCounterAccountId,
          counterpartFingerprint: classified.counterpartFingerprint,
          explanation: classified.explanation,
        ),
      );
      return IngestionOutcome.queuedForReview;
    }

    final applied = await _processor.apply(tx, entry);
    await _repository.rememberActivity(
      tx,
      RecentActivity(
        id: fingerprint,
        title: applied.eventType.usesCategory
            ? classified.merchantName ?? applied.eventType.label
            : applied.eventType.label,
        amountMinor: applied.amountMinor,
        currency: applied.currency,
        occurredAt: applied.occurredAt,
        eventType: applied.eventType,
        processedAt: now,
        categoryId: applied.categoryId,
        merchantKey: classified.merchantKey,
        autoApplied: true,
      ),
    );
    return IngestionOutcome.applied;
  }

  Future<ClassificationContext> _loadContext(StoreReader reader) async =>
      ClassificationContext(
        accounts: await _accounts.accounts(reader),
        cards: await _accounts.cards(reader),
        statements: await _accounts.statements(reader: reader),
        book: await _repository.ruleBook(reader),
      );

  /// Keeps the display name of a newly seen merchant so that merchant
  /// aggregates can be shown by name.
  Future<void> _rememberMerchant(
    StoreTransaction tx,
    ClassifiedEvent classified,
  ) async {
    final id = classified.merchantId;
    final name = classified.merchantName;
    if (id == null || name == null) return;
    if (MerchantCatalog.builtIn.any((merchant) => merchant.id == id)) return;
    if (await _repository.merchant(id, tx) != null) return;
    _repository.putMerchant(tx, Merchant(id: id, name: name));
  }

  FinancialEventIndexEntry? _twinByReference(
    List<FinancialEventIndexEntry> sameAmount,
    String? referenceHash,
    EventDirection direction,
  ) => referenceHash == null
      ? null
      : sameAmount
            .where(
              (entry) =>
                  entry.referenceHash == referenceHash &&
                  entry.direction == direction,
            )
            .firstOrNull;

  /// The same movement on the same instrument, reported by a different
  /// source within the matching window. Two messages from one source are
  /// two events, however similar they are.
  FinancialEventIndexEntry? _twinAcrossSources(
    List<FinancialEventIndexEntry> sameAmount,
    MessageSource source,
    ParsedEvent event,
    ClassifiedEvent classified,
    EventDirection direction,
  ) {
    FinancialEventIndexEntry? best;
    Duration? bestGap;
    for (final entry in sameAmount) {
      if (entry.direction != direction ||
          entry.processingStatus == ProcessingStatus.reversed ||
          entry.sourceIds.contains(source.sourceId) ||
          entry.accountId != classified.accountId) {
        continue;
      }
      final sameCard =
          entry.creditCardId == classified.creditCardId ||
          (classified.accountId != null &&
              (entry.creditCardId == null || classified.creditCardId == null));
      if (!sameCard) continue;
      final coarse =
          event.dateOnly ||
          entry.sourceIds.any(
            (id) => id == 'manual' || id.startsWith('statement:'),
          );
      final isDividend =
          event.kind == ParsedKind.dividendCredit &&
          entry.eventType == FinancialEventType.dividend;
      final window = isDividend
          ? dividendWindow
          : coarse
          ? dateOnlyWindow
          : crossSourceWindow;
      final gap = entry.occurredAt.difference(event.occurredAtUtc).abs();
      if (gap > window) continue;
      if (bestGap == null || gap < bestGap) {
        best = entry;
        bestGap = gap;
      }
    }
    return best;
  }

  /// A known own-account transfer whose other account now reports its side.
  FinancialEventIndexEntry? _mirrorTransferLeg(
    List<FinancialEventIndexEntry> sameAmount,
    ParsedEvent event,
    BankAccount? account,
    EventDirection direction,
  ) {
    if (account == null ||
        (event.kind != ParsedKind.bankDebit &&
            event.kind != ParsedKind.bankCredit)) {
      return null;
    }
    return sameAmount
        .where(
          (entry) =>
              entry.eventType == FinancialEventType.internalTransfer &&
              entry.isApplied &&
              entry.counterAccountId == account.id &&
              entry.direction != direction &&
              entry.reconciliationGroupId == null &&
              entry.occurredAt.difference(event.occurredAtUtc).abs() <=
                  EventClassifier.transferMatchWindow,
        )
        .firstOrNull;
  }

  /// Unreconciled debits or credits of the same amount on another own
  /// account: the possible other half of a transfer.
  List<FinancialEventIndexEntry> _oppositeLegs(
    List<FinancialEventIndexEntry> sameAmount,
    ParsedEvent event,
    BankAccount account,
    EventDirection direction,
    ClassificationContext context,
  ) {
    if (event.kind != ParsedKind.bankDebit &&
        event.kind != ParsedKind.bankCredit) {
      return const [];
    }
    final ownAccounts = {for (final item in context.accounts) item.id};
    return [
      for (final entry in sameAmount)
        if ((entry.eventType == FinancialEventType.bankDebit ||
                entry.eventType == FinancialEventType.bankCredit ||
                entry.eventType == FinancialEventType.otherIncome) &&
            entry.direction != direction &&
            entry.accountId != null &&
            entry.accountId != account.id &&
            ownAccounts.contains(entry.accountId) &&
            entry.reconciliationGroupId == null &&
            (entry.isApplied ||
                entry.processingStatus == ProcessingStatus.pendingReview) &&
            entry.occurredAt.difference(event.occurredAtUtc).abs() <=
                EventClassifier.transferMatchWindow)
          entry,
    ];
  }
}
