import '../../../core/clock.dart';
import '../../../core/money.dart';
import '../../ingestion/data/ingestion_repository.dart';
import '../data/analytics_repository.dart';
import '../domain/analytics_filter.dart';
import '../domain/analytics_models.dart';
import '../domain/spending_analytics.dart';

/// The analytics use cases of Insights. Each takes explicit filters and
/// returns domain results; the rules live in [SpendingAnalytics].
///
/// Results are remembered per question until the contributions change, so
/// switching between sections or back to an earlier filter costs nothing.
class AnalyticsService {
  AnalyticsService({
    required this._repository,
    required this._ingestion,
    required this._clock,
    this.reportingOffset = Duration.zero,
  });

  static const int _cacheSize = 48;

  final AnalyticsRepository _repository;
  final IngestionRepository _ingestion;
  final Clock _clock;

  /// Offset from UTC of the calendar used for "today" and "this month".
  final Duration reportingOffset;

  final Map<Object, Object> _cache = {};
  int? _cachedRevision;

  /// Today in the reporting calendar.
  DateTime get today => DateRange.dayOf(_clock.nowUtc().add(reportingOffset));

  /// Answers [question] from the cache, or computes and remembers it. The
  /// key holds today's date, so rolling ranges move on at midnight.
  Future<T> _answer<T extends Object>(
    Object question,
    T Function(SpendingAnalytics analytics, AnalyticsSnapshot snapshot) compute,
  ) async {
    final snapshot = await _repository.snapshot();
    if (_cachedRevision != snapshot.revision) {
      _cache.clear();
      _cachedRevision = snapshot.revision;
    }
    final key = (question, today);
    final known = _cache.remove(key);
    final answer = known is T
        ? known
        : compute(SpendingAnalytics(snapshot.spending, today: today), snapshot);
    // Re-inserting keeps the most recently used answers at the end.
    _cache[key] = answer;
    if (_cache.length > _cacheSize) _cache.remove(_cache.keys.first);
    return answer;
  }

  /// Currencies with counted spending; the default currency when there is
  /// none yet.
  Future<List<String>> currencies() async {
    final snapshot = await _repository.snapshot();
    final found = {
      for (final contribution in snapshot.spending) contribution.currency,
    }.toList()..sort();
    return found.isEmpty ? const [Money.defaultCurrency] : found;
  }

  /// [requested] when it is in use, otherwise the default currency or,
  /// failing that, the first one in use. Amounts of different currencies
  /// are never combined, so every analysis is about exactly one.
  Future<String> resolveCurrency(String? requested) async {
    final available = await currencies();
    if (available.contains(requested)) return requested!;
    return available.contains(Money.defaultCurrency)
        ? Money.defaultCurrency
        : available.first;
  }

  /// Whether anything was counted at all.
  Future<bool> hasSpending() async =>
      (await _repository.snapshot()).spending.isNotEmpty;

  /// The days [filter] covers today.
  Future<DateRange> rangeOf(AnalyticsFilter filter) =>
      _answer(('range', filter), (analytics, _) => analytics.rangeOf(filter));

  /// Summary, category breakdown, top merchants and investing of the range.
  Future<OverviewAnalytics> overview(AnalyticsFilter filter) async {
    final overview = await _answer(('overview', filter), (analytics, snapshot) {
      final overview = analytics.overview(filter);
      var invested = 0;
      var returns = 0;
      for (final movement in snapshot.investing) {
        if (movement.currency == SpendingAnalytics.currencyOf(filter) &&
            overview.range.contains(movement.day)) {
          invested += movement.invested;
          returns += movement.realisedReturns;
        }
      }
      return OverviewAnalytics(
        range: overview.range,
        summary: overview.summary,
        categoryBreakdown: overview.categoryBreakdown,
        topMerchants: overview.topMerchants,
        investing: InvestingSummary(
          invested: invested,
          realisedReturns: returns,
        ),
      );
    });
    // Merchants can be renamed without any contribution changing.
    final names = await _ingestion.merchantNames();
    return OverviewAnalytics(
      range: overview.range,
      summary: overview.summary,
      categoryBreakdown: overview.categoryBreakdown,
      topMerchants: [
        for (final merchant in overview.topMerchants)
          MerchantTotal(
            merchantId: merchant.merchantId,
            name: names[merchant.merchantId] ?? merchant.merchantId,
            amount: merchant.amount,
          ),
      ],
      investing: overview.investing,
    );
  }

  /// Spending per interval, with the comparison period when one is named.
  Future<SpendingTimeline> spendingTimeline(AnalyticsFilter filter) => _answer((
    'timeline',
    filter,
  ), (analytics, _) => analytics.timeline(filter));

  Future<List<CategoryBreakdown>> categoryBreakdown(AnalyticsFilter filter) =>
      _answer((
        'breakdown',
        filter,
      ), (analytics, _) => analytics.categoryBreakdown(filter));

  /// Summary, trend, period comparisons, frequency and contributions of
  /// one category.
  Future<CategoryAnalytics> categoryAnalytics(
    AnalyticsFilter filter,
    String categoryId,
  ) => _answer((
    'category',
    filter,
    categoryId,
  ), (analytics, _) => analytics.category(filter, categoryId));

  Future<CategoryComparison> categoryComparison(
    AnalyticsFilter filter,
    List<String> categoryIds,
  ) => _answer((
    'comparison',
    filter,
    categoryIds.join('\u001f'),
  ), (analytics, _) => analytics.compareCategories(filter, categoryIds));

  Future<List<TagSummary>> tagSummaries(
    AnalyticsFilter filter, {
    TagSort sort = TagSort.expenditure,
  }) => _answer((
    'tags',
    filter,
    sort,
  ), (analytics, _) => TagSummary.sorted(analytics.tagSummaries(filter), sort));

  Future<TagAnalytics> tagAnalytics(AnalyticsFilter filter, String tagId) =>
      _answer((
        'tag',
        filter,
        tagId,
      ), (analytics, _) => analytics.tag(filter, tagId));

  /// What one period, such as an interval of a chart, is made of.
  Future<PeriodInspection> inspectPeriod(
    AnalyticsFilter filter,
    DateRange period,
  ) => _answer((
    'inspect',
    filter,
    period,
  ), (analytics, _) => analytics.inspect(filter, period));

  /// Net spending per category in [month] (`yyyy-MM`), without anything
  /// that carries a tag.
  Future<Map<String, int>> untaggedCategoryTotals(
    String month,
    String currency,
  ) async {
    final start = DateTime.utc(
      int.parse(month.substring(0, 4)),
      int.parse(month.substring(5, 7)),
    );
    final breakdown = await categoryBreakdown(
      AnalyticsFilter(
        dateRangeType: DateRangeType.custom,
        startDate: start,
        endDate: DateTime.utc(start.year, start.month + 1, 0),
        currencyCode: currency,
      ),
    );
    return {for (final entry in breakdown) entry.categoryId: entry.amount};
  }
}
