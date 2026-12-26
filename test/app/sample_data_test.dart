import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sparemint/app/app_services.dart';
import 'package:sparemint/app/sample_data.dart';
import 'package:sparemint/core/clock.dart';
import 'package:sparemint/core/storage/document_store.dart';
import 'package:sparemint/features/events/domain/financial_aggregate.dart';
import 'package:sparemint/features/events/domain/financial_event_index_entry.dart';
import 'package:sparemint/features/insights/domain/insight_rules.dart';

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

  test('only spending and refunds are counted, each exactly once', () async {
    final entries = (await store.list(
      services.collections.financialEventIndex,
    )).map(FinancialEventIndexEntry.fromJson).toList();
    final counted = entries.where(
      (entry) => entry.isApplied && entry.eventType.usesCategory,
    );
    final spent = counted.fold(
      0,
      (sum, entry) =>
          sum +
          (entry.eventType.isRefund ? -entry.amountMinor : entry.amountMinor),
    );

    final months = await services.aggregates.months([
      '2026-09',
      '2026-10',
      '2026-11',
      '2026-12',
    ], 'INR');
    expect(months.fold(0, (sum, month) => sum + month.expense), spent);
    for (final month in months) {
      expect(month.expense, greaterThan(0));
      expect(
        month.metrics.keys.where(
          (key) => Metrics.retiredPrefixes.any(key.startsWith),
        ),
        isEmpty,
        reason: 'no income, balance, dues or goal totals are kept',
      );
    }
    expect(
      months[2].dimension(Metrics.expenseCategoryPrefix).keys,
      containsAll(['rent', 'food', 'travel', 'subscriptions']),
    );
  });

  test('the inbox holds exactly what has no certain category', () async {
    final inbox = await services.review.inbox();
    expect(inbox.pending.map((item) => item.merchantName), [
      'Priya S',
      'Green Leaf Organics',
      'Cash withdrawal',
    ]);
    expect(inbox.pending.map((item) => item.suggestedCategoryId), [
      null,
      null,
      'cash',
    ]);

    await store.flush();
    final stored = (store.firestore as FakeFirebaseFirestore).dump();
    expect(stored.contains('482913'), isFalse, reason: 'OTP never stored');
    expect(stored.contains('Contact your branch'), isFalse);
    for (final gone in [
      'balanceMinor',
      'outstandingMinor',
      'creditCardStatements',
      'processingFailures',
      'goals',
    ]) {
      expect(stored.contains(gone), isFalse, reason: gone);
    }
  });

  test('investments and insights are derived from the sample', () async {
    final portfolio = await services.investments.portfolio();
    expect(portfolio.holdings.map((holding) => holding.name), [
      'Nifty 50 Index Fund',
      'Bluechip shares',
    ]);
    expect(portfolio.byCurrency['INR']!.dividendsCashMinor, 125000);

    final insights = await services.insights.insights('INR');
    expect(
      insights.map((insight) => insight.kind),
      containsAll([
        InsightKind.salaryChange,
        InsightKind.recurringExpense,
        InsightKind.categoryTrend,
      ]),
    );
  });

  test('sample data refuses to load into an app that has data', () async {
    await expectLater(SampleData.load(services), throwsStateError);
  });
}
