import 'package:flutter_test/flutter_test.dart';
import 'package:sparemint/app/app_services.dart';
import 'package:sparemint/core/clock.dart';
import 'package:sparemint/features/insights/application/saved_views_service.dart';
import 'package:sparemint/features/insights/domain/analytics_filter.dart';
import 'package:sparemint/features/insights/domain/analytics_models.dart';
import 'package:sparemint/features/insights/domain/insight_view.dart';
import 'package:sparemint/features/insights/presentation/insights_cubit.dart';

import '../support/test_store.dart';

/// Counts reloads and can be made to fail.
class ProbedCubit extends InsightsCubit {
  ProbedCubit(super.services);

  int loads = 0;
  bool failing = false;

  @override
  Future<InsightsData> load() {
    loads++;
    if (failing) throw StateError('No connection');
    return super.load();
  }
}

void main() {
  late AppServices services;
  late ProbedCubit cubit;

  const europe = 'europe 2027';
  const everything = AnalyticsFilter(transactionScope: TransactionScope.all);

  Future<void> spend(
    int rupees,
    DateTime at,
    String category, {
    List<String> tags = const [],
  }) => services.review.recordManual(
    amountMinor: rupees * 100,
    currency: 'INR',
    categoryId: category,
    at: at,
    tags: tags,
  );

  /// Lets the reloads that are under way finish.
  Future<InsightsData> settled() async {
    await pumpEventQueue(times: 40);
    return cubit.state.data!;
  }

  setUp(() async {
    services = AppServices(
      store: await openTestStore(),
      clock: FixedClock(DateTime.utc(2026, 12, 20, 10)),
      localOffset: Duration.zero,
    );
    for (final (month, rent, food) in [
      (9, 20000, 1000),
      (10, 20000, 2000),
      (11, 20000, 3000),
      (12, 20000, 1500),
    ]) {
      await spend(rent, DateTime.utc(2026, month, 1), 'rent');
      await spend(food, DateTime.utc(2026, month, 5), 'food');
    }
    await spend(
      35000,
      DateTime.utc(2026, 10, 10),
      'travel',
      tags: ['Europe 2027'],
    );
    await spend(
      3000,
      DateTime.utc(2026, 10, 12),
      'food',
      tags: ['Europe 2027'],
    );
    cubit = ProbedCubit(services);
    addTearDown(cubit.close);
    await settled();
  });

  test(
    'opens on the overview of untagged spending in the last six months',
    () async {
      final data = await settled();
      expect(data.view, const InsightsView());
      expect(data.view.section, InsightsSection.overview);
      expect(data.filter.transactionScope, TransactionScope.untaggedOnly);
      expect(data.currency, 'INR');
      expect(
        data.range,
        DateRange(DateTime.utc(2026, 7, 1), DateTime.utc(2026, 12, 20)),
      );
      expect(data.overview.summary.netExpense, 8750000);
      expect(data.overviewTimeline.interval, AggregationInterval.monthly);
      expect(data.overviewComposition.map((entry) => entry.categoryId), [
        'rent',
        'food',
      ]);
      expect(
        data.categories.take(3).map((entry) => entry.categoryId),
        ['rent', 'food', 'groceries'],
        reason: 'categories with spending first, then the rest to choose from',
      );
      expect(
        data.categoryComparison.series.map((series) => series.categoryId),
        ['rent', 'food'],
        reason: 'the largest categories are compared until the user chooses',
      );
      expect(data.tags.single.tagName, 'Europe 2027');
      expect(data.categoryDetail, isNull);
      expect(data.tagDetail, isNull);
      expect(data.inspection, isNull);
      expect(data.hasSpending, isTrue);
    },
  );

  test('filters are shared by the sections and can be reset', () async {
    cubit.setFilter(everything);
    var data = await settled();
    expect(data.overview.summary.netExpense, 12550000);
    expect(data.categories.first.categoryId, 'rent');
    expect(data.categories[1].categoryId, 'travel');

    cubit.selectSection(InsightsSection.categories);
    expect(
      cubit.state.data!.view.section,
      InsightsSection.categories,
      reason: 'the section switches at once',
    );
    data = await settled();
    expect(data.view.section, InsightsSection.categories);
    expect(
      data.view.filter,
      everything,
      reason: 'changing section never changes the scope',
    );

    cubit.resetFilters();
    data = await settled();
    expect(data.view.filter, const AnalyticsFilter());
    expect(data.view.section, InsightsSection.categories);
    expect(data.overview.summary.netExpense, 8750000);
  });

  test(
    'a category opens in Categories within the scope of the filters',
    () async {
      cubit.selectCategory('food');
      var data = await settled();
      expect(data.view.section, InsightsSection.categories);
      expect(data.categoryDetail!.categoryId, 'food');
      expect(
        data.categoryDetail!.summary.netExpense,
        750000,
        reason: 'the food of the trip is not part of untagged spending',
      );
      expect(data.view.filter, const AnalyticsFilter());

      cubit.setFilter(const AnalyticsFilter(tagIds: {europe}));
      data = await settled();
      expect(data.categoryDetail!.summary.netExpense, 300000);

      cubit.setFilter(everything);
      data = await settled();
      expect(data.categoryDetail!.summary.netExpense, 1050000);

      cubit.selectCategory(null);
      data = await settled();
      expect(data.categoryDetail, isNull);
      expect(data.view.section, InsightsSection.categories);
    },
  );

  test('a tag is the context of its detail only', () async {
    cubit.selectTag(europe);
    var data = await settled();
    expect(data.view.section, InsightsSection.tags);
    expect(data.tagDetail!.totalExpense, 3800000);
    expect(
      {for (final entry in data.tagComposition) entry.categoryId: entry.amount},
      {'travel': 3500000, 'food': 300000},
    );
    expect(
      data.view.filter,
      const AnalyticsFilter(),
      reason: 'opening a tag does not change the scope of the other sections',
    );
    expect(data.overview.summary.netExpense, 8750000);

    cubit.selectTag(null);
    data = await settled();
    expect(data.tagDetail, isNull);
    expect(data.view.section, InsightsSection.tags);
  });

  test('tags can be sorted', () async {
    await spend(500, DateTime.utc(2026, 12, 18), 'food', tags: ['Office']);
    expect((await settled()).tags.map((tag) => tag.tagName), [
      'Europe 2027',
      'Office',
    ]);
    cubit.setTagSort(TagSort.recent);
    final data = await settled();
    expect(data.tagSort, TagSort.recent);
    expect(data.tags.map((tag) => tag.tagName), ['Office', 'Europe 2027']);
  });

  test('a chart is configured on its own', () async {
    const trend = InsightChart.overviewTrend;
    cubit.configureChart(
      trend,
      trend.defaults.copyWith(
        type: ChartType.line,
        metric: ChartMetric.count,
        interval: AggregationInterval.quarterly,
        comparison: ComparisonPeriod.previousPeriod,
      ),
    );
    var data = await settled();
    expect(data.view.chart(trend).type, ChartType.line);
    expect(data.overviewTimeline.interval, AggregationInterval.quarterly);
    expect(
      data.overviewTimeline.points.map((point) => point.transactionCount),
      [2, 6],
    );
    expect(data.overviewTimeline.comparisonRange, isNotNull);
    expect(
      data.view.filter,
      const AnalyticsFilter(),
      reason: 'the shared filters are untouched',
    );
    expect(
      data.categoryComparison.interval,
      AggregationInterval.monthly,
      reason: 'other charts keep their own interval',
    );

    cubit.configureChart(trend, trend.defaults);
    data = await settled();
    expect(data.view.charts, isEmpty);
    expect(data.overviewTimeline.interval, AggregationInterval.monthly);

    const composition = InsightChart.overviewComposition;
    cubit.configureChart(
      composition,
      composition.defaults.copyWith(sorting: ChartSorting.alphabetical),
    );
    data = await settled();
    expect(data.overviewComposition.map((entry) => entry.categoryName), [
      'Food & dining',
      'Rent & housing',
    ]);
  });

  test(
    'a chart follows the filters where it has no setting of its own',
    () async {
      cubit.setFilter(
        const AnalyticsFilter(
          aggregationInterval: AggregationInterval.quarterly,
          comparisonPeriod: ComparisonPeriod.samePeriodLastYear,
        ),
      );
      final data = await settled();
      expect(data.overviewTimeline.interval, AggregationInterval.quarterly);
      expect(data.categoryComparison.interval, AggregationInterval.quarterly);
      expect(
        data.overviewTimeline.comparisonRange,
        DateRange(DateTime.utc(2025, 7, 1), DateTime.utc(2025, 12, 20)),
      );
    },
  );

  test(
    'an interval of the trend is looked into until the filters change',
    () async {
      final november = DateRange(
        DateTime.utc(2026, 11, 1),
        DateTime.utc(2026, 11, 30),
      );
      cubit.inspectPeriod(november);
      var data = await settled();
      expect(data.inspection!.period, november);
      expect(data.inspection!.netExpense, 2300000);
      expect(data.inspection!.contributions, hasLength(2));

      cubit.setFilter(everything);
      data = await settled();
      expect(data.inspection, isNull);
    },
  );

  test('a view is saved, restored, updated, renamed and deleted', () async {
    cubit
      ..setFilter(
        const AnalyticsFilter(
          dateRangeType: DateRangeType.last12Months,
          transactionScope: TransactionScope.all,
        ),
      )
      ..selectCategory('food')
      ..configureChart(
        InsightChart.categoryTrend,
        InsightChart.categoryTrend.defaults.copyWith(type: ChartType.column),
      );
    await settled();
    final wanted = cubit.view;
    await cubit.saveView('Food – last 12 months');
    var data = await settled();
    final saved = data.savedViews.single;
    expect(saved.name, 'Food – last 12 months');
    expect(saved.view, wanted);
    expect(data.activeView, saved);

    cubit
      ..resetFilters()
      ..selectSection(InsightsSection.overview)
      ..selectCategory(null);
    await settled();
    expect(cubit.view, isNot(wanted));

    cubit.applySavedView(saved);
    data = await settled();
    expect(data.view, wanted);
    expect(data.view.section, InsightsSection.categories);
    expect(data.categoryDetail!.categoryId, 'food');
    expect(data.categoryDetail!.summary.netExpense, 1050000);
    expect(
      data.range,
      DateRange(DateTime.utc(2026, 1, 1), DateTime.utc(2026, 12, 20)),
    );

    cubit.selectCategory('rent');
    await settled();
    await cubit.updateSavedView(saved.id, replace: true);
    data = await settled();
    expect(data.savedViews.single.view.selectedCategoryId, 'rent');
    expect(data.savedViews.single.name, 'Food – last 12 months');

    await cubit.updateSavedView(saved.id, name: 'Rent');
    await expectLater(
      cubit.saveView('rent'),
      throwsA(isA<SavedViewException>()),
    );
    data = await settled();
    expect(data.savedViews.single.name, 'Rent');

    await cubit.deleteSavedView(saved.id);
    data = await settled();
    expect(data.savedViews, isEmpty);
    expect(data.activeView, isNull);
  });

  test('the figures follow the data', () async {
    await spend(4000, DateTime.utc(2026, 12, 19), 'food');
    final data = await settled();
    expect(data.overview.summary.netExpense, 9150000);
    expect(data.overviewTimeline.points.last.amount, 2550000);
  });

  test('a burst of changes is answered with few reloads', () async {
    final before = cubit.loads;
    for (final type in [
      DateRangeType.thisMonth,
      DateRangeType.lastMonth,
      DateRangeType.last3Months,
      DateRangeType.last12Months,
      DateRangeType.thisYear,
      DateRangeType.allTime,
    ]) {
      cubit.setFilter(const AnalyticsFilter().withRange(type));
    }
    final data = await settled();
    expect(cubit.loads - before, lessThanOrEqualTo(2));
    expect(data.view.filter.dateRangeType, DateRangeType.allTime);
    expect(
      data.range,
      DateRange(DateTime.utc(2026, 9, 1), DateTime.utc(2026, 12, 20)),
    );
  });

  test('a failed reload keeps the earlier figures and says so', () async {
    cubit.failing = true;
    cubit.setFilter(everything);
    await settled();
    expect(cubit.state.error, contains('No connection'));
    expect(
      cubit.state.data!.overview.summary.netExpense,
      8750000,
      reason: 'the stale figures stay on screen',
    );

    cubit.failing = false;
    await cubit.refresh();
    expect(cubit.state.error, isNull);
    expect(cubit.state.data!.overview.summary.netExpense, 12550000);
  });
}
