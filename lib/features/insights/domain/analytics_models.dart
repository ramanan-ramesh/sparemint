import 'package:equatable/equatable.dart';

import '../../events/domain/financial_event_type.dart';
import '../../ingestion/domain/categories.dart';
import 'analytics_filter.dart';

/// How a counted event enters the spending analytics. Income, transfers
/// between own accounts, card bill payments and investment movements are
/// never spending; they are dropped before anything is recorded and so
/// have no kind here.
enum ContributionKind { expense, refund }

/// What a chart plots for an interval.
enum ChartMetric {
  total('Total spent'),
  average('Average per transaction'),
  count('Transactions');

  const ChartMetric(this.label);

  final String label;
}

/// One counted expense or refund, reduced to what calculations need. It is
/// a view of the compact event index entry and holds no message text.
class SpendingContribution extends Equatable {
  const SpendingContribution({
    required this.id,
    required this.day,
    required this.occurredAt,
    required this.amountMinor,
    required this.currency,
    required this.eventType,
    this.categoryId,
    this.categorySplits = const {},
    this.tags = const [],
    this.accountId,
    this.creditCardId,
    this.merchantId,
  });

  /// Tags are told apart ignoring case and surrounding space.
  static String tagIdOf(String name) => name.trim().toLowerCase();

  /// Fingerprint of the event; the same message never contributes twice.
  final String id;

  /// The day of the reporting calendar the event was counted on.
  final DateTime day;
  final DateTime occurredAt;
  final int amountMinor;
  final String currency;
  final FinancialEventType eventType;

  /// Null for spending that was counted without a category.
  final String? categoryId;
  final Map<String, int> categorySplits;

  /// Tag names as the user wrote them.
  final List<String> tags;
  final String? accountId;
  final String? creditCardId;
  final String? merchantId;

  ContributionKind get kind =>
      eventType.isRefund ? ContributionKind.refund : ContributionKind.expense;

  Set<String> get tagIds => {for (final tag in tags) tagIdOf(tag)};

  bool get isTagged => tags.isNotEmpty;

  /// Amount per category, always positive. One part unless the expense was
  /// split; spending without a category belongs to
  /// [Categories.unclassified].
  Map<String, int> get parts => categorySplits.isEmpty
      ? {categoryId ?? Categories.unclassified: amountMinor}
      : categorySplits;

  @override
  List<Object?> get props => [
    id,
    day,
    occurredAt,
    amountMinor,
    currency,
    eventType,
    categoryId,
    categorySplits,
    tags,
    accountId,
    creditCardId,
    merchantId,
  ];
}

/// The part of a contribution that a query selected: all of it, or only
/// the categories asked for when the expense was split.
class ContributionSlice extends Equatable {
  const ContributionSlice(this.contribution, this.parts);

  final SpendingContribution contribution;

  /// Selected amount per category, always positive.
  final Map<String, int> parts;

  bool get isRefund => contribution.kind == ContributionKind.refund;

  /// The selected amount without a sign.
  int get magnitude => parts.values.fold(0, (sum, value) => sum + value);

  /// What the slice adds to spending: negative for a refund.
  int get amount => isRefund ? -magnitude : magnitude;

  /// Whether the query left out part of a split expense.
  bool get isPartial => magnitude != contribution.amountMinor;

  @override
  List<Object?> get props => [contribution, parts];
}

class CategoryBreakdown extends Equatable {
  const CategoryBreakdown({
    required this.categoryId,
    required this.categoryName,
    required this.amount,
    required this.percentage,
    required this.transactionCount,
  });

  /// Id of the entry that stands for the categories [condensed] folded.
  static const String remainderId = '#other';

  /// The [limit] largest entries, with the rest folded into one "Other
  /// categories" entry so a chart stays readable.
  static List<CategoryBreakdown> condensed(
    List<CategoryBreakdown> breakdown, {
    int limit = 7,
  }) {
    final ranked = breakdown.where((entry) => entry.amount > 0).toList()
      ..sort((a, b) => b.amount.compareTo(a.amount));
    if (ranked.length <= limit) return ranked;
    final rest = ranked.skip(limit - 1);
    return [
      ...ranked.take(limit - 1),
      CategoryBreakdown(
        categoryId: remainderId,
        categoryName: 'Other categories',
        amount: rest.fold(0, (sum, entry) => sum + entry.amount),
        percentage: rest.fold(0, (sum, entry) => sum + entry.percentage),
        transactionCount: rest.fold(
          0,
          (sum, entry) => sum + entry.transactionCount,
        ),
      ),
    ];
  }

