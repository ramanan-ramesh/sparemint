import 'dart:math' as math;

import 'analytics_filter.dart';

/// Calendar arithmetic of the analytics: intervals of a range, the periods
/// a range is compared with and its length in months. Pure functions.
class AnalyticsPeriods {
  const AnalyticsPeriods._();

  /// A chart is not asked to show more points than this.
  static const int maxPoints = 62;

  static const Duration _day = Duration(days: 1);

  static int _daysInMonth(int year, int month) =>
      DateTime.utc(year, month + 1, 0).day;

  /// [range] cut into [interval]s, oldest first. Weeks start on Monday;
  /// the first and last interval are cut off at the ends of the range.
  static List<DateRange> buckets(
    DateRange range,
    AggregationInterval interval,
  ) {
    final buckets = <DateRange>[];
    var cursor = range.start;
    while (!cursor.isAfter(range.end)) {
      final natural = switch (interval) {
        AggregationInterval.daily => cursor,
        AggregationInterval.weekly => cursor.add(
          Duration(days: DateTime.sunday - cursor.weekday),
        ),
        AggregationInterval.monthly => DateTime.utc(
          cursor.year,
          cursor.month + 1,
          0,
        ),
        AggregationInterval.quarterly => DateTime.utc(
          cursor.year,
          (cursor.month - 1) ~/ 3 * 3 + 4,
          0,
        ),
        AggregationInterval.yearly => DateTime.utc(cursor.year, 12, 31),
      };
      final end = natural.isAfter(range.end) ? range.end : natural;
      buckets.add(DateRange(cursor, end));
      cursor = end.add(_day);
    }
    return buckets;
  }

  /// The interval a range is shown in unless the user chooses one.
  static AggregationInterval defaultInterval(DateRange range) {
    final days = range.days;
    if (days <= 31) return AggregationInterval.daily;
    if (days <= 92) return AggregationInterval.weekly;
    if (days <= 1098) return AggregationInterval.monthly;
    if (days <= 3660) return AggregationInterval.quarterly;
    return AggregationInterval.yearly;
  }

  /// The intervals that cut [range] into at least two and at most
  /// [maxPoints] parts, and always the default one.
  static List<AggregationInterval> allowedIntervals(DateRange range) {
    final fallback = defaultInterval(range);
    return [
      for (final interval in AggregationInterval.values)
        if (interval == fallback || _fits(range, interval)) interval,
    ];
  }

  static bool _fits(DateRange range, AggregationInterval interval) {
    final count = buckets(range, interval).length;
    return count >= 2 && count <= maxPoints;
  }

  /// [requested] when [range] permits it, the default interval otherwise.
  static AggregationInterval effectiveInterval(
    DateRange range,
    AggregationInterval? requested,
  ) => requested != null && allowedIntervals(range).contains(requested)
      ? requested
      : defaultInterval(range);

  /// The period of the same length right before [range]. A range that
  /// starts on the first of a month is moved by whole months, so the first
  /// twenty days of December are compared with the first twenty of
  /// November; any other range is moved by its number of days.
  static DateRange previousEquivalent(DateRange range) {
    if (range.start.day != 1) {
      return DateRange(
        range.start.subtract(Duration(days: range.days)),
        range.start.subtract(_day),
      );
    }
    final months =
        (range.end.year - range.start.year) * 12 +
        range.end.month -
        range.start.month +
        1;
    final endMonth = DateTime.utc(range.end.year, range.end.month - months);
    final length = _daysInMonth(endMonth.year, endMonth.month);
    final whole =
        range.end.day == _daysInMonth(range.end.year, range.end.month);
    return DateRange(
      DateTime.utc(range.start.year, range.start.month - months),
      DateTime.utc(
        endMonth.year,
        endMonth.month,
        whole ? length : math.min(range.end.day, length),
      ),
    );
  }

  /// The same dates one year earlier.
  static DateRange samePeriodLastYear(DateRange range) {
    DateTime back(DateTime day) => DateTime.utc(
      day.year - 1,
      day.month,
      math.min(day.day, _daysInMonth(day.year - 1, day.month)),
    );
    return DateRange(back(range.start), back(range.end));
  }

  /// What [range] is compared with, or null for no comparison.
  static DateRange? comparisonRange(DateRange range, ComparisonPeriod period) =>
      switch (period) {
        ComparisonPeriod.none => null,
        ComparisonPeriod.previousPeriod => previousEquivalent(range),
        ComparisonPeriod.samePeriodLastYear => samePeriodLastYear(range),
      };

  /// Length of [range] in calendar months: every month counts by the share
  /// of its days that the range covers.
  static double monthsIn(DateRange range) {
    var months = 0.0;
    var cursor = range.start;
    while (!cursor.isAfter(range.end)) {
      final length = _daysInMonth(cursor.year, cursor.month);
      final last = DateTime.utc(cursor.year, cursor.month, length);
      final end = last.isAfter(range.end) ? range.end : last;
      months += (end.day - cursor.day + 1) / length;
      cursor = end.add(_day);
    }
    return months;
  }
}
