import '../../../core/clock.dart';
import '../../../core/id_generator.dart';
import '../../../core/storage/document_store.dart';
import '../../accounts/data/accounts_repository.dart';
import '../../events/application/financial_event_processor.dart';
import '../../events/domain/financial_aggregate.dart';
import '../../events/domain/financial_event_index_entry.dart';
import '../../events/domain/financial_event_type.dart';
import '../data/ingestion_repository.dart';
import '../domain/categorizer.dart';
import '../domain/merchant_rules.dart';
import '../domain/review_models.dart';
import 'ingestion_pipeline.dart';

class ReviewException implements Exception {
  const ReviewException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// How the user wants a waiting transaction counted.
class ReviewDecision {
  const ReviewDecision({
    this.eventType,
    this.categoryId,
    this.categorySplits = const {},
    this.rememberRule = false,
    this.amountMinor,
    this.accountId,
    this.creditCardId,
    this.occurredAt,
    this.merchantName,
    this.tags = const [],
  });

  /// Labels to add next to the category, such as a trip.
  final List<String> tags;

  /// The interpretation chosen by the user when the source was ambiguous.
  /// Null keeps the suggested type.
  final FinancialEventType? eventType;
  final String? categoryId;

  /// Divides an expense between categories. Must add up to the amount and
  /// replaces [categoryId]; a rule is never remembered for a split.
  final Map<String, int> categorySplits;

  /// Persist the category as a rule for this payee.
  final bool rememberRule;

  /// The amount that actually moved, in the currency of the account or
  /// card, when it differs from what the message states. It is required
  /// for a message in a foreign currency, whose amount is never converted.
  /// A negative amount reverses the direction the message reported: a
  /// purchase that was really a refund, or the other way round. Null keeps
  /// the amount of the message.
  final int? amountMinor;

  /// The account or card chosen for an event that could not be linked.
  final String? accountId;
  final String? creditCardId;

  /// Corrects the date. Null keeps the date of the message.
  final DateTime? occurredAt;

  /// Corrects the payee. Null keeps the one found.
  final String? merchantName;
}

class ReviewInbox {
  const ReviewInbox({required this.pending, required this.recent});

  /// Transactions that wait for a category, newest first.
  final List<PendingReviewItem> pending;
  final List<RecentActivity> recent;

  int get openCount => pending.length;
}

/// The inbox: give a waiting transaction a category, which counts it, or
/// skip it, and correct what was counted recently. Nothing here has to be
/// dealt with; what is left waiting simply is not counted.
class ReviewService {
  ReviewService({
    required this._store,
    required this._repository,
    required this._accounts,
    required this._processor,
    required this._clock,
    required this._ids,
    this.rereader,
  });

  final DocumentStore _store;
  final IngestionRepository _repository;
  final AccountsRepository _accounts;
  final FinancialEventProcessor _processor;
  final Clock _clock;
  final IdGenerator _ids;

  /// Re-reads the messages received since a time and classifies again those
  /// whose events still wait; see [SyncEngine.recheck].
  Future<Map<IngestionOutcome, int>> Function(DateTime sinceUtc)? rereader;

  /// How far before the oldest waiting event its message may have arrived.
  static const Duration recheckLeeway = Duration(days: 2);

  Future<ReviewInbox> inbox() async => ReviewInbox(
    pending: [
      for (final item in await _repository.pending())
        if (item.isCategorisable) item,
    ],
    recent: [
      for (final activity in await _repository.recentActivity())
        if (activity.eventType.usesCategory) activity,
    ],
  );