  final String categoryId;
  final String categoryName;

  /// Spending less refunds.
  final int amount;

  /// Share of the spending of all categories, 0 to 100.
  final double percentage;

  /// Expenses in the category; refunds are not transactions of their own.
  final int transactionCount;

  bool get isUnclassified => categoryId == Categories.unclassified;

  bool get isRemainder => categoryId == remainderId;

  @override
  List<Object?> get props => [
    categoryId,
    categoryName,
    amount,
    percentage,
    transactionCount,
  ];
}

class TrendDataPoint extends Equatable {
  const TrendDataPoint({
    required this.periodStart,
    required this.periodEnd,
    required this.amount,
    required this.transactionCount,
  });

  final DateTime periodStart;
  final DateTime periodEnd;

  /// Spending less refunds in the period.
  final int amount;
  final int transactionCount;

  DateRange get period => DateRange(periodStart, periodEnd);

  int get averageAmount =>
      transactionCount == 0 ? 0 : (amount / transactionCount).round();

  int valueOf(ChartMetric metric) => switch (metric) {
    ChartMetric.total => amount,
    ChartMetric.average => averageAmount,
    ChartMetric.count => transactionCount,
  };

  @override
  List<Object?> get props => [periodStart, periodEnd, amount, transactionCount];
}

class SpendingSummary extends Equatable {
  const SpendingSummary({
    required this.totalExpense,
    required this.totalRefund,
    required this.transactionCount,
    required this.monthlyAverage,
    this.highestSpendingCategory,
    this.comparedWith,
    this.previousPeriodExpense,
  });

  /// Purchases, fees and interest, before refunds.
  final int totalExpense;
  final int totalRefund;
  final int transactionCount;

  /// [netExpense] per calendar month of the range; the total itself when
  /// the range is shorter than a month.
  final int monthlyAverage;
  final CategoryBreakdown? highestSpendingCategory;

  /// The period [previousPeriodExpense] belongs to.
  final DateRange? comparedWith;

  /// Net spending of the period compared with.
  final int? previousPeriodExpense;

  int get netExpense => totalExpense - totalRefund;

  int get averageTransaction =>
      transactionCount == 0 ? 0 : (totalExpense / transactionCount).round();

  /// Change against the period compared with, in percent; null when there
  /// is nothing to compare with.
  double? get percentageChange {
    final previous = previousPeriodExpense;
    return previous == null || previous <= 0
        ? null
        : (netExpense - previous) / previous * 100;
  }

  @override
  List<Object?> get props => [
    totalExpense,
    totalRefund,
    transactionCount,
    monthlyAverage,
    highestSpendingCategory,
    comparedWith,
    previousPeriodExpense,
  ];
}

/// Spending per interval of a range, next to the same intervals of the
/// period it is compared with.
class SpendingTimeline extends Equatable {
  const SpendingTimeline({
    required this.range,
    required this.interval,
    required this.points,
    this.comparisonRange,
    this.comparisonPoints = const [],
  });

  final DateRange range;
  final AggregationInterval interval;
  final List<TrendDataPoint> points;
  final DateRange? comparisonRange;

  /// The interval at the same position of the comparison period, for each
  /// of [points] that has one.
  final List<TrendDataPoint> comparisonPoints;

  /// The interval with the highest spending, when anything was spent.
  TrendDataPoint? get highest {
    TrendDataPoint? best;
    for (final point in points) {
      if (point.amount > 0 && (best == null || point.amount > best.amount)) {
        best = point;
      }
    }
    return best;
  }

  @override
  List<Object?> get props => [
    range,
    interval,
    points,
    comparisonRange,
    comparisonPoints,
  ];
}

class MerchantTotal extends Equatable {
  const MerchantTotal({
    required this.merchantId,
    required this.name,
    required this.amount,
  });

