import '../../../core/money.dart';
import '../../ingestion/domain/categories.dart';
import 'analytics_filter.dart';
import 'analytics_models.dart';
import 'analytics_periods.dart';

/// The aggregation rules of the spending analytics, as pure functions of
/// the counted contributions:
///
/// * Only expenses and refunds contribute; a refund offsets spending in
///   its category.
/// * A contribution belongs to exactly one scope, tagged or untagged, and
///   the two are never added up unless the scope is "all".
/// * A contribution with several tags shows up under each of its tags and
///   still counts once in every total that is not about one tag.
/// * Spending without a category is the "Unclassified" category.
/// * Amounts of different currencies never meet: every query is about one.
class SpendingAnalytics {
  SpendingAnalytics(this.contributions, {required DateTime today})
    : today = DateRange.dayOf(today);

  final List<SpendingContribution> contributions;
  final DateTime today;

  static String currencyOf(AnalyticsFilter filter) =>
      filter.currencyCode ?? Money.defaultCurrency;

  /// The days [filter] covers today.
  DateRange rangeOf(AnalyticsFilter filter) {
    DateTime? earliest;
    if (filter.dateRangeType == DateRangeType.allTime) {
      final currency = currencyOf(filter);
      for (final contribution in contributions) {
        if (contribution.currency == currency &&
            (earliest == null || contribution.day.isBefore(earliest))) {
          earliest = contribution.day;
        }
      }
    }
    return filter.resolveRange(today, earliest: earliest);
  }

  static bool _inScope(SpendingContribution contribution, AnalyticsFilter f) {
    if (f.tagIds.isNotEmpty) return contribution.tagIds.any(f.tagIds.contains);
    return switch (f.transactionScope) {
      TransactionScope.untaggedOnly => !contribution.isTagged,
      TransactionScope.taggedOnly => contribution.isTagged,
      TransactionScope.all => true,
    };
  }

  /// The contributions of [range] that pass [filter], each cut down to the
  /// categories the filter asks for.
  List<ContributionSlice> select(AnalyticsFilter filter, DateRange range) {
    final currency = currencyOf(filter);
    final slices = <ContributionSlice>[];
    for (final contribution in contributions) {
      if (contribution.currency != currency ||
          !range.contains(contribution.day) ||
          !_inScope(contribution, filter)) {
        continue;
      }
      if (filter.accountIds.isNotEmpty &&
          !filter.accountIds.contains(contribution.accountId) &&
          !filter.accountIds.contains(contribution.creditCardId)) {
        continue;
      }
      final all = contribution.parts;
      final parts = filter.categoryIds.isEmpty
          ? all
          : {
              for (final part in all.entries)
                if (filter.categoryIds.contains(part.key)) part.key: part.value,
            };
      if (parts.isNotEmpty) slices.add(ContributionSlice(contribution, parts));
    }
    return slices;
  }

  static int _net(Iterable<ContributionSlice> slices) =>
      slices.fold(0, (sum, slice) => sum + slice.amount);

  static int _count(Iterable<ContributionSlice> slices) =>
      slices.where((slice) => !slice.isRefund).length;

  static List<ContributionSlice> _newestFirst(List<ContributionSlice> slices) =>
      [...slices]..sort((a, b) {
        final byTime = b.contribution.occurredAt.compareTo(
          a.contribution.occurredAt,
        );
        return byTime != 0
            ? byTime
            : a.contribution.id.compareTo(b.contribution.id);
      });

  /// Amount and number of expenses per category, largest first.
  static List<CategoryBreakdown> breakdownOf(
    Iterable<ContributionSlice> slices,
  ) {
    final amounts = <String, int>{};
    final counts = <String, int>{};
    for (final slice in slices) {
      for (final part in slice.parts.entries) {
        amounts[part.key] =
            (amounts[part.key] ?? 0) +
            (slice.isRefund ? -part.value : part.value);
        if (!slice.isRefund) counts[part.key] = (counts[part.key] ?? 0) + 1;
      }
    }
    final spent = amounts.values
        .where((amount) => amount > 0)
        .fold(0, (sum, amount) => sum + amount);
    return [
      for (final entry in amounts.entries)
        if (entry.value != 0)
          CategoryBreakdown(
            categoryId: entry.key,
            categoryName: Categories.label(entry.key),
            amount: entry.value,
            percentage: entry.value > 0 ? entry.value / spent * 100 : 0,
            transactionCount: counts[entry.key] ?? 0,
          ),
    ]..sort((a, b) {
      final byAmount = b.amount.compareTo(a.amount);
      return byAmount != 0
          ? byAmount
          : a.categoryName.compareTo(b.categoryName);
    });
  }

