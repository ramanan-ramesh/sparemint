import '../../../core/json.dart';
import '../../../core/period.dart';
import '../../../core/storage/collections.dart';
import '../../../core/storage/document_store.dart';
import '../domain/financial_aggregate.dart';

class AggregateRepository {
  AggregateRepository(this._store, this._collections);

  final DocumentStore _store;
  final Collections _collections;

  /// Adds [metrics] to the day and month aggregates of [dayKey]. Must run in
  /// the transaction that also records why the deltas exist, which is what
  /// makes aggregate updates idempotent.
  Future<void> applyDeltas(
    StoreTransaction tx, {
    required String dayKey,
    required String currency,
    required Map<String, int> metrics,
    Map<String, int> monthlyMetrics = const {},
  }) async {
    await _add(tx, AggregateGranularity.day, dayKey, currency, metrics);
    await _add(
      tx,
      AggregateGranularity.month,
      Period.monthOfDay(dayKey),
      currency,
      {...metrics, ...monthlyMetrics},
    );
  }

  Future<void> _add(
    StoreTransaction tx,
    AggregateGranularity granularity,
    String period,
    String currency,
    Map<String, int> deltas,
  ) async {
    if (deltas.isEmpty) return;
    final id = FinancialAggregate.idFor(granularity, period, currency);
    final Json? existing = await tx.get(_collections.financialAggregates, id);
    final metrics = existing == null
        ? <String, int>{}
        : Map<String, int>.from(existing['metrics'] as Map);
    deltas.forEach((key, delta) {
      final value = (metrics[key] ?? 0) + delta;
      if (value == 0) {
        metrics.remove(key);
      } else {
        metrics[key] = value;
      }
    });
    tx.set(
      _collections.financialAggregates,
      id,
      FinancialAggregate(
        granularity: granularity,
        period: period,
        currency: currency,
        metrics: metrics,
      ).toJson(),
    );
  }

  Future<FinancialAggregate> _read(
    AggregateGranularity granularity,
    String period,
    String currency,
  ) async {
    final document = await _store.get(
      _collections.financialAggregates,
      FinancialAggregate.idFor(granularity, period, currency),
    );
    return document == null
        ? FinancialAggregate(
            granularity: granularity,
            period: period,
            currency: currency,
          )
        : FinancialAggregate.fromJson(document);
  }

  Future<FinancialAggregate> month(String monthKey, String currency) =>
      _read(AggregateGranularity.month, monthKey, currency);

  /// One aggregate per requested month, in the given order. Months without
  /// activity are returned empty.
  Future<List<FinancialAggregate>> months(
    List<String> monthKeys,
    String currency,
  ) => Future.wait([for (final key in monthKeys) month(key, currency)]);

  Future<List<FinancialAggregate>> days(
    List<String> dayKeys,
    String currency,
  ) => Future.wait([
    for (final key in dayKeys) _read(AggregateGranularity.day, key, currency),
  ]);

  Future<FinancialAggregate> year(String year, String currency) async =>
      FinancialAggregate.combine(
        await months(Period.monthsOfYear(year), currency),
        granularity: AggregateGranularity.year,
        period: year,
        currency: currency,
      );

  /// Currencies that have at least one aggregate.
  Future<Set<String>> currencies() async {
    final documents = await _store.list(_collections.financialAggregates);
    return {for (final document in documents) document['currency'] as String};
  }

  /// Month keys that have activity in [currency], oldest first.
  Future<List<String>> activeMonths(String currency) async {
    final documents = await _store.list(
      _collections.financialAggregates,
      where: (document) =>
          document['granularity'] == AggregateGranularity.month.name &&
          document['currency'] == currency,
    );
    return [for (final document in documents) document['period'] as String]
      ..sort();
  }
}
