import '../../../core/money.dart';
import '../../../core/period.dart';
import '../../events/domain/financial_aggregate.dart';
import '../../goals/application/goal_service.dart';
import '../../goals/domain/goal_status.dart';
import '../../ingestion/domain/categories.dart';
import 'salary.dart';

enum InsightKind {
  spendingChange,
  savingsRateChange,
  categoryTrend,
  salaryChange,
  spendingVsSalary,
  goalAtRisk,
  investmentReturnChange,
  recurringExpense,
}

enum InsightTone { positive, neutral, warning }

/// A statement about the user's finances together with the calculation
/// that backs it. Anyone can recompute it from [evidence] with [formula].
class Insight {
  const Insight({
    required this.id,
    required this.kind,
    required this.tone,
    required this.title,
    required this.message,
    required this.formula,
    required this.evidence,
  });

  final String id;
  final InsightKind kind;
  final InsightTone tone;
  final String title;
  final String message;

  /// How the numbers in [message] were derived.
  final String formula;

  /// The inputs and results of the calculation.
  final Map<String, num> evidence;
}

/// Deterministic insight rules. Each rule is a pure function of aggregates,
/// goal snapshots or salary history and returns null when its condition
/// does not hold. Nothing here predicts, learns or advises.
class InsightRules {
  const InsightRules._();

  /// Month-over-month changes below this share are not worth mentioning.
  static const double minimumChange = 0.05;

  /// A merchant is recurring when its monthly totals stay within this
  /// share of their average.
  static const double recurringTolerance = 0.10;