  /// Net spending and number of expenses per interval of [range].
  static List<TrendDataPoint> trendOf(
    Iterable<ContributionSlice> slices,
    DateRange range,
    AggregationInterval interval,
  ) {
    final buckets = AnalyticsPeriods.buckets(range, interval);
    final amounts = List.filled(buckets.length, 0);
    final counts = List.filled(buckets.length, 0);
    for (final slice in slices) {
      final index = _bucketOf(buckets, slice.contribution.day);
      if (index < 0) continue;
      amounts[index] += slice.amount;
      if (!slice.isRefund) counts[index]++;
    }
    return [
      for (final (index, bucket) in buckets.indexed)
        TrendDataPoint(
          periodStart: bucket.start,
          periodEnd: bucket.end,
          amount: amounts[index],
          transactionCount: counts[index],
        ),
    ];
  }

  static int _bucketOf(List<DateRange> buckets, DateTime day) {
    var low = 0;
    var high = buckets.length - 1;
    while (low <= high) {
      final middle = (low + high) ~/ 2;
      final bucket = buckets[middle];
      if (day.isBefore(bucket.start)) {
        high = middle - 1;
      } else if (day.isAfter(bucket.end)) {
        low = middle + 1;
      } else {
        return middle;
      }
    }
    return -1;
  }

  /// The figures of [slices], which were selected from [range]. With
  /// [comparedWith] the summary also says what the same filter spent then.
  SpendingSummary _summary(
    AnalyticsFilter filter,
    DateRange range,
    List<ContributionSlice> slices, {
    DateRange? comparedWith,
  }) {
    var expense = 0;
    var refund = 0;
    for (final slice in slices) {
      if (slice.isRefund) {
        refund += slice.magnitude;
      } else {
        expense += slice.magnitude;
      }
    }
    final months = AnalyticsPeriods.monthsIn(range);
    final net = expense - refund;
    final top = breakdownOf(slices).firstOrNull;
    return SpendingSummary(
      totalExpense: expense,
      totalRefund: refund,
      transactionCount: _count(slices),
      monthlyAverage: months <= 1 ? net : (net / months).round(),
      highestSpendingCategory: top != null && top.amount > 0 ? top : null,
      comparedWith: comparedWith,
      previousPeriodExpense: comparedWith == null
          ? null
          : _net(select(filter, comparedWith)),
    );
  }

  /// The period a summary is compared with: the one the filter names, or
  /// the period right before the range when it names none.
  static DateRange _summaryComparison(
    AnalyticsFilter filter,
    DateRange range,
  ) =>
      AnalyticsPeriods.comparisonRange(range, filter.comparisonPeriod) ??
      AnalyticsPeriods.previousEquivalent(range);

  List<CategoryBreakdown> categoryBreakdown(AnalyticsFilter filter) =>
      breakdownOf(select(filter, rangeOf(filter)));

  /// Spending per interval, with the comparison period of the filter
  /// alongside when it names one.
  SpendingTimeline timeline(AnalyticsFilter filter) {
    final range = rangeOf(filter);
    final interval = AnalyticsPeriods.effectiveInterval(
      range,
      filter.aggregationInterval,
    );
    final points = trendOf(select(filter, range), range, interval);
    final compared = AnalyticsPeriods.comparisonRange(
      range,
      filter.comparisonPeriod,
    );
    return SpendingTimeline(
      range: range,
      interval: interval,
      points: points,
      comparisonRange: compared,
      comparisonPoints: compared == null
          ? const []
          : trendOf(
              select(filter, compared),
              compared,
              interval,
            ).take(points.length).toList(),
    );
  }

