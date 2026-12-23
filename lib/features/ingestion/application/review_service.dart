import '../../../core/clock.dart';
import '../../../core/id_generator.dart';
import '../../../core/storage/document_store.dart';
import '../../accounts/data/accounts_repository.dart';
import '../../events/application/financial_event_processor.dart';
import '../../events/domain/financial_event_index_entry.dart';
import '../../events/domain/financial_event_type.dart';
import '../data/ingestion_repository.dart';
import '../domain/categories.dart';
import '../domain/categorizer.dart';
import '../domain/merchant_rules.dart';
import '../domain/message_source.dart';
import '../domain/review_models.dart';
import 'ingestion_pipeline.dart';
import 'review_rules.dart';

class ReviewException implements Exception {
  const ReviewException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// What the user decided about a pending event.
class ReviewDecision {
  const ReviewDecision({
    required this.eventType,
    this.categoryId,
    this.categorySplits = const {},
    this.goalId,
    this.goalBudgetItemId,
    this.savingsAllocationId,
    this.creditCardId,
    this.counterAccountId,
    this.investmentId,
    this.dividendReinvested = false,
    this.rememberRule = false,
  });

  final FinancialEventType eventType;
  final String? categoryId;

  /// Divides an expense between categories. Must add up to the amount and
  /// replaces [categoryId]; a rule is never remembered for a split.
  final Map<String, int> categorySplits;
  final String? goalId;
  final String? goalBudgetItemId;
  final String? savingsAllocationId;
  final String? creditCardId;
  final String? counterAccountId;
  final String? investmentId;
  final bool dividendReinvested;

  /// Persist the decision as a rule for this merchant.
  final bool rememberRule;
}

/// Lets the investment feature update a holding together with the event.
abstract class InvestmentEventHandler {
  Future<void> applyReviewed(
    StoreTransaction tx,
    FinancialEventIndexEntry entry,
  );
}

class ReviewInbox {
  const ReviewInbox({
    required this.pending,
    required this.failures,
    required this.recent,
  });

  final List<PendingReviewItem> pending;
  final List<ProcessingFailure> failures;
  final List<RecentActivity> recent;

  int get openCount => pending.length + failures.length;
}

/// The review inbox: confirm, correct or dismiss pending events, retry
/// failures and fix recent categorisations. Reviewed items leave the queue
/// in the same transaction that applies their financial effects.
class ReviewService {
  ReviewService({
    required this._store,
    required this._repository,
    required this._accounts,
    required this._processor,
    required this._pipeline,
    required this._clock,
    required this._ids,
    this.investments,
    MessageSource? Function(String sourceId)? sourceLookup,
  }) : _sourceLookup = sourceLookup ?? ((_) => null);

  final DocumentStore _store;
  final IngestionRepository _repository;
  final AccountsRepository _accounts;
  final FinancialEventProcessor _processor;
  final IngestionPipeline _pipeline;
  final Clock _clock;
  final IdGenerator _ids;
  final MessageSource? Function(String sourceId) _sourceLookup;
  InvestmentEventHandler? investments;

  Future<ReviewInbox> inbox() async => ReviewInbox(
    pending: await _repository.pending(),
    failures: (await _repository.failures())
        .where((failure) => failure.status == FailureStatus.needsRetry)
        .toList(),
    recent: await _repository.recentActivity(),
  );

