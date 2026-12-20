import 'package:flutter_test/flutter_test.dart';
import 'package:sparemint/app/app_services.dart';
import 'package:sparemint/app/sample_data.dart';
import 'package:sparemint/core/clock.dart';
import 'package:sparemint/core/storage/document_store.dart';
import 'package:sparemint/features/events/domain/financial_aggregate.dart';
import 'package:sparemint/features/events/domain/financial_event_type.dart';
import 'package:sparemint/features/ingestion/application/review_service.dart';
import 'package:sparemint/features/ingestion/domain/review_models.dart';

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

  test('aggregates equal what the event index adds up to', () async {
    final report = await services.auditor.verify();
    expect(report.mismatches, isEmpty);
    expect(report.eventsChecked, greaterThan(60));
  });

  test(
    'reviews, corrections, dismissals and re-imports keep them equal',
    () async {
      final inbox = await services.review.inbox();
      final pending = {
        for (final item in inbox.pending) item.merchantName: item,
      };

      await services.review.resolve(
        pending['Green Leaf Organics']!.id,
        const ReviewDecision(
          eventType: FinancialEventType.creditCardPurchase,
          categoryId: 'groceries',
          rememberRule: true,
        ),
      );
      await services.review.dismiss(pending['Priya S']!.id);
      await services.review.resolve(
        pending['Someone']!.id,
        const ReviewDecision(eventType: FinancialEventType.otherIncome),
      );
      final sip = inbox.pending.firstWhere(
        (item) =>
            item.suggestedType == FinancialEventType.investmentContribution,
      );
      final fund = (await services.investmentRepository.holdings()).first;
      await services.review.resolve(
        sip.id,
        ReviewDecision(
          eventType: FinancialEventType.investmentContribution,
          investmentId: fund.id,
        ),
      );

      final recent = (await services.review.inbox()).recent;
      final swiggy = recent.firstWhere((item) => item.title == 'Swiggy');
      await services.review.recategorize(swiggy.id, 'groceries');

      final withdrawal = (await store.list(
        services.collections.financialEventIndex,
        where: (document) =>
            document['eventType'] == FinancialEventType.cashWithdrawal.name,
      )).single;
      await services.review.countCashWithdrawalAsSpending(
        withdrawal['id'] as String,
      );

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
    final id = FinancialAggregate.idFor(
      AggregateGranularity.month,
      '2026-11',
      'INR',
    );
    await store.runTransaction((tx) async {
      final document = (await tx.get(
        services.collections.financialAggregates,
        id,
      ))!;
      final metrics = Map<String, dynamic>.from(document['metrics'] as Map);
      metrics[Metrics.expenseTotal] =
          (metrics[Metrics.expenseTotal] as int) + 1;
      tx.set(services.collections.financialAggregates, id, {
        ...document,
        'metrics': metrics,
      });
    });

    final report = await services.auditor.verify();
    expect(report.isConsistent, isFalse);
    final mismatch = report.mismatches.single;
    expect(mismatch.aggregateId, id);
    expect(mismatch.metric, Metrics.expenseTotal);
    expect(mismatch.storedMinor - mismatch.expectedMinor, 1);
  });

  test('the inbox is ordered by the specified priority', () async {
    final reasons = (await services.review.inbox()).pending
        .map((item) => item.reason)
        .toList();
    expect(reasons, [
      ReviewReason.newEvent,
      ReviewReason.newEvent,
      ReviewReason.needsCategory,
      ReviewReason.needsCategory,
    ]);
  });
}
