import '../../../core/clock.dart';
import '../../../core/period.dart';
import '../../events/data/aggregate_repository.dart';
import '../../events/domain/financial_aggregate.dart';
import '../../ingestion/data/ingestion_repository.dart';
import '../../investments/application/investment_service.dart';
import '../domain/insight_rules.dart';
import '../domain/salary.dart';
import 'analytics_service.dart';

/// Reads aggregates, salary history and valuations and turns them into
/// insights.
class InsightsService {
  InsightsService({
    required this._aggregates,
    required this._salary,
    required this._investments,
    required this._ingestion,
    required this._clock,
    this._analytics,
    this.reportingOffset = Duration.zero,
  });

  static const int monthlyPoints = 6;

  final AggregateRepository _aggregates;
  final SalaryService _salary;
  final InvestmentService _investments;
  final IngestionRepository _ingestion;
  final Clock _clock;

  /// Tells tagged spending apart, so that a trip does not look like a
  /// category that keeps rising. Without it category trends count
  /// everything.
  final AnalyticsService? _analytics;

  /// Offset from UTC of the calendar used for "today" and "this month".
  final Duration reportingOffset;

  DateTime get _today => _clock.nowUtc().add(reportingOffset);

  String get currentMonth => Period.monthKey(_today);

  /// Currencies with activity; the default currency when there is none.
  Future<List<String>> currencies() async {
    final found = (await _aggregates.currencies()).toList()..sort();
    return found.isEmpty ? const ['INR'] : found;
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

    // Trends are about everyday spending: what carries a tag, such as a
    // trip, is left out of them.
    final everyday = await _untagged(recent);
    add(
      InsightRules.spendingChange(
        everyday[2],
        everyday[1],
        excludesTagged:
            everyday[2].expense != recent[2].expense ||
            everyday[1].expense != recent[1].expense,
      ),
    );

    insights.addAll(InsightRules.categoryTrends(everyday).take(2));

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

  /// [months] with their total and category totals reduced to untagged
  /// spending.
  Future<List<FinancialAggregate>> _untagged(
    List<FinancialAggregate> months,
  ) async {
    final analytics = _analytics;
    if (analytics == null) return months;
    final untagged = <FinancialAggregate>[];
    for (final month in months) {
      final categories = await analytics.untaggedCategoryTotals(
        month.period,
        month.currency,
      );
      untagged.add(
        FinancialAggregate(
          granularity: month.granularity,
          period: month.period,
          currency: month.currency,
          metrics: {
            Metrics.expenseTotal: categories.values.fold(
              0,
              (sum, amount) => sum + amount,
            ),
            for (final entry in categories.entries)
              '${Metrics.expenseCategoryPrefix}${entry.key}': entry.value,
          },
        ),
      );
    }
    return untagged;
  }
}