  final String merchantId;
  final String name;
  final int amount;

  @override
  List<Object?> get props => [merchantId, name, amount];
}

class InvestingSummary extends Equatable {
  const InvestingSummary({this.invested = 0, this.realisedReturns = 0});

  final int invested;

  /// Realised gains plus dividends.
  final int realisedReturns;

  bool get isEmpty => invested == 0 && realisedReturns == 0;

  @override
  List<Object?> get props => [invested, realisedReturns];
}

class OverviewAnalytics extends Equatable {
  const OverviewAnalytics({
    required this.range,
    required this.summary,
    required this.categoryBreakdown,
    this.topMerchants = const [],
    this.investing = const InvestingSummary(),
  });

  final DateRange range;
  final SpendingSummary summary;

  /// Largest first. Spending without a category is the
  /// [Categories.unclassified] entry and is never left out.
  final List<CategoryBreakdown> categoryBreakdown;
  final List<MerchantTotal> topMerchants;
  final InvestingSummary investing;

  CategoryBreakdown? get unclassified =>
      categoryBreakdown.where((entry) => entry.isUnclassified).firstOrNull;

  @override
  List<Object?> get props => [
    range,
    summary,
    categoryBreakdown,
    topMerchants,
    investing,
  ];
}

/// What one interval of a chart is made of.
class PeriodInspection extends Equatable {
  const PeriodInspection({
    required this.period,
    required this.netExpense,
    required this.transactionCount,
    required this.categoryBreakdown,
    required this.contributions,
  });

  final DateRange period;
  final int netExpense;
  final int transactionCount;
  final List<CategoryBreakdown> categoryBreakdown;
  final List<ContributionSlice> contributions;

  @override
  List<Object?> get props => [
    period,
    netExpense,
    transactionCount,
    categoryBreakdown,
    contributions,
  ];
}

enum PeriodComparisonKind {
  month('This month so far', 'Same days last month'),
  year('This year so far', 'Same days last year'),
  selected('Selected range', 'Period before');

  const PeriodComparisonKind(this.currentLabel, this.previousLabel);

  final String currentLabel;
  final String previousLabel;
}

class PeriodComparison extends Equatable {
  const PeriodComparison({
    required this.kind,
    required this.current,
    required this.previous,
    required this.currentAmount,
    required this.previousAmount,
  });

  final PeriodComparisonKind kind;
  final DateRange current;
  final DateRange previous;
  final int currentAmount;
  final int previousAmount;

  double? get percentageChange => previousAmount <= 0
      ? null
      : (currentAmount - previousAmount) / previousAmount * 100;

  @override
  List<Object?> get props => [
    kind,
    current,
    previous,
    currentAmount,
    previousAmount,
  ];
}

/// One category over a range: how much, how often and in which direction.
/// Every figure is arithmetic on the contributions; none is a judgement.
class CategoryAnalytics extends Equatable {
  const CategoryAnalytics({
    required this.categoryId,
    required this.categoryName,
    required this.summary,
    required this.timeline,
    required this.periodComparisons,
    required this.transactionsPerMonth,
    required this.contributions,
    this.trendPerInterval,
  });

  final String categoryId;
  final String categoryName;
  final SpendingSummary summary;
  final SpendingTimeline timeline;
  final List<PeriodComparison> periodComparisons;

  /// Expenses per calendar month of the range.
  final double transactionsPerMonth;

  /// Slope of the least-squares line through the intervals of the
  /// timeline: by how much spending changed from one interval to the next
  /// on average. Null with fewer than three intervals.
  final int? trendPerInterval;

  /// Newest first.
  final List<ContributionSlice> contributions;

  @override
  List<Object?> get props => [
    categoryId,
    categoryName,
    summary,
    timeline,
    periodComparisons,
    transactionsPerMonth,
    trendPerInterval,
    contributions,
  ];
}

class CategorySeries extends Equatable {
  const CategorySeries({
    required this.categoryId,
    required this.categoryName,
    required this.amount,
    required this.transactionCount,
    required this.points,
  });

