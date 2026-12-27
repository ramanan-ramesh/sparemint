import 'dart:async';

import '../../../shared/widgets/store_cubit.dart';
import '../../ingestion/domain/categories.dart';
import '../domain/analytics_filter.dart';
import '../domain/analytics_models.dart';
import '../domain/insight_rules.dart';
import '../domain/insight_view.dart';

/// Everything Insights shows for the current [view]. All figures were
/// calculated by the services; widgets only draw them.
class InsightsData {
  const InsightsData({
    required this.view,
    required this.filter,
    required this.range,
    required this.allTime,
    required this.currencies,
    required this.hasSpending,
    required this.instruments,
    required this.merchantNames,
    required this.overview,
    required this.overviewTimeline,
    required this.overviewComposition,
    required this.categories,
    required this.categoryComparison,
    required this.tags,
    required this.tagSort,
    required this.insights,
    required this.savedViews,
    this.inspection,
    this.categoryDetail,
    this.tagDetail,
    this.tagComposition = const [],
    this.activeViewId,
  });

  final InsightsView view;

  /// The filter of [view] with its currency settled.
  final AnalyticsFilter filter;

  /// The days the filter covers today.
  final DateRange range;

  /// From the first day with spending until today.
  final DateRange allTime;
  final List<String> currencies;

  /// Whether anything was ever counted, in any scope or period.
  final bool hasSpending;

  /// Labels of the bank accounts and credit cards, by id.
  final Map<String, String> instruments;
  final Map<String, String> merchantNames;

  final OverviewAnalytics overview;
  final SpendingTimeline overviewTimeline;

  /// The category breakdown as the composition chart shows it.
  final List<CategoryBreakdown> overviewComposition;

  /// The interval of the trend that is being looked into.
  final PeriodInspection? inspection;

  /// Every category that can be chosen, the ones with spending first.
  final List<CategoryBreakdown> categories;
  final CategoryAnalytics? categoryDetail;
  final CategoryComparison categoryComparison;

  final List<TagSummary> tags;
  final TagSort tagSort;
  final TagAnalytics? tagDetail;
  final List<CategoryBreakdown> tagComposition;

  final List<Insight> insights;
  final List<SavedInsightView> savedViews;

  /// The saved view that was opened last, which "Update" writes back to.
  final String? activeViewId;

  String get currency => filter.currencyCode!;

  SavedInsightView? get activeView =>
      savedViews.where((saved) => saved.id == activeViewId).firstOrNull;

  InsightsData _withView(InsightsView view) => InsightsData(
    view: view,
    filter: filter,
    range: range,
    allTime: allTime,
    currencies: currencies,
    hasSpending: hasSpending,
    instruments: instruments,
    merchantNames: merchantNames,
    overview: overview,
    overviewTimeline: overviewTimeline,
    overviewComposition: overviewComposition,
    categories: categories,
    categoryComparison: categoryComparison,
    tags: tags,
    tagSort: tagSort,
    insights: insights,
    savedViews: savedViews,
    inspection: inspection,
    categoryDetail: categoryDetail,
    tagDetail: tagDetail,
    tagComposition: tagComposition,
    activeViewId: activeViewId,
  );
}

/// State of the Insights destination: the section, the shared filters, what
/// is selected, how each chart is set up and the saved views. Every change
/// reloads the figures; changes that arrive while a reload runs lead to a
/// single further reload.
class InsightsCubit extends StoreCubit<InsightsData> {
  InsightsCubit(super.services);

  /// How many of the largest categories are compared until the user picks.
  static const int defaultCompared = 3;

  InsightsView _view = const InsightsView();
  DateRange? _inspected;
  TagSort _tagSort = TagSort.expenditure;
  String? _activeViewId;

  InsightsView get view => _view;

  void _show(InsightsView view) {
    _view = view;
    unawaited(refresh());
  }

  /// Switches between Overview, Categories and Tags. The figures of every
  /// section are already there, so the switch shows at once; the reload
  /// that follows is answered from what the services remember.
  void selectSection(InsightsSection section) {
    _view = _view.copyWith(section: section);
    final data = state.data;
    if (data != null) {
      emit(LoadState(data: data._withView(_view), error: state.error));
    }
    unawaited(refresh());
  }

  void setFilter(AnalyticsFilter filter) {
    if (filter == _view.filter) return;
    _inspected = null;
    _show(_view.copyWith(filter: filter));
  }

  /// Back to the last six months of untagged spending.
  void resetFilters() => setFilter(const AnalyticsFilter());

  /// Opens the detail of a category in Categories; null closes it.
  void selectCategory(String? categoryId) => _show(
    _view.copyWith(
      section: categoryId == null ? null : InsightsSection.categories,
      selectedCategoryId: categoryId,
    ),
  );

  void setComparedCategories(List<String> categoryIds) => _show(
    _view.copyWith(
      comparedCategoryIds: categoryIds
          .take(CategoryComparison.maxCategories)
          .toList(),
    ),
  );

  /// Opens the detail of a tag in Tags; null goes back to the list. The
  /// tag becomes the context of that detail only: the scope of the other
  /// sections stays as it is.
  void selectTag(String? tagId) => _show(
    _view.copyWith(
      section: tagId == null ? null : InsightsSection.tags,
      selectedTagId: tagId,
    ),
  );

