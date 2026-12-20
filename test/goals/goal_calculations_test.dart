import 'package:flutter_test/flutter_test.dart';
import 'package:sparemint/features/goals/domain/financial_goal.dart';
import 'package:sparemint/features/goals/domain/goal_funding.dart';
import 'package:sparemint/features/goals/domain/goal_funding_records.dart';
import 'package:sparemint/features/goals/domain/goal_projection.dart';
import 'package:sparemint/features/goals/domain/goal_status.dart';

final DateTime now = DateTime.utc(2026, 12, 20);

FinancialGoal goal({
  int target = 10000000,
  DateTime? targetDate,
  DateTime? startDate,
  int planned = 0,
  int contributed = 0,
  int withdrawn = 0,
  int spent = 0,
  double? assumedReturn,
  GoalLifecycle lifecycle = GoalLifecycle.active,
}) => FinancialGoal(
  id: 'g',
  name: 'Holiday',
  category: GoalCategory.trip,
  currency: 'INR',
  targetMinor: target,
  targetDate: targetDate,
  startDate: startDate ?? DateTime.utc(2026, 6, 20),
  plannedContributionMinor: planned,
  cashContributedMinor: contributed,
  cashWithdrawnMinor: withdrawn,
  spentMinor: spent,
  assumedAnnualReturnPercent: assumedReturn,
  lifecycle: lifecycle,
  createdAt: DateTime.utc(2026, 6, 20),
);

LinkedInvestmentValue linked(int value, int cost) => LinkedInvestmentValue(
  allocation: GoalAllocation(
    id: 'a',
    owner: const FundingOwner.goal('g'),
    holdingId: 'h',
    basis: AllocationBasis.percentage,
    value: 100,
    createdAt: now,
  ),
  holdingName: 'Index fund',
  fraction: 1,
  marketValueMinor: value,
  costBasisMinor: cost,
);

GoalContribution deposit(int amount, DateTime at) => GoalContribution(
  id: 'c${at.microsecondsSinceEpoch}',
  owner: const FundingOwner.goal('g'),
  kind: GoalContributionKind.cashContribution,
  amountMinor: amount,
  currency: 'INR',
  occurredAt: at,
);

GoalStatus statusOf(FinancialGoal goal, [List<LinkedInvestmentValue>? links]) {
  final funding = GoalFunding.of(goal, links ?? const []);
  return GoalStatusEvaluator.evaluate(
    goal: goal,
    funding: funding,
    projection: GoalProjectionCalculator.project(
      goal: goal,
      funding: funding,
      contributions: const [],
      now: now,
    ),
    now: now,
  );
}