  /// Applies the user's decision, removes the item from the queue and
  /// updates aggregates, all in one transaction.
  Future<void> resolve(
    String itemId,
    ReviewDecision decision,
  ) => _store.runTransaction((tx) async {
    final item = await _repository.pendingItem(itemId, tx);
    final entry = await _processor.find(tx, itemId);
    if (item == null || entry == null) {
      throw const ReviewException('This item was already reviewed.');
    }
    final type = decision.eventType;
    final allowed = ReviewRules.allowedTypes(
      outflow: entry.direction == EventDirection.outflow,
      cardSide: ReviewRules.isCardSide(entry),
    );
    if (!allowed.contains(type)) {
      throw ReviewException('${type.label} does not fit this event.');
    }
    if (type == FinancialEventType.goalContribution &&
        decision.goalId == null &&
        decision.savingsAllocationId == null) {
      throw const ReviewException('Choose the goal or savings pot.');
    }

    final splits = type.usesCategory
        ? _validSplits(decision.categorySplits, entry.amountMinor)
        : const <String, int>{};
    final counterpart = item.counterpartFingerprint == null
        ? null
        : await _processor.find(tx, item.counterpartFingerprint!);
    final canPair =
        type == FinancialEventType.internalTransfer &&
        counterpart != null &&
        counterpart.reconciliationGroupId == null &&
        (counterpart.isApplied ||
            counterpart.processingStatus == ProcessingStatus.pendingReview);

    final FinancialEventIndexEntry applied;
    if (canPair) {
      applied = await _pairTransferLegs(tx, entry, counterpart);
    } else {
      final updated = entry.copyWith(
        eventType: type,
        direction: entry.direction,
        categoryId: type.usesCategory
            ? (splits.isEmpty ? decision.categoryId : _largest(splits))
            : null,
        categorySplits: splits,
        merchantId: type.usesCategory ? item.merchantId : null,
        goalId:
            type.isSpending ||
                type == FinancialEventType.goalContribution ||
                type == FinancialEventType.investmentContribution
            ? decision.goalId
            : null,
        goalBudgetItemId: type.isSpending ? decision.goalBudgetItemId : null,
        savingsAllocationId: type == FinancialEventType.goalContribution
            ? decision.savingsAllocationId
            : null,
        creditCardId:
            entry.creditCardId ??
            (type == FinancialEventType.creditCardBillPayment
                ? decision.creditCardId
                : null),
        counterAccountId: type == FinancialEventType.internalTransfer
            ? decision.counterAccountId
            : type == FinancialEventType.cashWithdrawal
            ? await _accounts.ensureCashWallet(
                tx,
                entry.currency,
                _clock.nowUtc(),
              )
            : null,
        investmentId: type.isInvestment ? decision.investmentId : null,
        dividendReinvested:
            type == FinancialEventType.dividend && decision.dividendReinvested,
      );
      final handler = investments;
      if (type.isInvestment &&
          updated.investmentId != null &&
          handler != null) {
        await handler.applyReviewed(tx, updated);
        applied = (await _processor.find(tx, itemId))!;
      } else {
        applied = await _processor.correct(tx, itemId, (_) => updated);
      }
    }

    _repository.deletePending(tx, itemId);
    if (decision.rememberRule && splits.isEmpty) {
      await _rememberRule(tx, item, applied);
    }
    await _repository.rememberActivity(
      tx,
      _activityOf(applied, item.merchantName, item.merchantKey),
    );
  });

  /// Both halves of an own-account transfer were imported as separate
  /// events. The outgoing half becomes the transfer and moves both
  /// balances; the incoming half is kept only for dedupe.
  Future<FinancialEventIndexEntry> _pairTransferLegs(
    StoreTransaction tx,
    FinancialEventIndexEntry entry,
    FinancialEventIndexEntry counterpart,
  ) async {
    final outgoing = entry.direction == EventDirection.outflow
        ? entry
        : counterpart;
    final incoming = identical(outgoing, entry) ? counterpart : entry;
    final groupId = 'xfer-${outgoing.eventFingerprint}';
    final transfer = await _processor.correct(
      tx,
      outgoing.eventFingerprint,
      (current) => current.copyWith(
        eventType: FinancialEventType.internalTransfer,
        direction: EventDirection.outflow,
        counterAccountId: incoming.accountId,
        categoryId: null,
        categorySplits: {},
        merchantId: null,
        goalId: null,
        goalBudgetItemId: null,
        reconciliationGroupId: groupId,
      ),
    );
    final ignored = await _processor.reverse(
      tx,
      incoming.eventFingerprint,
      status: ProcessingStatus.ignored,
    );
    await _processor.put(tx, ignored!.copyWith(reconciliationGroupId: groupId));
    _repository.deletePending(tx, counterpart.eventFingerprint);
    _repository.forgetActivity(tx, counterpart.eventFingerprint);
    return transfer;
  }

  /// Marks a pending item as not being a financial event of the user. The
  /// index entry stays so the message is not imported again.
  Future<void> dismiss(String itemId) => _store.runTransaction((tx) async {
    await _processor.reverse(tx, itemId, status: ProcessingStatus.ignored);
    _repository.deletePending(tx, itemId);
  });

