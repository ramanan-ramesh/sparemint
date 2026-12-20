import 'package:flutter_test/flutter_test.dart';
import 'package:sparemint/features/events/domain/financial_aggregate.dart';
import 'package:sparemint/features/events/domain/financial_event_type.dart';
import 'package:sparemint/features/goals/domain/financial_goal.dart';
import 'package:sparemint/features/goals/domain/goal_funding_records.dart';
import 'package:sparemint/features/insights/application/insights_service.dart';
import 'package:sparemint/features/insights/domain/insight_rules.dart';
import 'package:sparemint/features/insights/domain/salary.dart';
import 'package:sparemint/features/investments/domain/investment_holding.dart';

import '../support/test_store.dart';
import '../support/accounting_harness.dart';

FinancialAggregate month(String period, Map<String, int> metrics) =>
    FinancialAggregate(
      granularity: AggregateGranularity.month,
      period: period,
      currency: 'INR',
      metrics: metrics,
    );

void main() {
  group('InsightRules', () {
    test('spending change states the exact percentage', () {
      final insight = InsightRules.spendingChange(
        month('2026-11', {Metrics.expenseTotal: 5600000}),
        month('2026-10', {Metrics.expenseTotal: 5000000}),
      )!;
      expect(insight.tone, InsightTone.warning);
      expect(insight.evidence['changePercent'], closeTo(12, 0.001));
      expect(insight.message, contains('12% more than in Oct'));
      expect(insight.message, contains('₹56,000'));
    });

    test('small or unmeasurable spending changes produce no insight', () {
      expect(
        InsightRules.spendingChange(
          month('2026-11', {Metrics.expenseTotal: 5100000}),
          month('2026-10', {Metrics.expenseTotal: 5000000}),
        ),
        isNull,
      );
      expect(
        InsightRules.spendingChange(
          month('2026-11', {Metrics.expenseTotal: 5100000}),
          month('2026-10', const {}),
        ),
        isNull,
      );
    });

    test('savings rate compares two quarters', () {
      final insight = InsightRules.savingsRateChange(
        quarter: '2026-Q3',
        current: month('2026-Q3', {
          Metrics.incomeTotal: 30000000,
          Metrics.expenseTotal: 21000000,
        }),
        previousQuarter: '2026-Q2',
        previous: month('2026-Q2', {
          Metrics.incomeTotal: 30000000,
          Metrics.expenseTotal: 24000000,
        }),
      )!;
      expect(insight.tone, InsightTone.positive);
      expect(insight.evidence['currentRatePercent'], closeTo(30, 0.001));
      expect(insight.evidence['previousRatePercent'], closeTo(20, 0.001));
      expect(insight.message, contains('30%'));
    });

    test('a category rising three months in a row is reported', () {
      String food(String suffix) => '${Metrics.expenseCategoryPrefix}$suffix';
      final insights = InsightRules.categoryTrends([
        month('2026-09', {food('food'): 400000, food('fuel'): 300000}),
        month('2026-10', {food('food'): 520000, food('fuel'): 250000}),
        month('2026-11', {food('food'): 610000, food('fuel'): 400000}),
      ]);
      expect(insights, hasLength(1));
      expect(insights.single.title, 'Food & dining keeps rising');
      expect(insights.single.evidence['growthPercent'], closeTo(52.5, 0.001));
    });

    test('salary change and spending growing faster than salary', () {
      SalaryRevision revision(String id, DateTime from, int amount) =>
          SalaryRevision(
            id: id,
            effectiveFrom: from,
            monthlyAmountMinor: amount,
            currency: 'INR',
            createdAt: from,
          );
      final old = revision('a', DateTime.utc(2025, 4), 8000000);
      final step = SalaryStep(
        revision('b', DateTime.utc(2026, 4), 8800000),
        old,
      );

      final raise = InsightRules.salaryChange([SalaryStep(old, null), step])!;
      expect(raise.evidence['changePercent'], closeTo(10, 0.001));
      expect(raise.message, contains('+10.0%'));

      final faster = InsightRules.spendingVsSalary(
        latest: step,
        before: [
          month('2026-03', {Metrics.expenseTotal: 5000000}),
        ],
        after: [
          month('2026-04', {Metrics.expenseTotal: 6000000}),
        ],
      )!;
      expect(faster.evidence['spendingGrowthPercent'], closeTo(20, 0.001));
      expect(
        InsightRules.spendingVsSalary(
          latest: step,
          before: [
            month('2026-03', {Metrics.expenseTotal: 5000000}),
          ],
          after: [
            month('2026-04', {Metrics.expenseTotal: 5200000}),
          ],
        ),
        isNull,
      );
    });

    test('investment return excludes contributions and counts dividends', () {
      expect(
        InsightRules.monthlyInvestmentReturn(
          valueAtStart: 10000000,
          valueAtEnd: 11500000,
          month: month('2026-11', {
            Metrics.investmentContributionTotal: 1000000,
            Metrics.investmentDividendCash: 50000,
          }),
        ),
        550000,
      );
    });

    test('a stable merchant is recurring, a varying one is not', () {
      String merchant(String id) => '${Metrics.expenseMerchantPrefix}$id';
      final insights = InsightRules.recurringExpenses(
        [
          month('2026-09', {
            merchant('netflix'): 64900,
            merchant('swiggy'): 90000,
          }),
          month('2026-10', {
            merchant('netflix'): 64900,
            merchant('swiggy'): 40000,
          }),
          month('2026-11', {
            merchant('netflix'): 64900,
            merchant('swiggy'): 150000,
          }),
        ],
        const {'netflix': 'Netflix'},
      );
      expect(insights.single.title, 'Netflix looks recurring');
      expect(insights.single.evidence['average'], 64900);
    });

    test('months around a revision are complete months only', () {
      final months = InsightRules.monthsAroundRevision(
        DateTime.utc(2026, 10, 15),
        '2026-12',
      );
      expect(months.before, ['2026-07', '2026-08', '2026-09']);
      expect(months.after, ['2026-10', '2026-11']);
    });
  });

  group('InsightsService', () {
    late AccountingHarness h;
    late InsightsService service;
    late SalaryService salary;

    Future<void> spend(
      int amount,
      DateTime at,
      String category, {
      String merchant = 'netflix',
    }) => h.apply(
      h.entry(
        FinancialEventType.bankDebit,
        amount,
        at: at,
        accountId: 'bank',
        categoryId: category,
        merchantId: merchant,
      ),
    );

    setUp(() async {
      h = AccountingHarness(await openTestStore());
      await h.seedInstruments();
      salary = SalaryService(
        store: h.store,
        collections: h.collections,
        clock: h.clock,
        ids: h.ids,
      );
      service = InsightsService(
        aggregates: h.aggregates,
        goals: h.goals,
        salary: salary,
        investments: h.investments,
        ingestion: h.ingestion,
        clock: h.clock,
      );
    });

    test('builds daily, monthly and yearly series from aggregates', () async {
      await spend(10000, DateTime.utc(2026, 12, 20, 9), 'food');
      await spend(20000, DateTime.utc(2026, 12, 18), 'food');
      await spend(40000, DateTime.utc(2026, 9, 2), 'food');
      await spend(80000, DateTime.utc(2025, 3, 2), 'food');

      final daily = await service.series(ReportRange.daily, 'INR');
      expect(daily, hasLength(14));
      expect(daily.last.period, '2026-12-20');
      expect(daily.last.expense, 10000);
      expect(daily[11].expense, 20000);

      final monthly = await service.series(ReportRange.monthly, 'INR');
      expect(monthly.map((m) => m.period), [
        '2026-07',
        '2026-08',
        '2026-09',
        '2026-10',
        '2026-11',
        '2026-12',
      ]);
      expect(monthly.last.expense, 30000);
      expect(monthly[2].expense, 40000);

      final yearly = await service.series(ReportRange.yearly, 'INR');
      expect(yearly.map((y) => y.period), ['2025', '2026']);
      expect(yearly.last.expense, 70000);
    });

    test(
      'combines spending, salary, goal, investment and recurring insights',
      () async {
        for (final (monthNumber, amount) in [
          (9, 64900),
          (10, 64900),
          (11, 70000),
        ]) {
          await spend(
            amount,
            DateTime.utc(2026, monthNumber, 5),
            'subscriptions',
          );
        }
        await spend(
          1000000,
          DateTime.utc(2026, 11, 20),
          'food',
          merchant: 'swiggy',
        );
        await salary.addRevision(
          effectiveFrom: DateTime.utc(2025, 4),
          monthlyAmountMinor: 8000000,
          currency: 'INR',
        );
        await salary.addRevision(
          effectiveFrom: DateTime.utc(2026, 11),
          monthlyAmountMinor: 8400000,
          currency: 'INR',
        );
        final goal = await h.goals.createGoal(
          name: 'Japan trip',
          category: GoalCategory.trip,
          targetMinor: 10000000,
          currency: 'INR',
          startDate: DateTime.utc(2026, 6),
          targetDate: DateTime.utc(2027, 6, 20),
          plannedContributionMinor: 200000,
        );
        await h.goals.contribute(FundingOwner.goal(goal.id), 1000000);
        final fund = await h.investments.createHolding(
          name: 'Index fund',
          type: InvestmentType.mutualFund,
          currency: 'INR',
          investedMinor: 10000000,
          asOf: DateTime.utc(2026, 9, 30),
        );
        await h.investments.recordValuation(
          fund.id,
          10300000,
          at: DateTime.utc(2026, 10, 31),
        );
        await h.investments.recordValuation(
          fund.id,
          10900000,
          at: DateTime.utc(2026, 11, 30),
        );

        final insights = await service.insights('INR');
        final kinds = insights.map((insight) => insight.kind).toSet();
        expect(
          kinds,
          containsAll([
            InsightKind.spendingChange,
            InsightKind.salaryChange,
            InsightKind.spendingVsSalary,
            InsightKind.goalAtRisk,
            InsightKind.investmentReturnChange,
            InsightKind.recurringExpense,
          ]),
        );
        expect(insights.first.tone, InsightTone.warning);

        final returns = insights.firstWhere(
          (insight) => insight.kind == InsightKind.investmentReturnChange,
        );
        expect(returns.evidence, {'current': 600000, 'previous': 300000});

        final atRisk = insights.firstWhere(
          (insight) => insight.kind == InsightKind.goalAtRisk,
        );
        expect(atRisk.evidence['shortfall'], 10000000 - 1000000 - 6 * 200000);
        expect(atRisk.evidence['requiredMonthly'], 1500000);

        final again = await service.insights('INR');
        expect(
          again.map((insight) => insight.message),
          insights.map((insight) => insight.message),
          reason: 'insights are reproducible',
        );
      },
    );

    test('no data produces no insights', () async {
      expect(await service.insights('INR'), isEmpty);
    });

    test('salary history is append-only and ordered', () async {
      await salary.addRevision(
        effectiveFrom: DateTime.utc(2026, 4),
        monthlyAmountMinor: 8800000,
        currency: 'INR',
      );
      await salary.addRevision(
        effectiveFrom: DateTime.utc(2025, 4),
        monthlyAmountMinor: 8000000,
        currency: 'INR',
      );
      await expectLater(
        salary.addRevision(
          effectiveFrom: DateTime.utc(2026, 4),
          monthlyAmountMinor: 9000000,
          currency: 'INR',
        ),
        throwsA(isA<SalaryException>()),
      );
      final history = await salary.history();
      expect(history.map((step) => step.revision.monthlyAmountMinor), [
        8000000,
        8800000,
      ]);
      expect(history.first.changePercent, isNull);
      expect(history.last.changePercent, closeTo(10, 0.001));
    });
  });
}
