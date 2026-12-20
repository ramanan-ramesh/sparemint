import '../../../core/clock.dart';
import '../../../core/period.dart';
import '../../events/data/aggregate_repository.dart';
import '../../events/domain/financial_aggregate.dart';
import '../../goals/application/goal_service.dart';
import '../../ingestion/data/ingestion_repository.dart';
import '../../investments/application/investment_service.dart';
import '../domain/insight_rules.dart';
import '../domain/salary.dart';

enum ReportRange {
  daily('Daily'),
  monthly('Monthly'),
  yearly('Yearly');

  const ReportRange(this.label);

  final String label;
}

/// Reads aggregates, goals, salary history and valuations and turns them
/// into chart series and insights. It never reads individual events.
class InsightsService {
  InsightsService({
    required this._aggregates,
    required this._goals,
    required this._salary,
    required this._investments,
    required this._ingestion,
    required this._clock,
    this.reportingOffset = Duration.zero,
  });

  static const int dailyPoints = 14;
  static const int monthlyPoints = 6;
  static const int yearlyPoints = 5;

  final AggregateRepository _aggregates;
  final GoalService _goals;
  final SalaryService _salary;
  final InvestmentService _investments;
  final IngestionRepository _ingestion;
  final Clock _clock;

  /// Offset from UTC of the calendar used for "today" and "this month".
  final Duration reportingOffset;

  DateTime get _today => _clock.nowUtc().add(reportingOffset);

  String get currentMonth => Period.monthKey(_today);

  /// Currencies with activity; the default currency when there is none.
  Future<List<String>> currencies() async {
    final found = (await _aggregates.currencies()).toList()..sort();
    return found.isEmpty ? const ['INR'] : found;
  }

  /// Aggregates for the chart of [range], oldest first, ending today.
  Future<List<FinancialAggregate>> series(
    ReportRange range,
    String currency,
  ) async {
    switch (range) {
      case ReportRange.daily:
        final today = DateTime.utc(_today.year, _today.month, _today.day);
        return _aggregates.days([
          for (var i = dailyPoints - 1; i >= 0; i--)
            Period.dayKey(today.subtract(Duration(days: i))),
        ], currency);
      case ReportRange.monthly:
        return _aggregates.months(
          Period.lastMonths(currentMonth, monthlyPoints),
          currency,
        );
      case ReportRange.yearly:
        final active = await _aggregates.activeMonths(currency);
        final thisYear = _today.year;
        final firstYear = active.isEmpty
            ? thisYear
            : int.parse(Period.yearOfMonth(active.first));
        final start = firstYear < thisYear - yearlyPoints + 1
            ? thisYear - yearlyPoints + 1
            : firstYear;
        return Future.wait([
          for (var year = start; year <= thisYear; year++)
            _aggregates.year(year.toString().padLeft(4, '0'), currency),
        ]);
    }
  }

  /// Every insight whose rule currently holds for [currency], warnings
  /// first. Month comparisons use complete months only, so a half-finished
  /// month is never compared with a full one.
  Future<List<Insight>> insights(String currency) async {
    final current = currentMonth;
    final lastComplete = Period.addMonths(current, -1);
    final recent = await _aggregates.months(
      Period.lastMonths(lastComplete, 3),
      currency,
    );
    final insights = <Insight>[];
    void add(Insight? insight) {
      if (insight != null) insights.add(insight);
    }

    add(InsightRules.spendingChange(recent[2], recent[1]));

    final quarter = Period.previousQuarter(Period.quarterKey(current));
    final earlier = Period.previousQuarter(quarter);
    add(
      InsightRules.savingsRateChange(
        quarter: quarter,
        current: await _quarter(quarter, currency),
        previousQuarter: earlier,
        previous: await _quarter(earlier, currency),
      ),
    );

    insights.addAll(InsightRules.categoryTrends(recent).take(2));

    final history = [
      for (final step in await _salary.history())
        if (step.revision.currency == currency) step,
    ];
    add(InsightRules.salaryChange(history));
    if (history.isNotEmpty) {
      final months = InsightRules.monthsAroundRevision(
        history.last.revision.effectiveFrom,
        current,
      );
      add(
        InsightRules.spendingVsSalary(
          latest: history.last,
          before: (await _aggregates.months(
            months.before,
            currency,
          )).where((month) => month.expense > 0).toList(),
          after: await _aggregates.months(months.after, currency),
        ),
      );
    }

    for (final goal in (await _goals.overview()).goals) {
      if (goal.goal.currency == currency) add(InsightRules.goalAtRisk(goal));
    }

    final valueMonths = Period.lastMonths(lastComplete, 3);
    final values = await _investments.valueByMonth(currency, valueMonths);
    if ((values[valueMonths[0]] ?? 0) > 0) {
      int returnOf(int index) => InsightRules.monthlyInvestmentReturn(
        valueAtStart: values[valueMonths[index - 1]] ?? 0,
        valueAtEnd: values[valueMonths[index]] ?? 0,
        month: recent[index],
      );
      add(
        InsightRules.investmentReturnChange(
          month: valueMonths[2],
          previousMonth: valueMonths[1],
          currentReturn: returnOf(2),
          previousReturn: returnOf(1),
          currency: currency,
        ),
      );
    }

    insights.addAll(
      InsightRules.recurringExpenses(
        recent,
        await _ingestion.merchantNames(),
      ).take(3),
    );

    const order = {
      InsightTone.warning: 0,
      InsightTone.positive: 1,
      InsightTone.neutral: 2,
    };
    final indexed = insights.indexed.toList()
      ..sort((a, b) {
        final byTone = order[a.$2.tone]!.compareTo(order[b.$2.tone]!);
        return byTone != 0 ? byTone : a.$1.compareTo(b.$1);
      });
    return [for (final (_, insight) in indexed) insight];
  }

  Future<FinancialAggregate> _quarter(String quarter, String currency) async =>
      FinancialAggregate.combine(
        await _aggregates.months(Period.monthsOfQuarter(quarter), currency),
        granularity: AggregateGranularity.month,
        period: quarter,
        currency: currency,
      );
}