  /// Counts a waiting transaction in the chosen category and removes it
  /// from the queue, in one transaction.
  Future<void> resolve(
    String itemId,
    ReviewDecision decision,
  ) => _store.runTransaction((tx) async {
    final item = await _repository.pendingItem(itemId, tx);
    final entry = await _processor.find(tx, itemId);
    if (item == null || entry == null) {
      throw const ReviewException('This item was already decided.');
    }
    if (!entry.eventType.usesCategory) {
      throw const ReviewException('This item cannot be categorised.');
    }
    if (item.needsInterpretation && decision.eventType == null) {
      throw const ReviewException('Choose what this transaction was.');
    }
    final suggestedType = item.suggestedType;
    var chosenType = decision.eventType ?? suggestedType;
    if (chosenType != suggestedType && chosenType != item.alternativeType) {
      throw ReviewException('${chosenType.label} does not fit this message.');
    }
    final settled = decision.amountMinor;
    if (item.needsSettledAmount && settled == null) {
      throw ReviewException(
        'Enter the amount that was actually '
        '${entry.direction == EventDirection.outflow ? 'debited' : 'credited'} '
        'in ${item.settlementCurrency}.',
      );
    }
    if (settled == 0) {
      throw const ReviewException('Enter an amount other than zero.');
    }
    // A negative amount means the money moved the other way.
    final type = settled != null && settled < 0
        ? chosenType.opposite
        : chosenType;
    if (type == null) {
      throw const ReviewException(
        'A negative amount only fits a purchase or a refund.',
      );
    }
    final amount = settled?.abs() ?? entry.amountMinor;
    final currency = item.settlementCurrency ?? entry.currency;
    final accountId = type.isOnCard
        ? null
        : decision.accountId ?? item.accountId ?? entry.accountId;
    final creditCardId = type.isOnCard
        ? decision.creditCardId ?? item.creditCardId ?? entry.creditCardId
        : null;
    await _checkCurrency(tx, currency, accountId, creditCardId);
    final splits = _validSplits(decision.categorySplits, amount);
    final categoryId = splits.isEmpty ? decision.categoryId : _largest(splits);
    if (categoryId == null) {
      throw const ReviewException('Choose a category.');
    }
    final merchant = await _merchantOf(tx, item, decision.merchantName);
    final applied = await _processor.correct(
      tx,
      itemId,
      (_) => entry.copyWith(
        eventType: type,
        amountMinor: amount,
        currency: currency,
        occurredAt: decision.occurredAt?.toUtc(),
        accountId: accountId,
        creditCardId: creditCardId,
        categoryId: categoryId,
        categorySplits: splits,
        tags: normalizeTags(decision.tags),
        merchantId: merchant.id,
      ),
    );
    _repository.deletePending(tx, itemId);
    if (decision.rememberRule && splits.isEmpty && merchant.key != null) {
      await _rememberCategory(tx, merchant, applied);
    }
    await _repository.rememberActivity(
      tx,
      _activityOf(applied, merchant.name, merchant.key),
    );
  });

  Future<void> _checkCurrency(
    StoreTransaction tx,
    String currency,
    String? accountId,
    String? creditCardId,
  ) async {
    final instrumentCurrency = creditCardId != null
        ? (await _accounts.cards(
            tx,
          )).where((card) => card.id == creditCardId).firstOrNull?.currency
        : accountId != null
        ? (await _accounts.accounts(
            tx,
          )).where((account) => account.id == accountId).firstOrNull?.currency
        : null;
    if (instrumentCurrency != null && instrumentCurrency != currency) {
      throw ReviewException(
        'That account or card is kept in $instrumentCurrency, not $currency.',
      );
    }
  }

  /// The merchant of [item], or the one the user corrected it to. A new
  /// merchant gets a name so that merchant totals can show it.
  Future<({String? id, String? name, String? key})> _merchantOf(
    StoreTransaction tx,
    PendingReviewItem item,
    String? corrected,
  ) async {
    final name = corrected?.trim() ?? '';
    if (name.isEmpty ||
        name.toLowerCase() == item.merchantName?.toLowerCase()) {
      return (
        id: item.merchantId,
        name: item.merchantName,
        key: item.merchantKey,
      );
    }
    final found = Categorizer(
      await _repository.ruleBook(tx),
    ).categorize(merchantRaw: name);
    await _rememberMerchant(tx, found, name);
    return (
      id: found.merchantId,
      name: found.merchantName ?? name,
      key: Merchant.keyOf(name),
    );
  }

  Future<void> _rememberMerchant(
    StoreTransaction tx,
    CategorizationResult found,
    String name,
  ) async {
    final id = found.merchantId;
    if (id == null ||
        MerchantCatalog.builtIn.any((merchant) => merchant.id == id) ||
        await _repository.merchant(id, tx) != null) {
      return;
    }
    _repository.putMerchant(
      tx,
      Merchant(id: id, name: found.merchantName ?? name),
    );
  }

  /// Skips a waiting transaction. It is not counted, and the index entry
  /// stays so the message is not imported again.
  Future<void> dismiss(String itemId) =>
      _store.runTransaction((tx) => _dismiss(tx, itemId));

