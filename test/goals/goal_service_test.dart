import 'package:flutter_test/flutter_test.dart';
import 'package:sparemint/features/events/domain/financial_aggregate.dart';
import 'package:sparemint/features/goals/application/goal_service.dart';
import 'package:sparemint/features/goals/domain/allocation_rules.dart';
import 'package:sparemint/features/goals/domain/financial_goal.dart';
import 'package:sparemint/features/goals/domain/goal_funding_records.dart';
import 'package:sparemint/features/goals/domain/goal_status.dart';

import '../support/test_store.dart';
import '../support/accounting_harness.dart';

void main() {
  late AccountingHarness h;
  late FinancialGoal trip;

  Future<GoalSnapshot> snapshot([String? goalId]) async =>
      (await h.goals.overview()).goals.firstWhere(
        (item) => item.goal.id == (goalId ?? trip.id),
      );

  final throwsValidation = throwsA(isA<GoalValidationException>());

  setUp(() async {
    h = AccountingHarness(await openTestStore());
    await h.seedInstruments();
    trip = await h.goals.createGoal(
      name: 'Japan trip',
      category: GoalCategory.trip,
      targetMinor: 10000000,
      currency: 'INR',
      startDate: DateTime.utc(2026, 6, 20),
    );
  });

  test('a contribution funds the goal and is not an expense', () async {
    await h.goals.contribute(FundingOwner.goal(trip.id), 1000000);

    final month = await h.month();
    expect(month.expense, 0);
    expect(month.metric(Metrics.goalContributionTotal), 1000000);
    expect(month.savingsContributions, 1000000);
    final goal = await snapshot();
    expect(goal.funding.fundingValueMinor, 1000000);
    expect(goal.funding.progressPercent, 10);
    expect(goal.contributions, hasLength(1));
    expect(await h.balance('bank'), 10000000, reason: 'earmark only');
  });

  test(
    'a goal purchase is spending once and reduces available funding',
    () async {
      await h.goals.contribute(FundingOwner.goal(trip.id), 5000000);
      await h.goals.recordExpense(
        trip.id,
        3500000,
        categoryId: 'travel',
        accountId: 'bank',
      );

      final month = await h.month();
      expect(month.expense, 3500000);
      expect(month.metric(Metrics.goalExpenseTotal), 3500000);
      expect(month.dimension(Metrics.goalExpensePrefix), {trip.id: 3500000});
      final goal = await snapshot();
      expect(goal.funding.availableFundingMinor, 1500000);
      expect(goal.funding.remainingBudgetMinor, 6500000);
      expect(goal.funding.fundingValueMinor, 5000000);
      expect(await h.balance('bank'), 10000000 - 3500000);
    },
  );

  test('budget items must fit into the goal budget', () async {
    final flights = await h.goals.addBudgetItem(trip.id, 'Flights', 4000000);
    await h.goals.addBudgetItem(trip.id, 'Stay', 3500000);
    await expectLater(
      h.goals.addBudgetItem(trip.id, 'Shopping', 2500001),
      throwsValidation,
    );
    await expectLater(
      h.goals.updateGoal(trip.copyWith(targetMinor: 7000000)),
      throwsValidation,
    );

    await h.goals.recordExpense(trip.id, 3800000, budgetItemId: flights.id);
    final goal = await snapshot();
    expect(goal.budget.plannedMinor, 7500000);
    expect(goal.budget.unallocatedMinor, 2500000);
    expect(
      goal.budget.items
          .firstWhere((item) => item.id == flights.id)
          .remainingMinor,
      200000,
    );
  });

  test('editing a goal keeps its funding counters', () async {
    await h.goals.contribute(FundingOwner.goal(trip.id), 1000000);
    await h.goals.updateGoal(trip.copyWith(name: 'Tokyo trip'));
    final goal = await snapshot();
    expect(goal.goal.name, 'Tokyo trip');
    expect(goal.funding.fundingValueMinor, 1000000);
  });

  test('withdrawals are limited to the cash still set aside', () async {
    final owner = FundingOwner.goal(trip.id);
    await h.goals.contribute(owner, 2000000);
    await h.goals.recordExpense(trip.id, 500000);
    await expectLater(h.goals.withdraw(owner, 1500001), throwsValidation);
    await h.goals.withdraw(owner, 1500000);
    expect((await snapshot()).funding.allocatedCashMinor, 0);
    expect((await h.month()).metric(Metrics.goalWithdrawalTotal), 1500000);
  });

  test('a goal without deadline is active and shows progress', () async {
    await h.goals.contribute(FundingOwner.goal(trip.id), 2500000);
    final goal = await snapshot();
    expect(goal.status, GoalStatus.active);
    expect(goal.projection.periodsRemaining, isNull);
    expect(goal.funding.progressPercent, 25);
  });

  test('a goal completes when its funding reaches the target', () async {
    await h.goals.contribute(FundingOwner.goal(trip.id), 10000000);
    final goal = await snapshot();
    expect(goal.status, GoalStatus.completed);
    expect(goal.funding.remainingTargetMinor, 0);
  });

  test('general savings accumulate without target or deadline', () async {
    final pot = await h.goals.createSavings(name: 'Rainy day', currency: 'INR');
    final owner = FundingOwner.savings(pot.id);
    await h.goals.contribute(owner, 500000, at: DateTime.utc(2026, 11, 5));
    await h.goals.contribute(owner, 700000, at: DateTime.utc(2026, 12, 5));
    await h.goals.withdraw(owner, 200000, at: DateTime.utc(2026, 12, 10));
    h.holdings.put('fund', valueMinor: 1100000, costMinor: 1000000);
    await h.goals.linkInvestment(
      owner,
      'fund',
      basis: AllocationBasis.percentage,
      value: 50,
    );

    final overview = await h.goals.overview();
    final savings = overview.savings.single;
    expect(savings.cashBalanceMinor, 1000000);
    expect(savings.investmentValueMinor, 550000);
    expect(savings.investmentReturnsMinor, 50000);
    expect(savings.contributedMinor, 1500000);
    expect(savings.balanceMinor, 1550000);
    expect(savings.history.map((point) => point.contributedMinor), [
      500000,
      1200000,
      1000000,
    ]);
    expect(overview.savingsBalanceByCurrency, {'INR': 1550000});
    expect((await h.month()).expense, 0);
    expect((await h.month()).metric(Metrics.savingsContributionTotal), 700000);
  });

  group('linked investments', () {
    setUp(
      () => h.holdings.put('fund', valueMinor: 4000000, costMinor: 3600000),
    );

    test('market value of the linked part counts towards progress', () async {
      await h.goals.contribute(FundingOwner.goal(trip.id), 1000000);
      await h.goals.linkInvestment(
        FundingOwner.goal(trip.id),
        'fund',
        basis: AllocationBasis.percentage,
        value: 50,
      );
      final goal = await snapshot();
      expect(goal.funding.investmentValueMinor, 2000000);
      expect(goal.funding.investmentReturnsMinor, 200000);
      expect(goal.funding.fundingValueMinor, 3000000);
    });

    test('appreciation raises progress without any new contribution', () async {
      await h.goals.linkInvestment(
        FundingOwner.goal(trip.id),
        'fund',
        basis: AllocationBasis.units,
        value: 25,
      );
      expect((await snapshot()).funding.fundingValueMinor, 1000000);

      h.holdings.put('fund', valueMinor: 4800000, costMinor: 3600000);
      final goal = await snapshot();
      expect(goal.funding.fundingValueMinor, 1200000);
      expect(goal.funding.actualContributionsMinor, 900000);
      expect((await h.month()).income, 0, reason: 'appreciation is not income');
    });

    test('a holding cannot be allocated to goals beyond 100%', () async {
      final car = await h.goals.createGoal(
        name: 'Car',
        category: GoalCategory.vehicle,
        targetMinor: 50000000,
        currency: 'INR',
      );
      final pot = await h.goals.createSavings(name: 'Pot', currency: 'INR');
      await h.goals.linkInvestment(
        FundingOwner.goal(trip.id),
        'fund',
        basis: AllocationBasis.percentage,
        value: 60,
      );
      await h.goals.linkInvestment(
        FundingOwner.goal(car.id),
        'fund',
        basis: AllocationBasis.units,
        value: 30,
      );
      await expectLater(
        h.goals.linkInvestment(
          FundingOwner.savings(pot.id),
          'fund',
          basis: AllocationBasis.percentage,
          value: 10.5,
        ),
        throwsValidation,
      );
      await h.goals.linkInvestment(
        FundingOwner.savings(pot.id),
        'fund',
        basis: AllocationBasis.percentage,
        value: 10,
      );

      final overview = await h.goals.overview();
      final allocated =
          overview.goals.fold(
            0,
            (sum, goal) => sum + goal.funding.investmentValueMinor,
          ) +
          overview.savings.single.investmentValueMinor;
      expect(allocated, 4000000, reason: 'the holding is counted exactly once');
    });

    test('the same holding cannot be linked twice to one goal', () async {
      final owner = FundingOwner.goal(trip.id);
      final link = await h.goals.linkInvestment(
        owner,
        'fund',
        basis: AllocationBasis.percentage,
        value: 40,
      );
      await expectLater(
        h.goals.linkInvestment(
          owner,
          'fund',
          basis: AllocationBasis.percentage,
          value: 10,
        ),
        throwsValidation,
      );
      await h.goals.updateAllocation(link.id, 100);
      await expectLater(
        h.goals.updateAllocation(link.id, 101),
        throwsValidation,
      );
    });
  });

  test('a funded goal cannot be deleted', () async {
    await h.goals.contribute(FundingOwner.goal(trip.id), 100000);
    await expectLater(h.goals.deleteGoal(trip.id), throwsValidation);
    await h.goals.withdraw(FundingOwner.goal(trip.id), 100000);
    await h.goals.deleteGoal(trip.id);
    expect((await h.goals.overview()).goals, isEmpty);
  });
}
