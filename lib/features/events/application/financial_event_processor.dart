import '../../../core/json.dart';
import '../../../core/storage/collections.dart';
import '../../../core/storage/document_store.dart';
import '../data/aggregate_repository.dart';
import '../domain/accounting_rules.dart';
import '../domain/financial_event_index_entry.dart';
import '../domain/financial_event_type.dart';

/// Applies, reverses and corrects financial events.
///
/// The index entry and every effect it causes are written in the caller's
/// transaction. Because an entry that is already `applied` is never applied
/// again, retries and re-imports cannot double count.
class FinancialEventProcessor {
  FinancialEventProcessor(
    this._collections,
    this._aggregates, {
    this.rules = const AccountingRules(),
  });

  final Collections _collections;
  final AggregateRepository _aggregates;
  final AccountingRules rules;

  Future<FinancialEventIndexEntry?> find(
    StoreReader reader,
    String fingerprint,
  ) async {
    final document = await reader.get(
      _collections.financialEventIndex,
      fingerprint,
    );
    return document == null
        ? null
        : FinancialEventIndexEntry.fromJson(document);
  }

  /// Writes [entry] and keeps the lookup tables in step, so that duplicate
  /// checks never have to scan the whole index.
  Future<void> put(StoreTransaction tx, FinancialEventIndexEntry entry) async {
    tx.set(
      _collections.financialEventIndex,
      entry.eventFingerprint,
      entry.toJson(),
    );
    for (final reference in entry.sourceReferenceHashes) {
      tx.set(_collections.eventSourceReferences, reference, {
        'event': entry.eventFingerprint,
      });
    }
    final bucketId = _amountBucket(entry.currency, entry.amountMinor);
    final bucket = await tx.get(_collections.eventAmountIndex, bucketId);
    final events = stringListFromJson(bucket?['events']);
    if (!events.contains(entry.eventFingerprint)) {
      tx.set(_collections.eventAmountIndex, bucketId, {
        'events': [...events, entry.eventFingerprint],
      });
    }
  }

  static String _amountBucket(String currency, int amountMinor) =>
      '${currency}_$amountMinor';

  /// Fingerprint of the event a source message was already attached to.
  Future<String?> eventOfSourceReference(
    StoreReader reader,
    String sourceReferenceHash,
  ) async {
    final document = await reader.get(
      _collections.eventSourceReferences,
      sourceReferenceHash,
    );
    return document?['event'] as String?;
  }

  /// Every indexed event of exactly this amount: the candidates for
  /// duplicate detection.
  Future<List<FinancialEventIndexEntry>> sameAmount(
    StoreReader reader,
    String currency,
    int amountMinor,
  ) async {
    final bucket = await reader.get(
      _collections.eventAmountIndex,
      _amountBucket(currency, amountMinor),
    );
    final entries = <FinancialEventIndexEntry>[];
    for (final fingerprint in stringListFromJson(bucket?['events'])) {
      final entry = await find(reader, fingerprint);
      if (entry != null &&
          entry.amountMinor == amountMinor &&
          entry.currency == currency) {
        entries.add(entry);
      }
    }
    return entries;
  }

  /// Applies [entry] unless an entry with the same fingerprint is already
  /// applied. Returns the stored entry.
  Future<FinancialEventIndexEntry> apply(
    StoreTransaction tx,
    FinancialEventIndexEntry entry,
  ) async {
    final existing = await find(tx, entry.eventFingerprint);
    if (existing != null && existing.isApplied) return existing;

    final prepared = entry.copyWith(
      processingStatus: ProcessingStatus.applied,
      appliedAggregatePeriod: rules.aggregateDayFor(entry.occurredAt),
    );
    await _write(tx, prepared, 1);
    await put(tx, prepared);
    return prepared;
  }

  /// Takes back the effects of an applied entry. The entry stays in the
  /// index so the same source event is not imported again.
  Future<FinancialEventIndexEntry?> reverse(
    StoreTransaction tx,
    String fingerprint, {
    ProcessingStatus status = ProcessingStatus.reversed,
  }) async {
    final existing = await find(tx, fingerprint);
    if (existing == null) return null;
    if (existing.isApplied) await _write(tx, existing, -1);
    final updated = existing.copyWith(
      processingStatus: status,
      appliedAggregatePeriod: null,
    );
    await put(tx, updated);
    return updated;
  }

  /// Reverses the previous contribution of an event and applies the
  /// corrected one, atomically.
  Future<FinancialEventIndexEntry> correct(
    StoreTransaction tx,
    String fingerprint,
    FinancialEventIndexEntry Function(FinancialEventIndexEntry current) update,
  ) async {
    final reversed = await reverse(tx, fingerprint);
    if (reversed == null) {
      throw StateError('No financial event with fingerprint $fingerprint');
    }
    return apply(tx, update(reversed));
  }

  Future<void> _write(
    StoreTransaction tx,
    FinancialEventIndexEntry entry,
    int sign,
  ) {
    final effects = rules.effectsOf(entry);
    Map<String, int> signed(Map<String, int> values) => {
      for (final value in values.entries) value.key: value.value * sign,
    };
    return _aggregates.applyDeltas(
      tx,
      dayKey: entry.appliedAggregatePeriod!,
      currency: entry.currency,
      metrics: signed(effects.metrics),
      monthlyMetrics: signed(effects.monthlyMetrics),
    );
  }
}