  /// Skips everything that waits. Returns how many items that were.
  Future<int> dismissAll() => _store.runTransaction((tx) async {
    final pending = await _repository.pending(tx);
    for (final item in pending) {
      await _dismiss(tx, item.id);
    }
    return pending.length;
  });

  /// Never asks about this payee again: a rule skips it from now on, and
  /// what already waits for it is skipped too.
  Future<void> alwaysSkip(String merchantKey) =>
      _store.runTransaction((tx) async {
        _repository.putRule(
          tx,
          CategoryRule(
            id: CategoryRule.idForMerchantKey(merchantKey),
            kind: RuleKind.merchant,
            pattern: merchantKey,
            skip: true,
            createdAt: _clock.nowUtc(),
          ),
        );
        for (final item in await _repository.pending(tx)) {
          if (item.merchantKey == merchantKey) await _dismiss(tx, item.id);
        }
      });

  Future<void> _dismiss(StoreTransaction tx, String itemId) async {
    await _processor.reverse(tx, itemId, status: ProcessingStatus.ignored);
    _repository.deletePending(tx, itemId);
  }

  /// Takes a counted expense or refund out of the totals again. It stays
  /// known, so the same message is not imported again.
  Future<void> remove(String fingerprint) => _store.runTransaction((tx) async {
    final entry = await _processor.find(tx, fingerprint);
    if (entry == null || !entry.isApplied || !entry.eventType.usesCategory) {
      throw const ReviewException('This can no longer be removed.');
    }
    await _processor.reverse(tx, fingerprint, status: ProcessingStatus.ignored);
    _repository.forgetActivity(tx, fingerprint);
  });

  /// Corrects the category of a counted event: the old contribution is
  /// reversed and the new one applied.
  Future<void> recategorize(
    String fingerprint,
    String categoryId, {
    bool rememberRule = false,
    List<String>? tags,
  }) => _store.runTransaction((tx) async {
    final entry = await _processor.find(tx, fingerprint);
    if (entry == null || !entry.isApplied || !entry.eventType.usesCategory) {
      throw const ReviewException('This event can no longer be recategorised.');
    }
    final corrected = await _processor.correct(
      tx,
      fingerprint,
      (current) => current.copyWith(
        categoryId: categoryId,
        categorySplits: {},
        tags: tags == null ? null : normalizeTags(tags),
      ),
    );
    final recent = await _recent(tx, fingerprint);
    if (recent == null) return;
    await _repository.rememberActivity(
      tx,
      _activityOf(corrected, recent.title, recent.merchantKey),
    );
    if (recent.merchantKey != null) {
      if (rememberRule) {
        _putCategoryRule(tx, recent.merchantKey!, categoryId);
      } else {
        await _forgetCategoryRule(tx, recent.merchantKey!);
      }
    }
  });

  /// Whether a category is remembered for the payee, so that its
  /// spending is counted automatically.
  Future<bool> isRemembered(String merchantKey) async =>
      (await _repository.ruleBook()).rules.any(
        (rule) => _isCategoryRuleOf(rule, merchantKey),
      );

  static bool _isCategoryRuleOf(CategoryRule rule, String merchantKey) =>
      rule.kind == RuleKind.merchant &&
      rule.pattern == merchantKey &&
      !rule.skip &&
      rule.categoryId != null;

  Future<void> _forgetCategoryRule(
    StoreTransaction tx,
    String merchantKey,
  ) async {
    final book = await _repository.ruleBook(tx);
    for (final rule in book.rules) {
      if (_isCategoryRuleOf(rule, merchantKey)) {
        _repository.deleteRuleIn(tx, rule.id);
      }
    }
  }

