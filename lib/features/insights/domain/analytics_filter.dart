import 'package:equatable/equatable.dart';

import '../../../core/json.dart';

/// Which spending a figure is made of, by whether it carries a tag. Tagged
/// spending, such as a trip, is analysed under its tag and stays out of the
/// general figures unless the user asks for it.
enum TransactionScope {
  untaggedOnly('Untagged spending'),
  taggedOnly('Tagged spending'),
  all('All spending');

  const TransactionScope(this.label);

  final String label;
}

enum AggregationInterval {
  daily('Daily'),
  weekly('Weekly'),
  monthly('Monthly'),
  quarterly('Quarterly'),
  yearly('Yearly');

  const AggregationInterval(this.label);

  final String label;
}

/// Every type but [custom] is rolling: it is resolved against today each
/// time it is used, so "Last 12 months" moves on by itself.
enum DateRangeType {
  thisMonth('This month'),
  lastMonth('Last month'),
  last3Months('Last 3 months'),
  last6Months('Last 6 months'),
  last12Months('Last 12 months'),
  thisYear('This year'),
  previousYear('Previous year'),
  allTime('All time'),
  custom('Custom range');

  const DateRangeType(this.label);

  final String label;

  bool get isRolling => this != custom;
}

enum ComparisonPeriod {
  none('No comparison'),
  previousPeriod('Previous period'),
  samePeriodLastYear('Same period last year');

  const ComparisonPeriod(this.label);

  final String label;
}

/// Calendar days from [start] to [end], both included. A day is the UTC
/// midnight that stands for a date of the reporting calendar.
class DateRange extends Equatable {
  DateRange(DateTime start, DateTime end)
    : start = dayOf(start),
      end = dayOf(end).isBefore(dayOf(start)) ? dayOf(start) : dayOf(end);

  /// Every day there can be.
  static final DateRange always = DateRange(
    DateTime.utc(1900),
    DateTime.utc(9999, 12, 31),
  );

  static DateTime dayOf(DateTime date) =>
      DateTime.utc(date.year, date.month, date.day);

  final DateTime start;
  final DateTime end;

  int get days => end.difference(start).inDays + 1;

  bool contains(DateTime day) => !day.isBefore(start) && !day.isAfter(end);

  @override
  List<Object?> get props => [start, end];
}

const Object _keep = Object();

/// What an analysis is made of: the period, how it is cut into intervals,
/// the scope and the categories, tags, accounts and currency it is limited
/// to. Immutable; shared by Overview, Categories and Tags.
class AnalyticsFilter extends Equatable {
  const AnalyticsFilter({
    this.dateRangeType = DateRangeType.last6Months,
    this.startDate,
    this.endDate,
    this.aggregationInterval,
    this.transactionScope = TransactionScope.untaggedOnly,
    this.categoryIds = const {},
    this.tagIds = const {},
    this.accountIds = const {},
    this.currencyCode,
    this.comparisonPeriod = ComparisonPeriod.none,
  });

  factory AnalyticsFilter.fromJson(Json filters, Json dateRange) {
    final type = enumFromJson(
      DateRangeType.values,
      dateRange['type'],
      DateRangeType.last6Months,
    );
    final fixed = type == DateRangeType.custom;
    return AnalyticsFilter(
      dateRangeType: type,
      startDate: fixed ? dateFromJson(dateRange['start']) : null,
      endDate: fixed ? dateFromJson(dateRange['end']) : null,
      aggregationInterval: dateRange['interval'] == null
          ? null
          : enumFromJson(
              AggregationInterval.values,
              dateRange['interval'],
              AggregationInterval.monthly,
            ),
      comparisonPeriod: enumFromJson(
        ComparisonPeriod.values,
        dateRange['comparison'],
        ComparisonPeriod.none,
      ),
      transactionScope: enumFromJson(
        TransactionScope.values,
        filters['scope'],
        TransactionScope.untaggedOnly,
      ),
      categoryIds: stringListFromJson(filters['categories']).toSet(),
      tagIds: stringListFromJson(filters['tags']).toSet(),
      accountIds: stringListFromJson(filters['accounts']).toSet(),
      currencyCode: filters['currency'] as String?,
    );
  }

  final DateRangeType dateRangeType;

  /// First and last day of a [DateRangeType.custom] range, which stays where
  /// it is. Unused by the rolling types.
  final DateTime? startDate;
  final DateTime? endDate;