  /// Corrects the category of an applied event: the old aggregate
  /// contribution is reversed and the new one applied.
  Future<void> recategorize(
    String fingerprint,
    String categoryId, {
    bool rememberRule = false,
  }) => _store.runTransaction((tx) async {
    final entry = await _processor.find(tx, fingerprint);
    if (entry == null || !entry.isApplied || !entry.eventType.usesCategory) {
      throw const ReviewException('This event can no longer be recategorised.');
    }
    final corrected = await _processor.correct(
      tx,
      fingerprint,
      (current) => current.copyWith(categoryId: categoryId, categorySplits: {}),
    );
    final recent = (await _repository.recentActivity(
      tx,
    )).where((activity) => activity.id == fingerprint).firstOrNull;
    if (recent == null) return;
    await _repository.rememberActivity(
      tx,
      _activityOf(corrected, recent.title, recent.merchantKey),
    );
    if (rememberRule && recent.merchantKey != null) {
      await _putMerchantRule(tx, recent.merchantKey!, corrected);
    }
  });

  /// Divides an applied expense between several categories. The old
  /// contribution is reversed and the split applied.
  Future<void> splitCategories(String fingerprint, Map<String, int> splits) =>
      _store.runTransaction((tx) async {
        final entry = await _processor.find(tx, fingerprint);
        if (entry == null ||
            !entry.isApplied ||
            !entry.eventType.usesCategory) {
          throw const ReviewException('This event can no longer be split.');
        }
        final valid = _validSplits(splits, entry.amountMinor);
        final corrected = await _processor.correct(
          tx,
          fingerprint,
          (current) => current.copyWith(
            categoryId: valid.isEmpty ? current.categoryId : _largest(valid),
            categorySplits: valid,
          ),
        );
        final recent = (await _repository.recentActivity(
          tx,
        )).where((activity) => activity.id == fingerprint).firstOrNull;
        if (recent == null) return;
        await _repository.rememberActivity(
          tx,
          _activityOf(corrected, recent.title, recent.merchantKey),
        );
      });

  /// Drops empty parts. One part is just a category; several must add up to
  /// [total].
  Map<String, int> _validSplits(Map<String, int> splits, int total) {
    final parts = {
      for (final part in splits.entries)
        if (part.value > 0) part.key: part.value,
    };
    if (parts.length < 2) return const {};
    if (parts.values.fold(0, (sum, value) => sum + value) != total) {
      throw const ReviewException('The split must add up to the full amount.');
    }
    return parts;
  }

  String _largest(Map<String, int> splits) =>
      splits.entries.reduce((a, b) => b.value > a.value ? b : a).key;

  /// Counts a cash withdrawal as spending. A withdrawal is a movement from
  /// the bank to cash until the user says the cash was spent; purchases are
  /// never inferred from it.
  Future<void> countCashWithdrawalAsSpending(
    String fingerprint, {
    String categoryId = Categories.cash,
  }) => _store.runTransaction((tx) async {
    final entry = await _processor.find(tx, fingerprint);
    if (entry == null ||
        !entry.isApplied ||
        entry.eventType != FinancialEventType.cashWithdrawal) {
      throw const ReviewException('This is not an applied cash withdrawal.');
    }
    final corrected = await _processor.correct(
      tx,
      fingerprint,
      (current) => current.copyWith(
        eventType: FinancialEventType.bankDebit,
        direction: EventDirection.outflow,
        counterAccountId: null,
        categoryId: categoryId,
      ),
    );
    await _repository.rememberActivity(
      tx,
      _activityOf(corrected, 'Cash spending', null),
    );
  });