  void configureChart(InsightChart chart, ChartConfiguration configuration) =>
      _show(
        _view.copyWith(
          charts: {
            for (final entry in _view.charts.entries)
              if (entry.key != chart) entry.key: entry.value,
            if (configuration != chart.defaults) chart: configuration,
          },
        ),
      );

  /// Looks into one interval of the overview trend; null closes it.
  void inspectPeriod(DateRange? period) {
    if (period == _inspected) return;
    _inspected = period;
    unawaited(refresh());
  }

  void setTagSort(TagSort sort) {
    if (sort == _tagSort) return;
    _tagSort = sort;
    unawaited(refresh());
  }

  /// Restores the section, filters, selection and charts of [saved].
  void applySavedView(SavedInsightView saved) {
    _activeViewId = saved.id;
    _inspected = null;
    _show(saved.view);
  }

  /// Saves what is shown now under [name].
  Future<void> saveView(String name) async {
    final saved = await services.savedViews.save(name, _view);
    _activeViewId = saved.id;
    await refresh();
  }

  /// Renames the saved view [id], or with [replace] makes it what is shown
  /// now.
  Future<void> updateSavedView(
    String id, {
    String? name,
    bool replace = false,
  }) async {
    await services.savedViews.update(
      id,
      name: name,
      view: replace ? _view : null,
    );
    if (replace) _activeViewId = id;
    await refresh();
  }

  Future<void> deleteSavedView(String id) async {
    await services.savedViews.delete(id);
    if (_activeViewId == id) _activeViewId = null;
    await refresh();
  }

  /// The shared filter with the interval and comparison of [chart], where
  /// the chart has its own.
  static AnalyticsFilter _chartFilter(
    AnalyticsFilter filter,
    ChartConfiguration chart,
  ) => filter.copyWith(
    aggregationInterval: chart.interval ?? filter.aggregationInterval,
    comparisonPeriod: chart.comparison ?? filter.comparisonPeriod,
  );

  static List<CategoryBreakdown> _composition(
    List<CategoryBreakdown> breakdown,
    ChartSorting sorting,
  ) {
    final entries = CategoryBreakdown.condensed(breakdown);
    if (sorting == ChartSorting.amount) return entries;
    return entries..sort((a, b) {
      if (a.isRemainder != b.isRemainder) return a.isRemainder ? 1 : -1;
      return a.categoryName.toLowerCase().compareTo(
        b.categoryName.toLowerCase(),
      );
    });
  }

  @override
  Future<InsightsData> load() async {
    final analytics = services.analytics;
    final view = _view;
    final filter = view.filter.copyWith(
      currencyCode: await analytics.resolveCurrency(view.filter.currencyCode),
    );
    final overview = await analytics.overview(filter);
    final inspected = _inspected;

    final spent = {
      for (final entry in overview.categoryBreakdown) entry.categoryId,
    };
    final compared = view.comparedCategoryIds.isNotEmpty
        ? view.comparedCategoryIds
        : [
            for (final entry in overview.categoryBreakdown.take(
              defaultCompared,
            ))
              if (entry.amount > 0) entry.categoryId,
          ];

    final tags = await analytics.tagSummaries(filter, sort: _tagSort);
    final tagId = tags.any((tag) => tag.tagId == view.selectedTagId)
        ? view.selectedTagId
        : null;
    final categoryId = view.selectedCategoryId;
    final tagDetail = tagId == null
        ? null
        : await analytics.tagAnalytics(
            _chartFilter(filter, view.chart(InsightChart.tagTimeline)),
            tagId,
          );

    return InsightsData(
      view: view,
      filter: filter,
      range: overview.range,
      allTime: await analytics.rangeOf(filter.withRange(DateRangeType.allTime)),
      currencies: await analytics.currencies(),
      hasSpending: await analytics.hasSpending(),
      instruments: {
        for (final account in await services.accounts.accounts())
          account.id: account.label,
        for (final card in await services.accounts.cards()) card.id: card.label,
      },
      merchantNames: await services.ingestion.merchantNames(),
      overview: overview,
      overviewTimeline: await analytics.spendingTimeline(
        _chartFilter(filter, view.chart(InsightChart.overviewTrend)),
      ),
      overviewComposition: _composition(
        overview.categoryBreakdown,
        view.chart(InsightChart.overviewComposition).sorting,
      ),
      inspection: inspected == null
          ? null
          : await analytics.inspectPeriod(filter, inspected),
      categories: [
        ...overview.categoryBreakdown,
        for (final category in Categories.all)
          if (!spent.contains(category.id) &&
              (filter.categoryIds.isEmpty ||
                  filter.categoryIds.contains(category.id)))
            CategoryBreakdown(
              categoryId: category.id,
              categoryName: category.label,
              amount: 0,
              percentage: 0,
              transactionCount: 0,
            ),
      ],
      categoryDetail: categoryId == null
          ? null
          : await analytics.categoryAnalytics(
              _chartFilter(filter, view.chart(InsightChart.categoryTrend)),
              categoryId,
            ),
      categoryComparison: await analytics.categoryComparison(
        _chartFilter(filter, view.chart(InsightChart.categoryComparison)),
        compared,
      ),
      tags: tags,
      tagSort: _tagSort,
      tagDetail: tagDetail,
      tagComposition: tagDetail == null
          ? const []
          : _composition(
              tagDetail.categoryBreakdown,
              view.chart(InsightChart.tagComposition).sorting,
            ),
      insights: await services.insights.insights(filter.currencyCode!),
      savedViews: await services.savedViews.views(),
      activeViewId: _activeViewId,
    );
  }
}
