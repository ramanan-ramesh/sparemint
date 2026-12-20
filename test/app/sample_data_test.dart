import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sparemint/app/app_services.dart';
import 'package:sparemint/app/sample_data.dart';
import 'package:sparemint/core/clock.dart';
import 'package:sparemint/core/storage/document_store.dart';
import 'package:sparemint/features/accounts/domain/credit_card.dart';
import 'package:sparemint/features/events/domain/financial_aggregate.dart';
import 'package:sparemint/features/events/domain/financial_event_index_entry.dart';
import 'package:sparemint/features/events/domain/financial_event_type.dart';
import 'package:sparemint/features/goals/domain/goal_status.dart';
import 'package:sparemint/features/ingestion/domain/review_models.dart';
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

  test(
    'sample activity flows through the pipeline without double counting',
    () async {
      final entries = (await store.list(
        services.collections.financialEventIndex,
      )).map(FinancialEventIndexEntry.fromJson).toList();
      final cardPurchases = entries
          .where(
            (entry) =>
                entry.isApplied &&
                entry.eventType == FinancialEventType.creditCardPurchase,
          )
          .fold(0, (sum, entry) => sum + entry.amountMinor);
      final refunds = entries
          .where(
            (entry) => entry.eventType == FinancialEventType.creditCardRefund,
          )
          .fold(0, (sum, entry) => sum + entry.amountMinor);
      final payments = entries
          .where(
            (entry) =>
                entry.eventType == FinancialEventType.creditCardBillPayment,
          )
          .toList();
      expect(payments, hasLength(3));
      final paid = payments.fold(0, (sum, entry) => sum + entry.amountMinor);

      final card = (await services.accounts.cards()).single;
      expect(card.outstandingMinor, cardPurchases - refunds - paid);

      final statements = await services.accounts.statements();
      expect(statements, hasLength(3));
      expect(
        statements.every(
          (statement) =>
              statement.statusAt(services.clock.nowUtc()) ==
              StatementStatus.paid,
        ),
        isTrue,
      );

      final months = await services.aggregates.months([
        '2026-09',
        '2026-10',
        '2026-11',
        '2026-12',
      ], 'INR');
      final cardSpending = months.fold(
        0,
        (sum, month) => sum + month.metric(Metrics.cardPurchaseTotal),
      );
      expect(cardSpending, cardPurchases, reason: 'each purchase counted once');
      expect(
        months.fold(0, (sum, m) => sum + m.metric(Metrics.cardPaymentTotal)),
        paid,
      );
      for (final month in months.take(2)) {
        expect(month.income, greaterThan(month.expense));
        expect(month.metric(Metrics.goalContributionTotal), greaterThan(0));
      }
      expect(
        months[2].dimension(Metrics.incomeTypePrefix),
        {'salary': 9500000, 'dividend': 125000},
        reason: 'the dividend is income once although it was also recorded',
      );
    },
  );

  test('review inbox holds exactly the items that need a decision', () async {
    final inbox = await services.review.inbox();
    expect(
      inbox.pending.map((item) => item.reason).toList()
        ..sort((a, b) => a.index.compareTo(b.index)),
      [
        ReviewReason.newEvent,
        ReviewReason.newEvent,
        ReviewReason.needsCategory,
        ReviewReason.needsCategory,
      ],
    );
    expect(inbox.failures.single.reason, 'amount_not_found');
    await store.flush();
    final stored = (store.firestore as FakeFirebaseFirestore).dump();
    expect(stored.contains('482913'), isFalse, reason: 'OTP never stored');
    expect(stored.contains('Contact your branch'), isFalse);
  });

  test('goals, investments and insights are derived from the sample', () async {
    final overview = await services.goals.overview();
    final byName = {for (final goal in overview.goals) goal.goal.name: goal};
    expect(byName['New laptop']!.status, GoalStatus.behindSchedule);
    expect(byName['Japan trip']!.funding.spentMinor, 6200000);
    expect(byName['Japan trip']!.funding.fundingValueMinor, 10000000);
    expect(
      byName['Emergency fund']!.funding.investmentValueMinor,
      greaterThan(0),
    );
    expect(overview.savings.single.balanceMinor, 2000000);

    final accounts = await services.accounts.accounts();
    expect(accounts.every((account) => account.balanceMinor >= 0), isTrue);

    final insights = await services.insights.insights('INR');
    expect(
      insights.map((insight) => insight.kind),
      containsAll([
        InsightKind.salaryChange,
        InsightKind.goalAtRisk,
        InsightKind.recurringExpense,
        InsightKind.categoryTrend,
      ]),
    );
  });

  test('sample data refuses to load into an app that has data', () async {
    await expectLater(SampleData.load(services), throwsStateError);
  });
}
