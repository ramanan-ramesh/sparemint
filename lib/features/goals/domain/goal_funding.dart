import 'dart:math' as math;

import 'financial_goal.dart';
import 'goal_funding_records.dart';

/// The part of an investment holding that belongs to one goal or savings
/// allocation, valued at the holding's current market value.
class LinkedInvestmentValue {
  const LinkedInvestmentValue({
    required this.allocation,
    required this.holdingName,
    required this.fraction,
    required this.marketValueMinor,
    required this.costBasisMinor,
  });

  factory LinkedInvestmentValue.of(
    GoalAllocation allocation,
    HoldingValue holding,
  ) {
    final fraction = allocation.fractionOf(holding.units);
    return LinkedInvestmentValue(
      allocation: allocation,
      holdingName: holding.name,
      fraction: fraction,
      marketValueMinor: (holding.currentValueMinor * fraction).round(),
      costBasisMinor: (holding.costBasisMinor * fraction).round(),
    );
  }

  final GoalAllocation allocation;
  final String holdingName;
  final double fraction;
  final int marketValueMinor;

  /// Money actually contributed through this part of the holding.
  final int costBasisMinor;

  /// Unrealised gain or loss. Actual performance, never a projection.
  int get returnMinor => marketValueMinor - costBasisMinor;
}

/// Funding figures of a goal.
///
/// * cash net = cash contributions - cash withdrawals
/// * available cash = max(0, cash net - spending on the goal)
/// * funding value = max(cash net, spending) + linked investment value
///
/// Spending that was already paid for the goal keeps counting towards the
/// target, so buying part of the goal does not undo its progress.
class GoalFunding {
  GoalFunding({
    required this.targetMinor,
    required this.cashContributedMinor,
    required this.cashWithdrawnMinor,
    required this.spentMinor,
    this.linkedInvestments = const [],
  });

  factory GoalFunding.of(
    FinancialGoal goal,
    List<LinkedInvestmentValue> linkedInvestments,
  ) => GoalFunding(
    targetMinor: goal.targetMinor,
    cashContributedMinor: goal.cashContributedMinor,
    cashWithdrawnMinor: goal.cashWithdrawnMinor,
    spentMinor: goal.spentMinor,
    linkedInvestments: linkedInvestments,
  );

  final int targetMinor;
  final int cashContributedMinor;
  final int cashWithdrawnMinor;
  final int spentMinor;
  final List<LinkedInvestmentValue> linkedInvestments;

  int get cashNetMinor => cashContributedMinor - cashWithdrawnMinor;

  /// Cash still set aside after the purchases made for the goal.
  int get allocatedCashMinor => math.max(0, cashNetMinor - spentMinor);

  int get investmentValueMinor =>
      linkedInvestments.fold(0, (sum, item) => sum + item.marketValueMinor);

  int get investmentContributionsMinor =>
      linkedInvestments.fold(0, (sum, item) => sum + item.costBasisMinor);

  int get investmentReturnsMinor =>
      investmentValueMinor - investmentContributionsMinor;

  /// Money contributed by the user: cash plus the cost of linked investments.
  int get actualContributionsMinor =>
      cashNetMinor + investmentContributionsMinor;

  /// What can still be spent on the goal right now.
  int get availableFundingMinor => allocatedCashMinor + investmentValueMinor;

  /// Cash that counts towards the target: what is set aside plus what was
  /// already spent on the goal.
  int get cashTowardsTargetMinor => math.max(cashNetMinor, spentMinor);

  int get fundingValueMinor => cashTowardsTargetMinor + investmentValueMinor;

  int get remainingTargetMinor => math.max(0, targetMinor - fundingValueMinor);

  /// Funding value as a share of the target; above 1 when over-funded.
  double get progress => targetMinor <= 0 ? 0 : fundingValueMinor / targetMinor;

  double get progressPercent => progress * 100;

  /// Budget left after actual spending. Negative when over budget.
  int get remainingBudgetMinor => targetMinor - spentMinor;

  bool get isFunded => targetMinor > 0 && fundingValueMinor >= targetMinor;

  bool get hasFunding => fundingValueMinor > 0;
}

/// Compares the budget line items of a goal with its overall budget.
class BudgetBreakdown {
  BudgetBreakdown(this.targetMinor, this.items);

  final int targetMinor;
  final List<GoalBudgetItem> items;

  int get plannedMinor => items.fold(0, (sum, item) => sum + item.plannedMinor);

  int get spentMinor => items.fold(0, (sum, item) => sum + item.spentMinor);

  /// Part of the budget not assigned to any line item.
  int get unallocatedMinor => targetMinor - plannedMinor;

  /// The line items may leave budget unassigned but never exceed the total.
  bool get isConsistent => plannedMinor <= targetMinor;
}
