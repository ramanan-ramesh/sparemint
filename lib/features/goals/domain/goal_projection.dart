import 'dart:math' as math;

import 'financial_goal.dart';
import 'goal_funding.dart';
import 'goal_funding_records.dart';

/// Forward-looking figures of a goal. Everything here is an estimate derived
/// from the plan; nothing is a promise of future returns.
class GoalProjection {
  const GoalProjection({
    required this.plannedMonthlyContributionMinor,
    this.periodsRemaining,
    this.requiredMonthlyContributionMinor,
    this.projectedValueAtDeadlineMinor,
    this.shortfallMinor,
    this.estimatedCompletion,
    this.historicalMonthlyRateMinor,
    this.assumedAnnualReturnPercent,
  });

  final int plannedMonthlyContributionMinor;

  /// Whole months, and therefore monthly contributions, until the deadline.
  final int? periodsRemaining;
  final int? requiredMonthlyContributionMinor;
  final int? projectedValueAtDeadlineMinor;

  /// Target minus projected value: positive is a shortfall, negative a
  /// surplus. Null for goals without a deadline.
  final int? shortfallMinor;
  final DateTime? estimatedCompletion;

  /// Average net contribution per month so far, when a pattern exists.
  final int? historicalMonthlyRateMinor;

  /// The user-configured assumption used, or null when no return is assumed.
  final double? assumedAnnualReturnPercent;

  bool get usesReturnAssumption =>
      assumedAnnualReturnPercent != null && assumedAnnualReturnPercent != 0;
}

class GoalProjectionCalculator {
  const GoalProjectionCalculator._();

  static const int _maxProjectionMonths = 1200;
  static const double _averageDaysPerMonth = 30.4375;

  /// `FV = P(1+r)^n + C[((1+r)^n - 1)/r]` for end-of-period contributions.
  static double futureValue({
    required double principal,
    required double contribution,
    required double periodicRate,
    required int periods,
  }) {
    if (periods <= 0) return principal;
    if (periodicRate == 0) return principal + contribution * periods;
    final growth = math.pow(1 + periodicRate, periods).toDouble();
    return principal * growth + contribution * ((growth - 1) / periodicRate);
  }

  /// Future value for an irregular schedule. [contributions] holds the
  /// amount paid at the end of each period, first period first.
  static double futureValueOfSchedule({
    required double principal,
    required List<double> contributions,
    required double periodicRate,
  }) {
    final periods = contributions.length;
    var value = principal * math.pow(1 + periodicRate, periods).toDouble();
    for (var period = 1; period <= periods; period++) {
      value +=
          contributions[period - 1] *
          math.pow(1 + periodicRate, periods - period).toDouble();
    }
    return value;
  }

  /// Regular contribution needed to grow [principal] to [target].
  static double requiredContribution({
    required double target,
    required double principal,
    required double periodicRate,
    required int periods,
  }) {
    final grownPrincipal = periods <= 0
        ? principal
        : principal * math.pow(1 + periodicRate, periods).toDouble();
    final gap = target - grownPrincipal;
    if (gap <= 0) return 0;
    if (periods <= 0) return gap;
    if (periodicRate == 0) return gap / periods;
    final growth = math.pow(1 + periodicRate, periods).toDouble();
    return gap * periodicRate / (growth - 1);
  }

  /// Monthly rate equivalent to an annual return.
  static double monthlyRate(double? annualPercent) =>
      annualPercent == null || annualPercent == 0
      ? 0
      : math.pow(1 + annualPercent / 100, 1 / 12).toDouble() - 1;

  /// Whole months from [from] to [to]; zero when [to] is not later.
  static int wholeMonthsBetween(DateTime from, DateTime to) {
    if (!to.isAfter(from)) return 0;
    var months = (to.year - from.year) * 12 + to.month - from.month;
    if (to.day < from.day) months--;
    return math.max(0, months);
  }

  static DateTime addMonths(DateTime date, int months) {
    final target = DateTime.utc(date.year, date.month + months);
    final lastDay = DateTime.utc(target.year, target.month + 1, 0).day;
    return DateTime.utc(target.year, target.month, math.min(date.day, lastDay));
  }

  /// Average net contribution per month, or null without a meaningful
  /// pattern: at least two contributions spread over four weeks or more and
  /// a positive net amount.
  static int? historicalMonthlyRate(
    List<GoalContribution> contributions,
    DateTime now,
  ) {
    final deposits = contributions.where((item) => item.kind.sign > 0).toList();
    if (deposits.length < 2) return null;
    final first = deposits
        .map((item) => item.occurredAt)
        .reduce((a, b) => a.isBefore(b) ? a : b);
    final spanDays = now.difference(first).inHours / 24;
    if (spanDays < 28) return null;
    final net = contributions.fold(
      0,
      (sum, item) => sum + item.signedAmountMinor,
    );
    if (net <= 0) return null;
    return (net / (spanDays / _averageDaysPerMonth)).round();
  }

  static GoalProjection project({
    required FinancialGoal goal,
    required GoalFunding funding,
    required List<GoalContribution> contributions,
    required DateTime now,
  }) {
    final planned = goal.plannedMonthlyContributionMinor;
    final historical = historicalMonthlyRate(contributions, now);
    final rate = monthlyRate(goal.assumedAnnualReturnPercent);
    final cash = funding.cashTowardsTargetMinor.toDouble();
    final invested = funding.investmentValueMinor.toDouble();

    int? periods;
    int? requiredMonthly;
    int? projected;
    int? shortfall;
    final deadline = goal.targetDate;
    if (deadline != null) {
      periods = wholeMonthsBetween(now, deadline);
      projected =
          (cash +
                  futureValue(
                    principal: invested,
                    contribution: planned.toDouble(),
                    periodicRate: rate,
                    periods: periods,
                  ))
              .round();
      shortfall = goal.targetMinor - projected;
      requiredMonthly = requiredContribution(
        target: goal.targetMinor - cash,
        principal: invested,
        periodicRate: rate,
        periods: periods,
      ).ceil();
    }

    return GoalProjection(
      plannedMonthlyContributionMinor: planned,
      periodsRemaining: periods,
      requiredMonthlyContributionMinor: requiredMonthly,
      projectedValueAtDeadlineMinor: projected,
      shortfallMinor: shortfall,
      historicalMonthlyRateMinor: historical,
      assumedAnnualReturnPercent: goal.assumedAnnualReturnPercent,
      estimatedCompletion: _estimateCompletion(
        goal: goal,
        funding: funding,
        // The actual pattern wins over the plan when one exists.
        monthlyContribution: historical ?? planned,
        periodicRate: rate,
        now: now,
      ),
    );
  }

  static DateTime? _estimateCompletion({
    required FinancialGoal goal,
    required GoalFunding funding,
    required int monthlyContribution,
    required double periodicRate,
    required DateTime now,
  }) {
    if (goal.targetMinor <= 0) return null;
    if (funding.isFunded) return now;
    final cash = funding.cashTowardsTargetMinor.toDouble();
    final invested = funding.investmentValueMinor.toDouble();
    if (monthlyContribution <= 0 && (periodicRate <= 0 || invested <= 0)) {
      return null;
    }
    for (var months = 1; months <= _maxProjectionMonths; months++) {
      final value =
          cash +
          futureValue(
            principal: invested,
            contribution: monthlyContribution.toDouble(),
            periodicRate: periodicRate,
            periods: months,
          );
      if (value >= goal.targetMinor) return addMonths(now, months);
    }
    return null;
  }
}
