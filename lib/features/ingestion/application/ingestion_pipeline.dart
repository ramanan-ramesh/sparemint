import '../../../core/clock.dart';
import '../../../core/hashing.dart';
import '../../../core/storage/document_store.dart';
import '../../accounts/data/accounts_repository.dart';
import '../../events/application/financial_event_processor.dart';
import '../../events/domain/financial_event_index_entry.dart';
import '../../events/domain/financial_event_type.dart';
import '../data/ingestion_repository.dart';
import '../domain/classification/instrument_resolver.dart';
import '../domain/financial_message_parser.dart';
import '../domain/merchant_rules.dart';
import '../domain/message_filter.dart';
import '../domain/message_source.dart';
import '../domain/parsed_event.dart';
import '../domain/review_models.dart';
import 'event_classifier.dart';

enum IngestionOutcome {
  /// Spending with a certain category: it was counted.
  applied,

  /// Spending that waits for the user to categorise or skip it.
  queuedForReview,

  /// This exact source message was processed before.
  duplicate,

  /// Another source already reported the same event.
  mergedAcrossSources,

  excludedOtp,
  excludedNonFinancial,

  /// Understood, and not spending: a transfer between own accounts, a card
  /// bill payment, an investment, money received or a statement notice.
  /// Nothing was recorded.
  notSpending,

  /// Financial, but not understood. Nothing was recorded.
  failed,

  /// A message whose event was still waiting was read again and classified
  /// anew with the current rules, accounts and cards. It still waits.
  reclassified,
}