  /// Links a counted refund to the purchases it gives back. The refund
  /// takes over their categories, so that it cancels them out in the
  /// category totals. The purchases must add up to the refund.
  Future<void> linkRefund(
    String refundId,
    Set<String> purchaseIds,
  ) => _store.runTransaction((tx) async {
    final refund = await _processor.find(tx, refundId);
    if (refund == null || !refund.isApplied || !refund.eventType.isRefund) {
      throw const ReviewException('This refund can no longer be linked.');
    }
    if (purchaseIds.isEmpty) {
      throw const ReviewException('Choose at least one purchase.');
    }
    final shares = <String, int>{};
    var total = 0;
    for (final id in purchaseIds) {
      final purchase = await _processor.find(tx, id);
      if (purchase == null ||
          !purchase.isApplied ||
          !purchase.eventType.isSpending ||
          purchase.currency != refund.currency) {
        throw const ReviewException('A chosen purchase cannot be linked.');
      }
      total += purchase.amountMinor;
      if (purchase.categorySplits.isEmpty) {
        final category = purchase.categoryId ?? Metrics.unclassifiedCategory;
        shares[category] = (shares[category] ?? 0) + purchase.amountMinor;
      } else {
        for (final part in purchase.categorySplits.entries) {
          shares[part.key] = (shares[part.key] ?? 0) + part.value;
        }
      }
    }
    if (total != refund.amountMinor) {
      throw const ReviewException(
        'The chosen purchases must add up to the refund.',
      );
    }
    final splits = shares.length < 2 ? const <String, int>{} : shares;
    final category = shares.length == 1 ? shares.keys.single : _largest(shares);
    final corrected = await _processor.correct(
      tx,
      refundId,
      (current) => current.copyWith(
        categoryId: category == Metrics.unclassifiedCategory ? null : category,
        categorySplits: splits,
      ),
    );
    final recent = await _recent(tx, refundId);
    if (recent == null) return;
    await _repository.rememberActivity(
      tx,
      _activityOf(corrected, recent.title, recent.merchantKey),
    );
  });

  /// Divides a counted expense between several categories. The old
  /// contribution is reversed and the split applied.
  Future<void> splitCategories(
    String fingerprint,
    Map<String, int> splits, {
    List<String>? tags,
  }) => _store.runTransaction((tx) async {
    final entry = await _processor.find(tx, fingerprint);
    if (entry == null || !entry.isApplied || !entry.eventType.usesCategory) {
      throw const ReviewException('This event can no longer be split.');
    }
    final valid = _validSplits(splits, entry.amountMinor);
    final corrected = await _processor.correct(
      tx,
      fingerprint,
      (current) => current.copyWith(
        categoryId: valid.isEmpty ? current.categoryId : _largest(valid),
        categorySplits: valid,
        tags: tags == null ? null : normalizeTags(tags),
      ),
    );
    final recent = await _recent(tx, fingerprint);
    if (recent == null) return;
    await _repository.rememberActivity(
      tx,
      _activityOf(corrected, recent.title, recent.merchantKey),
    );
  });

  /// Every tag used on a recently counted expense, most recent first, to
  /// offer as suggestions.
  Future<List<String>> knownTags() async {
    final seen = <String, String>{};
    for (final activity in await _repository.recentActivity()) {
      for (final tag in activity.tags) {
        seen.putIfAbsent(tag.toLowerCase(), () => tag);
      }
    }
    return seen.values.toList();
  }

  /// Trims tags, drops empty ones and duplicates (ignoring case) and keeps
  /// the order the user gave them.
  static List<String> normalizeTags(Iterable<String> tags) {
    final seen = <String>{};
    return [
      for (final raw in tags)
        if (raw.trim().isNotEmpty && seen.add(raw.trim().toLowerCase()))
          raw.trim().replaceAll(RegExp(r'\s+'), ' '),
    ];
  }

  Future<RecentActivity?> _recent(StoreTransaction tx, String id) async =>
      (await _repository.recentActivity(
        tx,
      )).where((activity) => activity.id == id).firstOrNull;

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

