import '../../../core/storage/collections.dart';
import '../../../core/storage/document_store.dart';
import '../domain/categorizer.dart';
import '../domain/merchant_rules.dart';
import '../domain/review_models.dart';
import '../domain/source_checkpoint.dart';

/// Persistence for the ingestion state: checkpoints, the review queue,
/// failure markers, the recent-activity cache, merchants and rules.
class IngestionRepository {
  IngestionRepository(this._store, this._collections);

  final DocumentStore _store;
  final Collections _collections;

  // ---------------------------------------------------------- checkpoints

  Future<SourceCheckpoint?> checkpoint(String sourceId) async {
    final document = await _store.get(_collections.sourceCheckpoints, sourceId);
    return document == null ? null : SourceCheckpoint.fromJson(document);
  }

  Future<List<SourceCheckpoint>> checkpoints() async {
    final documents = await _store.list(_collections.sourceCheckpoints);
    return documents.map(SourceCheckpoint.fromJson).toList()
      ..sort((a, b) => a.id.compareTo(b.id));
  }

  Future<void> saveCheckpoint(SourceCheckpoint checkpoint) =>
      _store.runTransaction(
        (tx) async => tx.set(
          _collections.sourceCheckpoints,
          checkpoint.id,
          checkpoint.toJson(),
        ),
      );

  // --------------------------------------------------------- review queue

  Future<List<PendingReviewItem>> pending([StoreReader? reader]) async {
    final documents = await (reader ?? _store).list(
      _collections.pendingReviews,
    );
    return documents.map(PendingReviewItem.fromJson).toList()..sort((a, b) {
      final byReason = a.reason.index.compareTo(b.reason.index);
      return byReason != 0 ? byReason : b.occurredAt.compareTo(a.occurredAt);
    });
  }

  Future<PendingReviewItem?> pendingItem(String id, StoreReader reader) async {
    final document = await reader.get(_collections.pendingReviews, id);
    return document == null ? null : PendingReviewItem.fromJson(document);
  }

  void putPending(StoreTransaction tx, PendingReviewItem item) =>
      tx.set(_collections.pendingReviews, item.id, item.toJson());

  void deletePending(StoreTransaction tx, String id) =>
      tx.delete(_collections.pendingReviews, id);

  // ------------------------------------------------------------- failures

  Future<List<ProcessingFailure>> failures([StoreReader? reader]) async {
    final documents = await (reader ?? _store).list(
      _collections.processingFailures,
    );
    return documents.map(ProcessingFailure.fromJson).toList()
      ..sort((a, b) => b.receivedAtUtc.compareTo(a.receivedAtUtc));
  }

  Future<ProcessingFailure?> failure(String id, StoreReader reader) async {
    final document = await reader.get(_collections.processingFailures, id);
    return document == null ? null : ProcessingFailure.fromJson(document);
  }

  void putFailure(StoreTransaction tx, ProcessingFailure failure) =>
      tx.set(_collections.processingFailures, failure.id, failure.toJson());

  void deleteFailure(StoreTransaction tx, String id) =>
      tx.delete(_collections.processingFailures, id);

  // ------------------------------------------------------ recent activity

  /// Newest first. Entries processed at the same instant are ordered by
  /// when they happened, so the order is always the same.
  Future<List<RecentActivity>> recentActivity([StoreReader? reader]) async {
    final documents = await (reader ?? _store).list(
      _collections.recentActivity,
    );
    return documents.map(RecentActivity.fromJson).toList()..sort((a, b) {
      final byProcessed = b.processedAt.compareTo(a.processedAt);
      if (byProcessed != 0) return byProcessed;
      final byOccurred = b.occurredAt.compareTo(a.occurredAt);
      return byOccurred != 0 ? byOccurred : a.id.compareTo(b.id);
    });
  }

  /// Adds or replaces [activity] and drops the oldest entries beyond the
  /// cache capacity. The entry being added is never the one dropped, even
  /// when many entries share its processing time.
  Future<void> rememberActivity(
    StoreTransaction tx,
    RecentActivity activity,
  ) async {
    tx.set(_collections.recentActivity, activity.id, activity.toJson());
    final others = (await recentActivity(
      tx,
    )).where((item) => item.id != activity.id);
    for (final stale in others.skip(RecentActivity.capacity - 1)) {
      tx.delete(_collections.recentActivity, stale.id);
    }
  }

  void forgetActivity(StoreTransaction tx, String id) =>
      tx.delete(_collections.recentActivity, id);

  // --------------------------------------------------- merchants and rules

  Future<RuleBook> ruleBook([StoreReader? reader]) async {
    final source = reader ?? _store;
    final rules =
        (await source.list(
            _collections.categoryRules,
          )).map(CategoryRule.fromJson).toList()
          ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    final merchants = (await source.list(
      _collections.merchants,
    )).map(Merchant.fromJson).toList();
    return RuleBook(rules: rules, merchants: merchants);
  }

  /// Display names of every known merchant id, built-in and learned.
  Future<Map<String, String>> merchantNames() async => {
    for (final merchant in MerchantCatalog.builtIn) merchant.id: merchant.name,
    for (final document in await _store.list(_collections.merchants))
      document['id'] as String: document['name'] as String,
  };

  Future<Merchant?> merchant(String id, StoreReader reader) async {
    final document = await reader.get(_collections.merchants, id);
    return document == null ? null : Merchant.fromJson(document);
  }

  void putMerchant(StoreTransaction tx, Merchant merchant) =>
      tx.set(_collections.merchants, merchant.id, merchant.toJson());

  void putRule(StoreTransaction tx, CategoryRule rule) =>
      tx.set(_collections.categoryRules, rule.id, rule.toJson());

  Future<void> saveRule(CategoryRule rule) =>
      _store.runTransaction((tx) async => putRule(tx, rule));

  Future<void> deleteRule(String id) => _store.runTransaction(
    (tx) async => tx.delete(_collections.categoryRules, id),
  );
}