/// Processes one source message: filter, parse, classify, deduplicate and
/// persist. Only spending and refunds are kept; everything a message causes
/// is written in a single transaction, so processing a message twice, after
/// a crash or in an overlapping window, has no further effect.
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
    final reference = sourceReferenceHash(source.sourceId, message.nativeId);
    return _store.runTransaction(
      (tx) => _record(tx, source, message, reference),
    );
  }

  /// Classifies [message] again when its event is still waiting, so that
  /// accounts, cards, rules and parser improvements added since are taken
  /// into account. Any other message is left alone: nothing new is
  /// imported. Returns [IngestionOutcome.duplicate] when nothing changed.
  Future<IngestionOutcome> recheck(
    MessageSource source,
    SourceMessage message,
  ) async {
    if (filter.classify(message) != MessageRelevance.financial) {
      return IngestionOutcome.duplicate;
    }
    final reference = sourceReferenceHash(source.sourceId, message.nativeId);
    return _store.runTransaction((tx) async {
      final fingerprint = await _processor.eventOfSourceReference(
        tx,
        reference,
      );
      if (fingerprint == null) return IngestionOutcome.duplicate;
      return _reclassify(tx, source, message, fingerprint);
    });
  }

  Future<IngestionOutcome> _record(
    StoreTransaction tx,
    MessageSource source,
    SourceMessage message,
    String reference,
  ) async {
    final known = await _processor.eventOfSourceReference(tx, reference);
    if (known != null) return _reclassify(tx, source, message, known);

    // The user's accounts and cards are evidence for the parser, so the
    // message is read in the transaction that also records it.
    final context = await _loadContext(tx);
    switch (_parse(message, context)) {
      case ParseFailure():
        return IngestionOutcome.failed;
      case ParsedNotice():
        return IngestionOutcome.notSpending;
      case ParsedEventOutcome(:final event):
        return _recordEvent(tx, source, reference, event, context);
    }
  }

  ParseOutcome _parse(SourceMessage message, ClassificationContext context) =>
      message.preParsed ??
      parser.parse(
        message,
        instruments: RegisteredInstruments(
          accounts: context.accounts,
          cards: context.cards,
        ),
      );

  Future<IngestionOutcome> _recordEvent(
    StoreTransaction tx,
    MessageSource source,
    String reference,
    ParsedEvent event,
    ClassificationContext context,
  ) async {
    final classified = classifier.classify(event, context);
    if (classified.disposition == Disposition.skip) {
      return IngestionOutcome.notSpending;
    }
    final direction = _directionOf(event);
    final referenceHash = event.reference == null
        ? null
        : hashParts(['ref', event.reference!.toUpperCase()]);
    final sameAmount = await _processor.sameAmount(
      tx,
      event.currency,
      event.amountMinor,
    );

    // The same event reported again by another source is counted once.
    final twin =
        _twinByReference(sameAmount, referenceHash, direction) ??
        _twinAcrossSources(sameAmount, source, event, classified, direction);
    if (twin != null) {
      await _processor.put(
        tx,
        twin.copyWith(
          sourceReferenceHashes: [...twin.sourceReferenceHashes, reference],
          sourceIds: {...twin.sourceIds, source.sourceId}.toList(),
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
    return _settle(
      tx,
      FinancialEventIndexEntry(
        eventFingerprint: fingerprint,
        sourceReferenceHashes: [reference],
        sourceIds: [source.sourceId],
        referenceHash: referenceHash,
        occurredAt: event.occurredAtUtc,
        amountMinor: event.amountMinor,
        currency: event.currency,
        eventType: classified.type,
      ),
      event,
      classified,
      sourceLabel: source.sourceType.name,
      createdAt: _clock.nowUtc(),
    );
  }

  /// Classifies the message of a waiting event again. The event keeps its
  /// fingerprint and sources. An event that turns out not to be spending is
  /// dropped; any other stays in the queue with a refreshed suggestion,
  /// even when it is now certain, because only the user counts a waiting
  /// item.
  Future<IngestionOutcome> _reclassify(
    StoreTransaction tx,
    MessageSource source,
    SourceMessage message,
    String fingerprint,
  ) async {
    final existing = await _processor.find(tx, fingerprint);
    final item =
        existing == null ||
            existing.processingStatus != ProcessingStatus.pendingReview
        ? null
        : await _repository.pendingItem(fingerprint, tx);
    if (existing == null || item == null) return IngestionOutcome.duplicate;
    final context = await _loadContext(tx);
    final outcome = _parse(message, context);
    if (outcome is! ParsedEventOutcome) return IngestionOutcome.duplicate;
    final event = outcome.event;
    final classified = classifier.classify(event, context);
    if (classified.disposition == Disposition.skip) {
      await _processor.reverse(
        tx,
        fingerprint,
        status: ProcessingStatus.ignored,
      );
      _repository.deletePending(tx, fingerprint);
      return IngestionOutcome.notSpending;
    }
    await _settle(
      tx,
      FinancialEventIndexEntry(
        eventFingerprint: fingerprint,
        sourceReferenceHashes: existing.sourceReferenceHashes,
        sourceIds: existing.sourceIds,
        referenceHash: existing.referenceHash,
        occurredAt: event.occurredAtUtc,
        amountMinor: event.amountMinor,
        currency: event.currency,
        eventType: classified.type,
      ),
      event,
      classified,
      sourceLabel: item.sourceReference,
      createdAt: item.createdAt,
      keepWaiting: true,
    );
    return IngestionOutcome.reclassified;
  }

  static EventDirection _directionOf(ParsedEvent event) =>
      event.isOutflow ? EventDirection.outflow : EventDirection.inflow;

  /// Completes [base] with the classification and either counts it or
  /// leaves it waiting for the user.
  Future<IngestionOutcome> _settle(
    StoreTransaction tx,
    FinancialEventIndexEntry base,
    ParsedEvent event,
    ClassifiedEvent classified, {
    required String sourceLabel,
    required DateTime createdAt,
    bool keepWaiting = false,
  }) async {
    final direction = _directionOf(event);
    final entry = base.copyWith(
      direction: direction,
      accountId: classified.accountId,
      creditCardId: classified.creditCardId,
      merchantId: classified.merchantId,
      categoryId: classified.categoryId,
    );
    final fingerprint = entry.eventFingerprint;
    await _rememberMerchant(tx, classified);

    if (classified.disposition == Disposition.ask || keepWaiting) {
      await _processor.put(tx, entry);
      _repository.putPending(
        tx,
        PendingReviewItem(
          id: fingerprint,
          amountMinor: event.amountMinor,
          currency: event.currency,
          occurredAt: event.occurredAtUtc,
          suggestedType: classified.type,
          sourceReference: sourceLabel,
          paymentSource: classified.paymentSource,
          createdAt: createdAt,
          outflow: direction == EventDirection.outflow,
          merchantName: classified.merchantName,
          merchantId: classified.merchantId,
          merchantKey: classified.merchantKey,
          accountId: classified.accountId,
          creditCardId: classified.creditCardId,
          suggestedCategoryId: classified.categoryId,
          explanation: classified.explanation,
          settlementCurrency: classified.settlementCurrency,
          unclear: classified.unclear,
          eitherSide: classified.eitherSide,
          alternativeType: classified.alternativeType,
          alternativeIsNotSpending: classified.alternativeIsNotSpending,
        ),
      );
      return IngestionOutcome.queuedForReview;
    }

    final applied = await _processor.apply(tx, entry);
    await _repository.rememberActivity(
      tx,
      RecentActivity(
        id: fingerprint,
        title: classified.merchantName ?? applied.eventType.label,
        amountMinor: applied.amountMinor,
        currency: applied.currency,
        occurredAt: applied.occurredAt,
        eventType: applied.eventType,
        processedAt: _clock.nowUtc(),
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
        book: await _repository.ruleBook(reader),
      );

  /// Keeps the display name of a newly seen merchant so that merchant
  /// totals can be shown by name.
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
      if (!entry.eventType.usesCategory ||
          entry.direction != direction ||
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
      final gap = entry.occurredAt.difference(event.occurredAtUtc).abs();
      if (gap > (coarse ? dateOnlyWindow : crossSourceWindow)) continue;
      if (bestGap == null || gap < bestGap) {
        best = entry;
        bestGap = gap;
      }
    }
    return best;
  }
}