  /// Records an expense the user enters by hand, for example cash spending.
  Future<void> recordManual({
    required int amountMinor,
    required String currency,
    DateTime? at,
    String? accountId,
    String? creditCardId,
    String? categoryId,
    String? merchantName,
    List<String> tags = const [],
  }) => _store.runTransaction((tx) async {
    if (amountMinor <= 0) {
      throw const ReviewException('Enter an amount above zero.');
    }
    final name = merchantName?.trim() ?? '';
    final merchant = name.isEmpty
        ? null
        : Categorizer(
            await _repository.ruleBook(tx),
          ).categorize(merchantRaw: name);
    if (merchant != null) await _rememberMerchant(tx, merchant, name);
    final onCard = creditCardId != null;
    final applied = await _processor.apply(
      tx,
      FinancialEventIndexEntry(
        eventFingerprint: _ids.newId('manual-'),
        sourceIds: const ['manual'],
        occurredAt: (at ?? _clock.nowUtc()).toUtc(),
        amountMinor: amountMinor,
        currency: currency,
        eventType: onCard
            ? FinancialEventType.creditCardPurchase
            : FinancialEventType.bankDebit,
        accountId: onCard ? null : accountId,
        creditCardId: creditCardId,
        categoryId: categoryId,
        tags: normalizeTags(tags),
        merchantId: merchant?.merchantId,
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

  /// Classifies the waiting items again with the current accounts, cards,
  /// rules and parser, re-reading their messages from the sources that
  /// still hold them. Items that are now certain are counted, items that
  /// turn out not to be spending are dropped, and the others are refreshed.
  /// Items whose message can no longer be read stay as they are.
  Future<RecheckResult> recheckPending() async {
    await _dropUncategorisable();
    final rereader = this.rereader;
    final pending = await _repository.pending();
    if (rereader == null || pending.isEmpty) return const RecheckResult();
    final oldest = pending
        .map((item) => item.occurredAt)
        .reduce((a, b) => a.isBefore(b) ? a : b);
    var resolved = 0;
    var refreshed = 0;
    // A second pass catches dependent items after the first pass applied or
    // dropped an earlier event.
    for (var pass = 0; pass < 2; pass++) {
      final before = {for (final item in await _repository.pending()) item.id};
      final counts = await rereader(oldest.subtract(recheckLeeway));
      final after = {for (final item in await _repository.pending()) item.id};
      final resolvedNow = before.difference(after).length;
      resolved += resolvedNow;
      refreshed = counts[IngestionOutcome.reclassified] ?? 0;
      if (resolvedNow == 0 || after.isEmpty) break;
    }
    return RecheckResult(resolved: resolved, refreshed: refreshed);
  }

  /// Items queued by earlier versions for things that are not spending,
  /// such as transfers and income, no longer wait for anything.
  Future<void> _dropUncategorisable() async {
    final stale = (await _repository.pending())
        .where((item) => !item.isCategorisable)
        .toList();
    if (stale.isEmpty) return;
    await _store.runTransaction((tx) async {
      for (final item in stale) {
        await _dismiss(tx, item.id);
      }
    });
  }

  RecentActivity _activityOf(
    FinancialEventIndexEntry entry,
    String? merchantName,
    String? merchantKey,
  ) => RecentActivity(
    id: entry.eventFingerprint,
    title: merchantName ?? entry.eventType.label,
    amountMinor: entry.amountMinor,
    currency: entry.currency,
    occurredAt: entry.occurredAt,
    eventType: entry.eventType,
    processedAt: _clock.nowUtc(),
    categoryId: entry.categoryId,
    splits: entry.categorySplits,
    tags: entry.tags,
    merchantKey: merchantKey,
  );

  Future<void> _rememberCategory(
    StoreTransaction tx,
    ({String? id, String? name, String? key}) merchant,
    FinancialEventIndexEntry applied,
  ) async {
    _putCategoryRule(tx, merchant.key!, applied.categoryId!);
    final merchantId = merchant.id;
    if (merchantId == null) return;
    final known = await _repository.merchant(merchantId, tx);
    if (known == null) return;
    _repository.putMerchant(
      tx,
      Merchant(
        id: known.id,
        name: known.name,
        categoryId: applied.categoryId,
        aliases: known.aliases,
      ),
    );
  }

  /// One rule per payee: a later decision replaces the earlier one.
  void _putCategoryRule(
    StoreTransaction tx,
    String merchantKey,
    String categoryId,
  ) => _repository.putRule(
    tx,
    CategoryRule(
      id: CategoryRule.idForMerchantKey(merchantKey),
      kind: RuleKind.merchant,
      pattern: merchantKey,
      categoryId: categoryId,
      createdAt: _clock.nowUtc(),
    ),
  );
}

/// What [ReviewService.recheckPending] changed.
class RecheckResult {
  const RecheckResult({this.resolved = 0, this.refreshed = 0});

  /// Items that left the queue: counted because they became certain, or
  /// dropped because they turned out not to be spending.
  final int resolved;

  /// Items still waiting whose classification was refreshed.
  final int refreshed;

  String get summary => resolved == 0 && refreshed == 0
      ? 'Nothing new to re-check'
      : [
          if (resolved > 0) '$resolved resolved',
          if (refreshed > 0) '$refreshed re-checked',
        ].join(', ');
}