  /// Null chooses an interval that suits the length of the range.
  final AggregationInterval? aggregationInterval;

  /// Applies only while no tag is selected; see [tagIds].
  final TransactionScope transactionScope;

  /// Empty means every category.
  final Set<String> categoryIds;

  /// Selecting tags limits the analysis to spending that carries one of
  /// them, whatever [transactionScope] says.
  final Set<String> tagIds;

  /// Ids of bank accounts and credit cards. Empty means all of them,
  /// including spending that names none.
  final Set<String> accountIds;

  /// Null chooses the default currency, or the only one in use.
  final String? currencyCode;
  final ComparisonPeriod comparisonPeriod;

  /// The days this filter covers on [today]. [earliest] is the first day
  /// with any spending, where "All time" starts.
  DateRange resolveRange(DateTime today, {DateTime? earliest}) {
    final day = DateRange.dayOf(today);
    DateTime month(int delta) => DateTime.utc(day.year, day.month + delta);
    return switch (dateRangeType) {
      DateRangeType.thisMonth => DateRange(month(0), day),
      DateRangeType.lastMonth => DateRange(
        month(-1),
        month(0).subtract(const Duration(days: 1)),
      ),
      DateRangeType.last3Months => DateRange(month(-2), day),
      DateRangeType.last6Months => DateRange(month(-5), day),
      DateRangeType.last12Months => DateRange(month(-11), day),
      DateRangeType.thisYear => DateRange(DateTime.utc(day.year), day),
      DateRangeType.previousYear => DateRange(
        DateTime.utc(day.year - 1),
        DateTime.utc(day.year - 1, 12, 31),
      ),
      DateRangeType.allTime => DateRange(
        earliest == null || earliest.isAfter(day) ? month(0) : earliest,
        day,
      ),
      DateRangeType.custom => DateRange(startDate ?? day, endDate ?? day),
    };
  }

  AnalyticsFilter copyWith({
    DateRangeType? dateRangeType,
    Object? startDate = _keep,
    Object? endDate = _keep,
    Object? aggregationInterval = _keep,
    TransactionScope? transactionScope,
    Set<String>? categoryIds,
    Set<String>? tagIds,
    Set<String>? accountIds,
    Object? currencyCode = _keep,
    ComparisonPeriod? comparisonPeriod,
  }) {
    T? pick<T>(Object? value, T? current) =>
        identical(value, _keep) ? current : value as T?;
    return AnalyticsFilter(
      dateRangeType: dateRangeType ?? this.dateRangeType,
      startDate: pick(startDate, this.startDate),
      endDate: pick(endDate, this.endDate),
      aggregationInterval: pick(aggregationInterval, this.aggregationInterval),
      transactionScope: transactionScope ?? this.transactionScope,
      categoryIds: categoryIds ?? this.categoryIds,
      tagIds: tagIds ?? this.tagIds,
      accountIds: accountIds ?? this.accountIds,
      currencyCode: pick(currencyCode, this.currencyCode),
      comparisonPeriod: comparisonPeriod ?? this.comparisonPeriod,
    );
  }

  /// A rolling preset, or with [start] and [end] a range that stays fixed.
  AnalyticsFilter withRange(
    DateRangeType type, {
    DateTime? start,
    DateTime? end,
  }) => copyWith(
    dateRangeType: type,
    startDate: type == DateRangeType.custom ? start : null,
    endDate: type == DateRangeType.custom ? end : null,
  );

  /// What limits the spending: scope, categories, tags, accounts, currency.
  Json filtersToJson() => {
    'scope': transactionScope.name,
    'categories': categoryIds.toList()..sort(),
    'tags': tagIds.toList()..sort(),
    'accounts': accountIds.toList()..sort(),
    'currency': currencyCode,
  }..removeWhere((key, value) => value == null);

  /// The period, its intervals and what it is compared with.
  Json dateRangeToJson() => {
    'type': dateRangeType.name,
    'start': dateToJson(startDate),
    'end': dateToJson(endDate),
    'interval': aggregationInterval?.name,
    'comparison': comparisonPeriod.name,
  }..removeWhere((key, value) => value == null);

  @override
  List<Object?> get props => [
    dateRangeType,
    startDate,
    endDate,
    aggregationInterval,
    transactionScope,
    categoryIds,
    tagIds,
    accountIds,
    currencyCode,
    comparisonPeriod,
  ];
}
