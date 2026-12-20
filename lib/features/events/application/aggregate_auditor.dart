import '../../../core/period.dart';
import '../../../core/storage/collections.dart';
import '../../../core/storage/document_store.dart';
import '../domain/accounting_rules.dart';
import '../domain/financial_aggregate.dart';
import '../domain/financial_event_index_entry.dart';
import '../domain/financial_event_type.dart';

class AuditMismatch {
  const AuditMismatch({
    required this.aggregateId,
    required this.metric,
    required this.storedMinor,
    required this.expectedMinor,
  });

  final String aggregateId;
  final String metric;
  final int storedMinor;
  final int expectedMinor;

  @override
  String toString() =>
      '$aggregateId $metric: stored $storedMinor, expected $expectedMinor';
}

class AuditReport {
  const AuditReport({required this.eventsChecked, required this.mismatches});

  final int eventsChecked;
  final List<AuditMismatch> mismatches;

  bool get isConsistent => mismatches.isEmpty;
}

/// Reconciliation check: recomputes every daily and monthly aggregate from
/// the applied entries of the event index with the same accounting rules
/// and compares the result with what is stored. A difference means an
/// effect was applied twice, lost, or not reversed.
class AggregateAuditor {
  AggregateAuditor(this._store, this._collections, this._rules);

  /// Goal-linked investment movements add their goal's share to these
  /// metrics. That share comes from the allocation, not from the event, so
  /// these metrics cannot be recomputed from the index alone.
  static const List<String> _allocationDrivenPrefixes = [
    'goal.contribution.',
    'goal.withdrawal.',
    'savings.',
  ];

  final DocumentStore _store;
  final Collections _collections;
  final AccountingRules _rules;

  Future<AuditReport> verify() async {
    final entries = (await _store.list(
      _collections.financialEventIndex,
      where: (document) =>
          document['processingStatus'] == ProcessingStatus.applied.name,
    )).map(FinancialEventIndexEntry.fromJson).toList();

    final expected = <String, Map<String, int>>{};
    void add(String id, Map<String, int> deltas) {
      final metrics = expected.putIfAbsent(id, () => {});
      deltas.forEach((key, value) {
        metrics[key] = (metrics[key] ?? 0) + value;
      });
    }

    for (final entry in entries) {
      final day = entry.appliedAggregatePeriod!;
      final effects = _rules.effectsOf(entry);
      add(
        FinancialAggregate.idFor(AggregateGranularity.day, day, entry.currency),
        effects.metrics,
      );
      add(
        FinancialAggregate.idFor(
          AggregateGranularity.month,
          Period.monthOfDay(day),
          entry.currency,
        ),
        {...effects.metrics, ...effects.monthlyMetrics},
      );
    }

    final stored = {
      for (final document in await _store.list(
        _collections.financialAggregates,
      ))
        document['id'] as String: FinancialAggregate.fromJson(document).metrics,
    };

    final mismatches = <AuditMismatch>[];
    for (final id in {...expected.keys, ...stored.keys}.toList()..sort()) {
      final expectedMetrics = expected[id] ?? const <String, int>{};
      final storedMetrics = stored[id] ?? const <String, int>{};
      final keys = {...expectedMetrics.keys, ...storedMetrics.keys}.toList()
        ..sort();
      for (final key in keys) {
        if (_allocationDrivenPrefixes.any(key.startsWith)) continue;
        final expectedValue = expectedMetrics[key] ?? 0;
        final storedValue = storedMetrics[key] ?? 0;
        if (expectedValue != storedValue) {
          mismatches.add(
            AuditMismatch(
              aggregateId: id,
              metric: key,
              storedMinor: storedValue,
              expectedMinor: expectedValue,
            ),
          );
        }
      }
    }
    return AuditReport(eventsChecked: entries.length, mismatches: mismatches);
  }
}