  /// Net spending per merchant, largest first. The names are filled in by
  /// the caller, who knows the merchants.
  List<MerchantTotal> topMerchants(AnalyticsFilter filter, {int limit = 5}) {
    final totals = <String, int>{};
    for (final slice in select(filter, rangeOf(filter))) {
      final merchant = slice.contribution.merchantId;
      if (merchant == null) continue;
      totals[merchant] = (totals[merchant] ?? 0) + slice.amount;
    }
    final ranked = totals.entries.where((entry) => entry.value > 0).toList()
      ..sort((a, b) {
        final byAmount = b.value.compareTo(a.value);
        return byAmount != 0 ? byAmount : a.key.compareTo(b.key);
      });
    return [
      for (final entry in ranked.take(limit))
        MerchantTotal(
          merchantId: entry.key,
          name: entry.key,
          amount: entry.value,
        ),
    ];
  }

  OverviewAnalytics overview(AnalyticsFilter filter) {
    final range = rangeOf(filter);
    final slices = select(filter, range);
    return OverviewAnalytics(
      range: range,
      summary: _summary(
        filter,
        range,
        slices,
        comparedWith: _summaryComparison(filter, range),
      ),
      categoryBreakdown: breakdownOf(slices),
      topMerchants: topMerchants(filter),
    );
  }

  /// What [period], such as one interval of a chart, is made of.
  PeriodInspection inspect(AnalyticsFilter filter, DateRange period) {
    final slices = select(filter, period);
    return PeriodInspection(
      period: period,
      netExpense: _net(slices),
      transactionCount: _count(slices),
      categoryBreakdown: breakdownOf(slices),
      contributions: _newestFirst(slices),
    );
  }

  PeriodComparison _compare(
    AnalyticsFilter filter,
    PeriodComparisonKind kind,
    DateRange current,
    DateRange previous,
  ) => PeriodComparison(
    kind: kind,
    current: current,
    previous: previous,
    currentAmount: _net(select(filter, current)),
    previousAmount: _net(select(filter, previous)),
  );

  /// One category within the scope, tags, accounts and range of [filter].
  CategoryAnalytics category(AnalyticsFilter filter, String categoryId) {
    final scoped = filter.copyWith(categoryIds: {categoryId});
    final range = rangeOf(scoped);
    final slices = select(scoped, range);
    final series = timeline(scoped);
    final month = DateRange(DateTime.utc(today.year, today.month), today);
    final year = DateRange(DateTime.utc(today.year), today);
    final months = AnalyticsPeriods.monthsIn(range);
    return CategoryAnalytics(
      categoryId: categoryId,
      categoryName: Categories.label(categoryId),
      summary: _summary(
        scoped,
        range,
        slices,
        comparedWith: _summaryComparison(scoped, range),
      ),
      timeline: series,
      periodComparisons: [
        _compare(
          scoped,
          PeriodComparisonKind.month,
          month,
          AnalyticsPeriods.previousEquivalent(month),
        ),
        _compare(
          scoped,
          PeriodComparisonKind.year,
          year,
          AnalyticsPeriods.samePeriodLastYear(year),
        ),
        _compare(
          scoped,
          PeriodComparisonKind.selected,
          range,
          AnalyticsPeriods.previousEquivalent(range),
        ),
      ],
      transactionsPerMonth: _count(slices) / (months < 1 ? 1 : months),
      trendPerInterval: slopeOf([
        for (final point in series.points) point.amount,
      ]),
      contributions: _newestFirst(slices),
    );
  }

  /// Slope of the least-squares line through [values] at 0, 1, 2, ...;
  /// null with fewer than three values.
  static int? slopeOf(List<int> values) {
    final n = values.length;
    if (n < 3) return null;
    var sumX = 0.0;
    var sumY = 0.0;
    var sumXY = 0.0;
    var sumXX = 0.0;
    for (final (x, y) in values.indexed) {
      sumX += x;
      sumY += y;
      sumXY += x * y;
      sumXX += x * x;
    }
    return ((n * sumXY - sumX * sumY) / (n * sumXX - sumX * sumX)).round();
  }