  final String categoryId;
  final String categoryName;
  final int amount;
  final int transactionCount;
  final List<TrendDataPoint> points;

  @override
  List<Object?> get props => [
    categoryId,
    categoryName,
    amount,
    transactionCount,
    points,
  ];
}

/// Several categories over the same intervals.
class CategoryComparison extends Equatable {
  const CategoryComparison({
    required this.range,
    required this.interval,
    required this.periods,
    required this.series,
  });

  /// More categories than this make a comparison chart unreadable.
  static const int maxCategories = 5;

  final DateRange range;
  final AggregationInterval interval;
  final List<DateRange> periods;

  /// In the order the categories were asked for.
  final List<CategorySeries> series;

  /// Highest amount first.
  List<CategorySeries> get ranked =>
      [...series]..sort((a, b) => b.amount.compareTo(a.amount));

  @override
  List<Object?> get props => [range, interval, periods, series];
}

enum TagSort {
  expenditure('Total spent'),
  recent('Most recent'),
  name('Name');

  const TagSort(this.label);

  final String label;
}

class TagSummary extends Equatable {
  const TagSummary({
    required this.tagId,
    required this.tagName,
    required this.totalExpense,
    required this.transactionCount,
    required this.lifetimeExpense,
    this.startDate,
    this.endDate,
    this.lastActivity,
    this.topCategory,
  });

  static List<TagSummary> sorted(List<TagSummary> tags, TagSort sort) {
    int byName(TagSummary a, TagSummary b) =>
        a.tagName.toLowerCase().compareTo(b.tagName.toLowerCase());
    return [...tags]..sort((a, b) {
      final order = switch (sort) {
        TagSort.expenditure => b.totalExpense.compareTo(a.totalExpense),
        TagSort.recent => (b.lastActivity ?? DateTime.utc(0)).compareTo(
          a.lastActivity ?? DateTime.utc(0),
        ),
        TagSort.name => 0,
      };
      return order != 0 ? order : byName(a, b);
    });
  }

  final String tagId;
  final String tagName;

  /// Spending less refunds within the range.
  final int totalExpense;
  final int transactionCount;

  /// The same over all time. A tag is never summed with other tags: an
  /// expense with two tags belongs to both.
  final int lifetimeExpense;

  /// First and last day with the tag inside the range.
  final DateTime? startDate;
  final DateTime? endDate;

  /// Last day with the tag at any time.
  final DateTime? lastActivity;
  final CategoryBreakdown? topCategory;

  /// Spending under the tag that the range leaves out.
  int get outsideRange => lifetimeExpense - totalExpense;

  @override
  List<Object?> get props => [
    tagId,
    tagName,
    totalExpense,
    transactionCount,
    lifetimeExpense,
    startDate,
    endDate,
    lastActivity,
    topCategory,
  ];
}

/// One tag by itself: its categories and its course over time, whatever
/// the scope of the general figures is.
class TagAnalytics extends Equatable {
  const TagAnalytics({
    required this.tagId,
    required this.tagName,
    required this.totalExpense,
    required this.totalRefund,
    required this.transactionCount,
    required this.categoryBreakdown,
    required this.spendingTimeline,
    required this.cumulativeTimeline,
    required this.contributions,
    this.startDate,
    this.endDate,
  });

  final String tagId;
  final String tagName;

  /// Spending less refunds.
  final int totalExpense;
  final int totalRefund;
  final int transactionCount;
  final List<CategoryBreakdown> categoryBreakdown;

  /// From the first to the last day with the tag.
  final SpendingTimeline spendingTimeline;

  /// Each point holds everything spent up to the end of its interval.
  final List<TrendDataPoint> cumulativeTimeline;

  /// Newest first.
  final List<ContributionSlice> contributions;
  final DateTime? startDate;
  final DateTime? endDate;

  int get averageTransactionAmount => transactionCount == 0
      ? 0
      : ((totalExpense + totalRefund) / transactionCount).round();

  @override
  List<Object?> get props => [
    tagId,
    tagName,
    totalExpense,
    totalRefund,
    transactionCount,
    categoryBreakdown,
    spendingTimeline,
    cumulativeTimeline,
    contributions,
    startDate,
    endDate,
  ];
}