  static const List<String> _monthNames = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];

  static String monthName(String monthKey) =>
      _monthNames[int.parse(monthKey.substring(5, 7)) - 1];

  static String _percent(double share) =>
      '${(share.abs() * 100).toStringAsFixed(share.abs() < 0.1 ? 1 : 0)}%';

  /// Spending of [current] compared with the month before.
  static Insight? spendingChange(
    FinancialAggregate current,
    FinancialAggregate previous,
  ) {
    if (previous.expense <= 0 || current.expense <= 0) return null;
    final change = (current.expense - previous.expense) / previous.expense;
    if (change.abs() < minimumChange) return null;
    final up = change > 0;
    return Insight(
      id: 'spending-${current.period}',
      kind: InsightKind.spendingChange,
      tone: up ? InsightTone.warning : InsightTone.positive,
      title: up ? 'Spending went up' : 'Spending went down',
      message:
          'You spent ${Money.format(current.expense, current.currency)} in '
          '${monthName(current.period)}, ${_percent(change)} '
          '${up ? 'more' : 'less'} than in ${monthName(previous.period)} '
          '(${Money.format(previous.expense, previous.currency)}).',
      formula: '(spending this month - spending last month) / last month',
      evidence: {
        'current': current.expense,
        'previous': previous.expense,
        'changePercent': change * 100,
      },
    );
  }

  /// Savings rate of a quarter compared with the quarter before.
  static Insight? savingsRateChange({
    required String quarter,
    required FinancialAggregate current,
    required String previousQuarter,
    required FinancialAggregate previous,
  }) {
    final now = current.savingsRate;
    final before = previous.savingsRate;
    if (now == null || before == null) return null;
    final points = (now - before) * 100;
    if (points.abs() < 1) return null;
    final improved = points > 0;
    return Insight(
      id: 'savings-rate-$quarter',
      kind: InsightKind.savingsRateChange,
      tone: improved ? InsightTone.positive : InsightTone.warning,
      title: improved ? 'Savings rate improved' : 'Savings rate dropped',
      message:
          'You kept ${(now * 100).toStringAsFixed(0)}% of your income in '
          '${quarter.substring(5)} ${quarter.substring(0, 4)}, compared with '
          '${(before * 100).toStringAsFixed(0)}% in '
          '${previousQuarter.substring(5)} ${previousQuarter.substring(0, 4)}.',
      formula: '(income - spending) / income, per quarter',
      evidence: {
        'currentRatePercent': now * 100,
        'previousRatePercent': before * 100,
        'changePoints': points,
      },
    );
  }

  /// Categories whose spending rose in each of three consecutive months by
  /// at least 10% overall. [months] holds exactly three, oldest first.
  static List<Insight> categoryTrends(List<FinancialAggregate> months) {
    if (months.length != 3) return const [];
    final series = [
      for (final month in months)
        month.dimension(Metrics.expenseCategoryPrefix),
    ];
    final insights = <Insight>[];
    for (final category in series.last.keys) {
      final a = series[0][category] ?? 0;
      final b = series[1][category] ?? 0;
      final c = series[2][category] ?? 0;
      if (a <= 0 || !(a < b && b < c) || c < a * 1.1) continue;
      final currency = months.last.currency;
      insights.add(
        Insight(
          id: 'trend-$category-${months.last.period}',
          kind: InsightKind.categoryTrend,
          tone: InsightTone.warning,
          title: '${Categories.label(category)} keeps rising',
          message:
              '${Categories.label(category)} spending rose three months in a '
              'row: ${Money.format(a, currency)} in '
              '${monthName(months[0].period)}, ${Money.format(b, currency)} '
              'in ${monthName(months[1].period)} and '
              '${Money.format(c, currency)} in ${monthName(months[2].period)}.',
          formula: 'category total strictly higher in each of three months',
          evidence: {
            'first': a,
            'second': b,
            'third': c,
            'growthPercent': (c - a) / a * 100,
          },
        ),
      );
    }
    insights.sort(
      (x, y) =>
          y.evidence['growthPercent']!.compareTo(x.evidence['growthPercent']!),
    );
    return insights;
  }

  /// The latest salary revision compared with the one before it.
  static Insight? salaryChange(List<SalaryStep> history) {
    if (history.isEmpty) return null;
    final latest = history.last;
    final percent = latest.changePercent;
    if (percent == null || percent == 0) return null;
    final up = percent > 0;
    final currency = latest.revision.currency;
    return Insight(
      id: 'salary-${latest.revision.id}',
      kind: InsightKind.salaryChange,
      tone: up ? InsightTone.positive : InsightTone.warning,
      title: up ? 'Salary increased' : 'Salary decreased',
      message:
          'Your monthly salary changed by '
          '${up ? '+' : '-'}${percent.abs().toStringAsFixed(1)}%: from '
          '${Money.format(latest.previous!.monthlyAmountMinor, currency)} to '
          '${Money.format(latest.revision.monthlyAmountMinor, currency)}.',
      formula: '(new salary - previous salary) / previous salary',
      evidence: {
        'current': latest.revision.monthlyAmountMinor,
        'previous': latest.previous!.monthlyAmountMinor,
        'changePercent': percent,
      },
    );
  }

  /// Whether average monthly spending grew faster than salary across the
  /// latest revision. [before] and [after] are the complete months on
  /// either side of the revision's effective month.
  static Insight? spendingVsSalary({
    required SalaryStep latest,
    required List<FinancialAggregate> before,
    required List<FinancialAggregate> after,
  }) {
    final salaryGrowth = latest.changePercent;
    if (salaryGrowth == null || before.isEmpty || after.isEmpty) return null;
    double average(List<FinancialAggregate> months) =>
        months.fold(0, (sum, month) => sum + month.expense) / months.length;
    final spendBefore = average(before);
    final spendAfter = average(after);
    if (spendBefore <= 0) return null;
    final spendingGrowth = (spendAfter - spendBefore) / spendBefore * 100;
    if (spendingGrowth <= salaryGrowth) return null;
    return Insight(
      id: 'spending-vs-salary-${latest.revision.id}',
      kind: InsightKind.spendingVsSalary,
      tone: InsightTone.warning,
      title: 'Spending grew faster than salary',
      message:
          'Since your last salary revision, average monthly spending grew '
          '${spendingGrowth.toStringAsFixed(0)}% while salary changed '
          '${salaryGrowth.toStringAsFixed(0)}%.',
      formula:
          'average monthly spending after the revision vs before, compared '
          'with the salary change',
      evidence: {
        'spendingBefore': spendBefore,
        'spendingAfter': spendAfter,
        'spendingGrowthPercent': spendingGrowth,
        'salaryGrowthPercent': salaryGrowth,
      },
    );
  }

  /// A goal with a deadline that the plan does not reach in time.
  static Insight? goalAtRisk(GoalSnapshot snapshot) {
    final shortfall = snapshot.projection.shortfallMinor;
    if (snapshot.status != GoalStatus.atRisk &&
        snapshot.status != GoalStatus.behindSchedule) {
      return null;
    }
    if (shortfall == null || shortfall <= 0) return null;
    final goal = snapshot.goal;
    final requiredMonthly =
        snapshot.projection.requiredMonthlyContributionMinor ?? 0;
    return Insight(
      id: 'goal-${goal.id}',
      kind: InsightKind.goalAtRisk,
      tone: InsightTone.warning,
      title: '${goal.name} may miss its date',
      message:
          'At the planned ${Money.format(snapshot.projection.plannedMonthlyContributionMinor, goal.currency)} '
          'per month, ${goal.name} is projected to be '
          '${Money.format(shortfall, goal.currency, whole: true)} short on its target '
          'date. Reaching it would take '
          '${Money.format(requiredMonthly, goal.currency, whole: true)} per month.',
      formula:
          'target - (current funding + planned contributions until the '
          'target date)',
      evidence: {
        'target': goal.targetMinor,
        'funding': snapshot.funding.fundingValueMinor,
        'projected': snapshot.projection.projectedValueAtDeadlineMinor ?? 0,
        'shortfall': shortfall,
        'requiredMonthly': requiredMonthly,
        'plannedMonthly': snapshot.projection.plannedMonthlyContributionMinor,
      },
    );
  }

  /// Return of the portfolio in one month:
  /// `value at end - value at start - contributions + withdrawals +
  /// cash dividends`.
  static int monthlyInvestmentReturn({
    required int valueAtStart,
    required int valueAtEnd,
    required FinancialAggregate month,
  }) =>
      valueAtEnd -
      valueAtStart -
      month.metric(Metrics.investmentContributionTotal) +
      month.metric(Metrics.investmentWithdrawalTotal) +
      month.metric(Metrics.investmentDividendCash);

  static Insight? investmentReturnChange({
    required String month,
    required String previousMonth,
    required int currentReturn,
    required int previousReturn,
    required String currency,
  }) {
    if (currentReturn == previousReturn) return null;
    final up = currentReturn > previousReturn;
    return Insight(
      id: 'investment-return-$month',
      kind: InsightKind.investmentReturnChange,
      tone: currentReturn >= 0 ? InsightTone.positive : InsightTone.warning,
      title: up ? 'Investment returns improved' : 'Investment returns fell',
      message:
          'Your investments returned '
          '${Money.format(currentReturn, currency, signed: true)} in '
          '${monthName(month)}, compared with '
          '${Money.format(previousReturn, currency, signed: true)} in '
          '${monthName(previousMonth)}. This is past performance, not a '
          'forecast.',
      formula:
          'value at month end - value at month start - contributions + '
          'withdrawals + cash dividends',
      evidence: {'current': currentReturn, 'previous': previousReturn},
    );
  }

  /// Merchants paid a similar amount in each of three consecutive months.
  /// [months] holds exactly three, oldest first.
  static List<Insight> recurringExpenses(
    List<FinancialAggregate> months,
    Map<String, String> merchantNames,
  ) {
    if (months.length != 3) return const [];
    final series = [
      for (final month in months)
        month.dimension(Metrics.expenseMerchantPrefix),
    ];
    final insights = <Insight>[];
    for (final merchant in series.last.keys) {
      final amounts = [for (final month in series) month[merchant] ?? 0];
      if (amounts.any((amount) => amount <= 0)) continue;
      final average = amounts.reduce((a, b) => a + b) / amounts.length;
      final stable = amounts.every(
        (amount) => (amount - average).abs() <= average * recurringTolerance,
      );
      if (!stable) continue;
      final name = merchantNames[merchant] ?? merchant;
      insights.add(
        Insight(
          id: 'recurring-$merchant-${months.last.period}',
          kind: InsightKind.recurringExpense,
          tone: InsightTone.neutral,
          title: '$name looks recurring',
          message:
              'You paid $name about '
              '${Money.format(average.round(), months.last.currency)} in each '
              'of the last three months.',
          formula:
              'merchant total within 10% of its three-month average in every '
              'month',
          evidence: {
            'first': amounts[0],
            'second': amounts[1],
            'third': amounts[2],
            'average': average,
          },
        ),
      );
    }
    insights.sort(
      (x, y) => y.evidence['average']!.compareTo(x.evidence['average']!),
    );
    return insights;
  }

  /// The complete months on either side of a revision, up to [span] each.
  static ({List<String> before, List<String> after}) monthsAroundRevision(
    DateTime effectiveFrom,
    String currentMonth, {
    int span = 3,
  }) {
    final effective = Period.monthKey(effectiveFrom);
    final available = Period.monthsBetween(effective, currentMonth);
    final count = available < span ? available : span;
    return (
      before: [for (var i = span; i >= 1; i--) Period.addMonths(effective, -i)],
      after: [for (var i = 0; i < count; i++) Period.addMonths(effective, i)],
    );
  }
}