void main() {
  group('GoalFunding', () {
    test('progress and remaining target follow the funding value', () {
      final funding = GoalFunding.of(goal(contributed: 2500000), const []);
      expect(funding.fundingValueMinor, 2500000);
      expect(funding.remainingTargetMinor, 7500000);
      expect(funding.progressPercent, 25);
      expect(funding.remainingBudgetMinor, 10000000);
    });

    test('distinguishes cash, investment value, contributions and returns', () {
      final funding = GoalFunding.of(goal(contributed: 2000000), [
        linked(3300000, 3000000),
      ]);
      expect(funding.allocatedCashMinor, 2000000);
      expect(funding.investmentValueMinor, 3300000);
      expect(funding.actualContributionsMinor, 5000000);
      expect(funding.investmentReturnsMinor, 300000);
      expect(funding.fundingValueMinor, 5300000);
    });

    test('a purchase lowers available funding and budget, not progress', () {
      final funding = GoalFunding.of(
        goal(contributed: 6000000, spent: 3500000),
        const [],
      );
      expect(funding.availableFundingMinor, 2500000);
      expect(funding.remainingBudgetMinor, 6500000);
      expect(funding.fundingValueMinor, 6000000);
    });

    test('spending beyond the cash set aside still counts once', () {
      final funding = GoalFunding.of(
        goal(contributed: 1000000, spent: 3500000),
        const [],
      );
      expect(funding.allocatedCashMinor, 0);
      expect(funding.fundingValueMinor, 3500000);
    });

    test('budget breakdown reports unallocated and inconsistent totals', () {
      GoalBudgetItem item(String name, int planned) => GoalBudgetItem(
        id: name,
        goalId: 'g',
        name: name,
        plannedMinor: planned,
      );
      final partial = BudgetBreakdown(10000000, [
        item('Flights', 4000000),
        item('Stay', 3500000),
      ]);
      expect(partial.isConsistent, isTrue);
      expect(partial.unallocatedMinor, 2500000);
      expect(
        BudgetBreakdown(10000000, [item('Flights', 10000001)]).isConsistent,
        isFalse,
      );
    });
  });

  group('GoalProjectionCalculator', () {
    test('future value without return is principal plus contributions', () {
      expect(
        GoalProjectionCalculator.futureValue(
          principal: 1000,
          contribution: 100,
          periodicRate: 0,
          periods: 12,
        ),
        2200,
      );
    });

    test('future value compounds principal and end-of-period payments', () {
      // 1000 * 1.01^12 + 100 * ((1.01^12 - 1) / 0.01)
      expect(
        GoalProjectionCalculator.futureValue(
          principal: 1000,
          contribution: 100,
          periodicRate: 0.01,
          periods: 12,
        ),
        closeTo(2395.08, 0.01),
      );
    });

    test('a regular schedule matches the closed formula', () {
      expect(
        GoalProjectionCalculator.futureValueOfSchedule(
          principal: 1000,
          contributions: List.filled(12, 100),
          periodicRate: 0.01,
        ),
        closeTo(2395.08, 0.01),
      );
    });

    test('an irregular schedule compounds each payment from its own date', () {
      // 500 paid after period 1 grows for two periods, 200 after period 3
      // does not grow: 500 * 1.1^2 + 200.
      expect(
        GoalProjectionCalculator.futureValueOfSchedule(
          principal: 0,
          contributions: [500, 0, 200],
          periodicRate: 0.1,
        ),
        closeTo(805, 0.0001),
      );
    });

    test('required contribution closes the gap by the deadline', () {
      final required = GoalProjectionCalculator.requiredContribution(
        target: 2395.08,
        principal: 1000,
        periodicRate: 0.01,
        periods: 12,
      );
      expect(required, closeTo(100, 0.01));
      expect(
        GoalProjectionCalculator.requiredContribution(
          target: 2200,
          principal: 1000,
          periodicRate: 0,
          periods: 12,
        ),
        100,
      );
    });

    test('counts whole months until the deadline', () {
      expect(
        GoalProjectionCalculator.wholeMonthsBetween(
          DateTime.utc(2026, 12, 20),
          DateTime.utc(2027, 6, 20),
        ),
        6,
      );
      expect(
        GoalProjectionCalculator.wholeMonthsBetween(
          DateTime.utc(2026, 12, 20),
          DateTime.utc(2027, 6, 19),
        ),
        5,
      );
    });

    test('projects monthly contributions for a goal with a deadline', () {
      final g = goal(
        contributed: 4000000,
        planned: 500000,
        targetDate: DateTime.utc(2027, 6, 20),
      );
      final projection = GoalProjectionCalculator.project(
        goal: g,
        funding: GoalFunding.of(g, const []),
        contributions: const [],
        now: now,
      );
      expect(projection.periodsRemaining, 6);
      expect(projection.projectedValueAtDeadlineMinor, 7000000);
      expect(projection.shortfallMinor, 3000000);
      expect(projection.requiredMonthlyContributionMinor, 1000000);
      expect(projection.usesReturnAssumption, isFalse);
      expect(projection.estimatedCompletion, DateTime.utc(2027, 12, 20));
    });

    test('applies a return only when the user configured one', () {
      final plain = goal(
        planned: 500000,
        targetDate: DateTime.utc(2028, 12, 20),
      );
      final assumed = goal(
        planned: 500000,
        targetDate: DateTime.utc(2028, 12, 20),
        assumedReturn: 8,
      );
      int projected(FinancialGoal g) => GoalProjectionCalculator.project(
        goal: g,
        funding: GoalFunding.of(g, [linked(2000000, 2000000)]),
        contributions: const [],
        now: now,
      ).projectedValueAtDeadlineMinor!;

      expect(projected(plain), 2000000 + 24 * 500000);
      expect(projected(assumed), greaterThan(projected(plain)));
    });

    test('a goal without deadline shows the historical rate', () {
      final g = goal(contributed: 3000000);
      final projection = GoalProjectionCalculator.project(
        goal: g,
        funding: GoalFunding.of(g, const []),
        contributions: [
          deposit(1000000, DateTime.utc(2026, 9, 20)),
          deposit(1000000, DateTime.utc(2026, 10, 20)),
          deposit(1000000, DateTime.utc(2026, 11, 20)),
        ],
        now: now,
      );
      expect(projection.periodsRemaining, isNull);
      expect(projection.shortfallMinor, isNull);
      expect(projection.historicalMonthlyRateMinor, closeTo(1003400, 2000));
      expect(projection.estimatedCompletion, DateTime.utc(2027, 7, 20));
    });

    test('no estimate without a meaningful contribution pattern', () {
      final g = goal(contributed: 1000000);
      final projection = GoalProjectionCalculator.project(
        goal: g,
        funding: GoalFunding.of(g, const []),
        contributions: [deposit(1000000, DateTime.utc(2026, 12, 10))],
        now: now,
      );
      expect(projection.historicalMonthlyRateMinor, isNull);
      expect(projection.estimatedCompletion, isNull);
    });
  });

  group('GoalStatusEvaluator', () {
    final deadline = DateTime.utc(2027, 6, 20);

    test('planning before anything is funded or planned', () {
      expect(statusOf(goal()), GoalStatus.planning);
      expect(statusOf(goal(targetDate: deadline)), GoalStatus.planning);
      expect(
        statusOf(goal(contributed: 100, startDate: DateTime.utc(2027))),
        GoalStatus.planning,
      );
    });

    test('active when funded without a deadline', () {
      expect(statusOf(goal(contributed: 100000)), GoalStatus.active);
    });

    test('on track when the plan reaches the target in time', () {
      expect(
        statusOf(
          goal(contributed: 4000000, planned: 1000000, targetDate: deadline),
        ),
        GoalStatus.onTrack,
      );
    });

    test('at risk for a small projected shortfall', () {
      expect(
        statusOf(
          goal(contributed: 4000000, planned: 800000, targetDate: deadline),
        ),
        GoalStatus.atRisk,
      );
    });

    test('behind schedule for a large shortfall or a passed deadline', () {
      expect(
        statusOf(
          goal(contributed: 4000000, planned: 100000, targetDate: deadline),
        ),
        GoalStatus.behindSchedule,
      );
      expect(
        statusOf(
          goal(
            contributed: 4000000,
            planned: 9000000,
            targetDate: DateTime.utc(2026, 12, 1),
          ),
        ),
        GoalStatus.behindSchedule,
      );
    });

    test('completed when funded, including through investments', () {
      expect(statusOf(goal(contributed: 10000000)), GoalStatus.completed);
      expect(
        statusOf(goal(contributed: 4000000), [linked(6000000, 5000000)]),
        GoalStatus.completed,
      );
    });

    test('user decisions win over derived status', () {
      expect(
        statusOf(goal(contributed: 10000000, lifecycle: GoalLifecycle.paused)),
        GoalStatus.paused,
      );
      expect(
        statusOf(goal(lifecycle: GoalLifecycle.cancelled)),
        GoalStatus.cancelled,
      );
    });
  });
}
