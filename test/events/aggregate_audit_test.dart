import 'package:flutter_test/flutter_test.dart';
import 'package:sparemint/app/app_services.dart';
import 'package:sparemint/app/sample_data.dart';
import 'package:sparemint/core/clock.dart';
import 'package:sparemint/core/storage/document_store.dart';
import 'package:sparemint/features/events/domain/financial_aggregate.dart';
import 'package:sparemint/features/ingestion/application/review_service.dart';

import '../support/test_store.dart';

void main() {
  late DocumentStore store;
  late AppServices services;

  setUp(() async {
    store = await openTestStore();
    services = AppServices(
      store: store,
      clock: FixedClock(DateTime.utc(2026, 12, 20, 10)),
      localOffset: Duration.zero,
    );
    await SampleData.load(services);
  });

  Future<void> addToAggregate(String id, String metric, int delta) =>
      store.runTransaction((tx) async {
        final document = (await tx.get(
          services.collections.financialAggregates,
          id,
        ))!;
        final metrics = Map<String, dynamic>.from(document['metrics'] as Map);
        metrics[metric] = (metrics[metric] as int? ?? 0) + delta;
        tx.set(services.collections.financialAggregates, id, {
          ...document,
          'metrics': metrics,
        });
      });

  final november = FinancialAggregate.idFor(
    AggregateGranularity.month,
    '2026-11',
    'INR',
  );

  test('aggregates equal what the event index adds up to', () async {
    final report = await services.auditor.verify();
    expect(report.mismatches, isEmpty);
    expect(report.eventsChecked, greaterThan(40));
  });

  test(
    'categorising, skipping, corrections and re-imports keep them equal',
    () async {
      final inbox = await services.review.inbox();
      final pending = {
        for (final item in inbox.pending) item.merchantName: item,
      };

      await services.review.resolve(
        pending['Green Leaf Organics']!.id,
        const ReviewDecision(categoryId: 'groceries', rememberRule: true),
      );
      await services.review.dismiss(pending['Priya S']!.id);
      await services.review.resolve(
        pending['Cash withdrawal']!.id,
        const ReviewDecision(categoryId: 'cash'),
      );

      final recent = (await services.review.inbox()).recent;
      final swiggy = recent.firstWhere((item) => item.title == 'Swiggy');
      await services.review.recategorize(swiggy.id, 'groceries');
      final uber = recent.firstWhere((item) => item.title == 'Uber');
      await services.review.remove(uber.id);

      // Pasting an alert that was already imported must change nothing.
      services.pasteSource.addText(
        'Rs.649.00 spent on Axis Bank Card XX4321 at NETFLIX. Avl Lmt Rs.150000',
        receivedAtUtc: DateTime.utc(2026, 12, 5, 12),
      );
      await services.sync.sync(services.pasteSource);

      final report = await services.auditor.verify();
      expect(report.mismatches, isEmpty);
      expect((await services.review.inbox()).pending, isEmpty);
    },
  );

  test('a tampered total is reported with its metric', () async {
    await addToAggregate(november, Metrics.expenseTotal, 1);

    final report = await services.auditor.verify();
    expect(report.isConsistent, isFalse);
    final mismatch = report.mismatches.single;
    expect(mismatch.aggregateId, november);
    expect(mismatch.metric, Metrics.expenseTotal);
    expect(mismatch.storedMinor - mismatch.expectedMinor, 1);
  });

  test('totals that earlier versions kept are left alone', () async {
    for (final metric in [
      'income.total',
      'cashflow.out',
      'card.payment.total',
      'goal.contribution.total',
    ]) {
      await addToAggregate(november, metric, 500000);
    }
    expect((await services.auditor.verify()).isConsistent, isTrue);
  });
}