  /// Records an event the user enters by hand, for example cash spending.
  Future<void> recordManual({
    required FinancialEventType type,
    required int amountMinor,
    required String currency,
    DateTime? at,
    String? accountId,
    String? creditCardId,
    String? counterAccountId,
    String? categoryId,
    String? merchantName,
    String? goalId,
    String? goalBudgetItemId,
  }) => _store.runTransaction((tx) async {
    if (amountMinor <= 0) {
      throw const ReviewException('Enter an amount above zero.');
    }
    final name = merchantName?.trim() ?? '';
    final merchant = name.isEmpty || !type.usesCategory
        ? null
        : Categorizer(
            await _repository.ruleBook(tx),
          ).categorize(merchantRaw: name);
    if (merchant?.merchantId != null &&
        !MerchantCatalog.builtIn.any((m) => m.id == merchant!.merchantId) &&
        await _repository.merchant(merchant!.merchantId!, tx) == null) {
      _repository.putMerchant(
        tx,
        Merchant(id: merchant.merchantId!, name: merchant.merchantName ?? name),
      );
    }
    final applied = await _processor.apply(
      tx,
      FinancialEventIndexEntry(
        eventFingerprint: _ids.newId('manual-'),
        sourceIds: const ['manual'],
        occurredAt: (at ?? _clock.nowUtc()).toUtc(),
        amountMinor: amountMinor,
        currency: currency,
        eventType: type,
        accountId: accountId,
        creditCardId: creditCardId,
        counterAccountId: type == FinancialEventType.cashWithdrawal
            ? await _accounts.ensureCashWallet(tx, currency, _clock.nowUtc())
            : counterAccountId,
        categoryId: type.usesCategory ? categoryId : null,
        merchantId: merchant?.merchantId,
        goalId: goalId,
        goalBudgetItemId: goalBudgetItemId,
      ),
    );
    await _repository.rememberActivity(
      tx,
      _activityOf(
        applied,
        name.isEmpty ? null : name,
        name.isEmpty ? null : Merchant.keyOf(name),
      ),
    );
  });

  /// Reads the failed message again and reprocesses it. Returns null when
  /// the source no longer has the message; nothing was stored to fall back
  /// on, so it has to be imported again.
  Future<IngestionOutcome?> retryFailure(String failureId) async {
    final failure = await _repository.failure(failureId, _store);
    if (failure == null) return IngestionOutcome.duplicate;
    final source = _sourceLookup(failure.sourceId);
    final message = await source?.fetchByNativeId(failure.nativeId);
    if (source == null || message == null) return null;
    return _pipeline.process(source, message);
  }

  /// Stops retrying a message whose format is not supported.
  Future<void> markUnsupported(String failureId) =>
      _store.runTransaction((tx) async {
        final failure = await _repository.failure(failureId, tx);
        if (failure == null) return;
        _repository.putFailure(
          tx,
          failure.copyWith(status: FailureStatus.unsupported),
        );
      });

  RecentActivity _activityOf(
    FinancialEventIndexEntry entry,
    String? merchantName,
    String? merchantKey,
  ) => RecentActivity(
    id: entry.eventFingerprint,
    title: entry.eventType.usesCategory
        ? merchantName ?? entry.eventType.label
        : entry.eventType.label,
    amountMinor: entry.amountMinor,
    currency: entry.currency,
    occurredAt: entry.occurredAt,
    eventType: entry.eventType,
    processedAt: _clock.nowUtc(),
    categoryId: entry.categoryId,
    splits: entry.categorySplits,
    merchantKey: merchantKey,
  );

  Future<void> _rememberRule(
    StoreTransaction tx,
    PendingReviewItem item,
    FinancialEventIndexEntry applied,
  ) async {
    final key = item.merchantKey;
    if (key == null) return;
    await _putMerchantRule(tx, key, applied);
    final merchantId = item.merchantId;
    if (merchantId == null || !applied.eventType.usesCategory) return;
    final merchant = await _repository.merchant(merchantId, tx);
    if (merchant == null) return;
    _repository.putMerchant(
      tx,
      Merchant(
        id: merchant.id,
        name: merchant.name,
        categoryId: applied.categoryId,
        aliases: merchant.aliases,
      ),
    );
  }

  /// One rule per merchant: a later decision replaces the earlier one.
  Future<void> _putMerchantRule(
    StoreTransaction tx,
    String merchantKey,
    FinancialEventIndexEntry applied,
  ) async {
    final type = applied.eventType;
    _repository.putRule(
      tx,
      CategoryRule(
        id: CategoryRule.idForMerchantKey(merchantKey),
        kind: RuleKind.merchant,
        pattern: merchantKey,
        categoryId: type.usesCategory ? applied.categoryId : null,
        eventType: type.usesCategory ? null : type,
        creditCardId: type == FinancialEventType.creditCardBillPayment
            ? applied.creditCardId
            : null,
        createdAt: _clock.nowUtc(),
      ),
    );
  }
}