  /// [categoryIds] over the same intervals, at most
  /// [CategoryComparison.maxCategories] of them.
  CategoryComparison compareCategories(
    AnalyticsFilter filter,
    List<String> categoryIds,
  ) {
    final range = rangeOf(filter);
    final interval = AnalyticsPeriods.effectiveInterval(
      range,
      filter.aggregationInterval,
    );
    return CategoryComparison(
      range: range,
      interval: interval,
      periods: AnalyticsPeriods.buckets(range, interval),
      series: [
        for (final id in categoryIds.take(CategoryComparison.maxCategories))
          () {
            final slices = select(filter.copyWith(categoryIds: {id}), range);
            return CategorySeries(
              categoryId: id,
              categoryName: Categories.label(id),
              amount: _net(slices),
              transactionCount: _count(slices),
              points: trendOf(slices, range, interval),
            );
          }(),
      ],
    );
  }

  /// Every tag that was ever used, with its figures inside the range of
  /// [filter]. The scope and the tags of the filter do not apply: this is
  /// about tagged spending by definition. The other limits do.
  List<TagSummary> tagSummaries(AnalyticsFilter filter) {
    final tagged = filter.copyWith(
      transactionScope: TransactionScope.taggedOnly,
      tagIds: const {},
    );
    final range = rangeOf(tagged);
    final lifetime = <String, List<ContributionSlice>>{};
    final names = <String, (DateTime, String)>{};
    for (final slice in select(tagged, DateRange.always)) {
      final contribution = slice.contribution;
      for (final name in contribution.tags) {
        final id = SpendingContribution.tagIdOf(name);
        lifetime.putIfAbsent(id, () => []).add(slice);
        // The latest spelling is the name of the tag.
        final known = names[id];
        if (known == null || !contribution.occurredAt.isBefore(known.$1)) {
          names[id] = (contribution.occurredAt, name);
        }
      }
    }
    return [
      for (final entry in lifetime.entries)
        () {
          final inRange = [
            for (final slice in entry.value)
              if (range.contains(slice.contribution.day)) slice,
          ];
          final days = [for (final slice in inRange) slice.contribution.day]
            ..sort();
          final top = breakdownOf(inRange).firstOrNull;
          return TagSummary(
            tagId: entry.key,
            tagName: names[entry.key]!.$2,
            totalExpense: _net(inRange),
            transactionCount: _count(inRange),
            lifetimeExpense: _net(entry.value),
            startDate: days.firstOrNull,
            endDate: days.lastOrNull,
            lastActivity: entry.value
                .map((slice) => slice.contribution.day)
                .reduce((a, b) => a.isAfter(b) ? a : b),
            topCategory: top != null && top.amount > 0 ? top : null,
          );
        }(),
    ];
  }

  /// One tag by itself, inside the range, accounts and categories of
  /// [filter] and whatever its scope is.
  TagAnalytics tag(AnalyticsFilter filter, String tagId) {
    final scoped = filter.copyWith(tagIds: {tagId});
    final range = rangeOf(scoped);
    final slices = _newestFirst(select(scoped, range));
    var expense = 0;
    var refund = 0;
    String? name;
    for (final slice in slices) {
      if (slice.isRefund) {
        refund += slice.magnitude;
      } else {
        expense += slice.magnitude;
      }
      name ??= slice.contribution.tags
          .where((tag) => SpendingContribution.tagIdOf(tag) == tagId)
          .firstOrNull;
    }
    final days = [for (final slice in slices) slice.contribution.day]..sort();
    // The timeline runs from the first to the last day with the tag, so a
    // two-week trip is not drawn as one bar in a six-month range.
    final active = days.isEmpty ? range : DateRange(days.first, days.last);
    final interval = AnalyticsPeriods.effectiveInterval(
      active,
      scoped.aggregationInterval,
    );
    final points = trendOf(slices, active, interval);
    var running = 0;
    var runningCount = 0;
    return TagAnalytics(
      tagId: tagId,
      tagName: name ?? tagId,
      totalExpense: expense - refund,
      totalRefund: refund,
      transactionCount: _count(slices),
      categoryBreakdown: breakdownOf(slices),
      spendingTimeline: SpendingTimeline(
        range: active,
        interval: interval,
        points: points,
      ),
      cumulativeTimeline: [
        for (final point in points)
          TrendDataPoint(
            periodStart: point.periodStart,
            periodEnd: point.periodEnd,
            amount: running += point.amount,
            transactionCount: runningCount += point.transactionCount,
          ),
      ],
      contributions: slices,
      startDate: days.firstOrNull,
      endDate: days.lastOrNull,
    );
  }
}
