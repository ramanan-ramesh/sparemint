import 'package:intl/intl.dart';

import '../../../core/money.dart';
import '../domain/analytics_filter.dart';
import '../domain/analytics_models.dart';

/// Wording of periods and changes in Insights.
class InsightFormats {
  const InsightFormats._();

  static String day(DateTime day) => DateFormat.yMMMd().format(day);

  /// An average or a trend in whole units of [currency]: figures that are
  /// estimates are not shown to the paisa.
  static String whole(int minor, String currency, {bool signed = false}) {
    final scale = Money.minorPerMajor(currency);
    return Money.format(
      (minor / scale).round() * scale,
      currency,
      signed: signed,
    );
  }

  /// What one interval is called: `month` for monthly.
  static String unit(AggregationInterval interval) => switch (interval) {
    AggregationInterval.daily => 'day',
    AggregationInterval.weekly => 'week',
    AggregationInterval.monthly => 'month',
    AggregationInterval.quarterly => 'quarter',
    AggregationInterval.yearly => 'year',
  };

  /// `Jul 1 – Dec 20, 2026`, or with both years when they differ.
  static String range(DateRange range) {
    if (range.start == range.end) return day(range.start);
    final start = range.start.year == range.end.year
        ? DateFormat.MMMd().format(range.start)
        : day(range.start);
    return '$start – ${day(range.end)}';
  }

  static bool _isWholeMonth(DateRange period) =>
      period.start.day == 1 &&
      period.end == DateTime.utc(period.start.year, period.start.month + 1, 0);

  /// Short label of one interval under a chart. [spansYears] adds the year
  /// where the month alone would be ambiguous.
  static String intervalLabel(
    DateRange period,
    AggregationInterval interval, {
    bool spansYears = false,
  }) {
    final start = period.start;
    final year = (start.year % 100).toString().padLeft(2, '0');
    return switch (interval) {
      AggregationInterval.daily ||
      AggregationInterval.weekly => DateFormat.MMMd().format(start),
      AggregationInterval.monthly =>
        spansYears
            ? "${DateFormat.MMM().format(start)} '$year"
            : DateFormat.MMM().format(start),
      AggregationInterval.quarterly => "Q${(start.month - 1) ~/ 3 + 1} '$year",
      AggregationInterval.yearly => start.year.toString(),
    };
  }

  /// Full name of one interval, for the readout above a chart.
  static String intervalTitle(DateRange period, AggregationInterval interval) {
    final start = period.start;
    return switch (interval) {
      AggregationInterval.daily => DateFormat.yMMMEd().format(start),
      AggregationInterval.monthly when _isWholeMonth(period) =>
        DateFormat.yMMMM().format(start),
      AggregationInterval.yearly
          when start.month == 1 &&
              start.day == 1 &&
              period.end == DateTime.utc(start.year, 12, 31) =>
        start.year.toString(),
      _ => range(period),
    };
  }

  static bool spansYears(DateRange range) => range.start.year != range.end.year;

  /// `+12%`, `-4.5%`; an em dash when there is nothing to compare with.
  static String change(double? percent) {
    if (percent == null) return '—';
    final digits = percent.abs() < 10 ? 1 : 0;
    final sign = percent > 0 ? '+' : '';
    return '$sign${percent.toStringAsFixed(digits)}%';
  }

  static String share(double percent) =>
      '${percent.toStringAsFixed(percent < 10 && percent > 0 ? 1 : 0)}%';

  static String transactions(int count) =>
      count == 1 ? '1 transaction' : '$count transactions';

  /// What a point of a chart is worth in [metric], in words.
  static String metricValue(
    TrendDataPoint point,
    ChartMetric metric,
    String Function(int minor) money,
  ) => metric == ChartMetric.count
      ? transactions(point.transactionCount)
      : money(point.valueOf(metric));
}
