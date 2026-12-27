import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sparemint/app/app.dart';
import 'package:sparemint/app/app_services.dart';
import 'package:sparemint/app/sample_data.dart';
import 'package:sparemint/core/clock.dart';
import 'package:sparemint/features/insights/domain/analytics_filter.dart';
import 'package:sparemint/features/insights/domain/analytics_models.dart';
import 'package:sparemint/features/insights/domain/insight_view.dart';
import 'package:sparemint/features/insights/presentation/categories_section.dart';
import 'package:sparemint/features/insights/presentation/charts.dart';
import 'package:sparemint/features/insights/presentation/insights_cubit.dart';
import 'package:sparemint/features/insights/presentation/insights_screen.dart';

import '../support/test_store.dart';

const phone = Size(390, 844);

/// Opens the app at [size] on the Insights destination. The sample holds
/// four months of everyday spending and a trip tagged "Tokyo trip".
Future<AppServices> pumpInsights(
  WidgetTester tester, {
  Size size = phone,
  bool sample = true,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final services = AppServices(
    store: await openTestStore(),
    clock: FixedClock(DateTime.utc(2026, 12, 20, 10)),
    localOffset: Duration.zero,
  );
  if (sample) await tester.runAsync(() => SampleData.load(services));
  await tester.pumpWidget(SparemintApp(services: services));
  await tester.pumpAndSettle();
  await tester.tap(find.byIcon(Icons.insights_outlined));
  await tester.pumpAndSettle();
  return services;
}

InsightsCubit cubitOf(WidgetTester tester) =>
    tester.element(find.byType(InsightsScreen)).read<InsightsCubit>();

/// The button of a section inside Insights.
Finder section(String label) => find.descendant(
  of: find.byType(SegmentedButton<InsightsSection>),
  matching: find.text(label),
);

Future<void> openSection(WidgetTester tester, String label) async {
  await tester.tap(section(label));
  await tester.pumpAndSettle();
}

Future<void> tapVisible(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('Insights opens on the overview, inside the same navigation', (
    tester,
  ) async {
    await pumpInsights(tester);

    expect(find.byType(NavigationDestination), findsNWidgets(4));
    for (final label in ['Overview', 'Categories', 'Tags']) {
      expect(section(label), findsOneWidget);
    }
    expect(cubitOf(tester).view, const InsightsView());
    expect(find.text('Last 6 months'), findsOneWidget);
    expect(find.text('Jul 1 – Dec 20, 2026'), findsOneWidget);
    expect(
      find.text('Untagged spending'),
      findsOneWidget,
      reason: 'the scope of the figures is always on screen',
    );

    for (final panel in [
      'Total spent',
      'Monthly average',
      'Top category',
      'Change',
      'Spending over time',
      'Where it went',
      'Top categories',
      'Top merchants',
    ]) {
      expect(find.text(panel), findsOneWidget, reason: panel);
    }
    expect(find.text('₹1,36,502'), findsNWidgets(2));
    expect(find.text('Rent & housing'), findsWidgets);
    expect(
      find.text('Travel'),
      findsNothing,
      reason: 'the trip is tagged and stays out of the general figures',
    );
    expect(find.byType(DonutChart), findsOneWidget);
  });

  testWidgets('a tag has its own composition, timeline and transactions', (
    tester,
  ) async {
    await pumpInsights(tester);
    await openSection(tester, 'Tags');

    expect(find.text('Tagged spending'), findsOneWidget);
    expect(find.text('Tokyo trip'), findsOneWidget);
    expect(find.text('₹83,600'), findsOneWidget);
    expect(find.text('3 transactions · mostly Travel'), findsOneWidget);
    expect(find.text('Nov 20 – Nov 23, 2026'), findsOneWidget);

    await tapVisible(tester, find.text('Tokyo trip'));
    expect(find.text('Tag: Tokyo trip'), findsOneWidget);
    expect(find.text('Categories of Tokyo trip'), findsOneWidget);
    expect(find.text('₹80,400 · 96%'), findsOneWidget);
    expect(find.text('₹3,200 · 3.8%'), findsOneWidget);
    expect(find.text('Spending over time'), findsOneWidget);
    for (final payee in [
      'Flights To Tokyo',
      'Shinjuku Hotel',
      'Ichiran Ramen',
    ]) {
      expect(find.text(payee), findsOneWidget);
    }
    expect(
      cubitOf(tester).view.filter,
      const AnalyticsFilter(),
      reason: 'the tag is the context of this page, not a new global scope',
    );

    // A category of the tag lists its transactions inside the tag.
    await tapVisible(tester, find.text('Food & dining').first);
    expect(find.text('Flights To Tokyo'), findsNothing);
    expect(find.text('Ichiran Ramen'), findsOneWidget);
    expect(find.text('Open in Categories'), findsOneWidget);

    // From there the category opens under the scope of the filters.
    await tapVisible(tester, find.text('Open in Categories'));
    expect(cubitOf(tester).view.section, InsightsSection.categories);
    expect(find.text('Untagged spending'), findsOneWidget);
    expect(find.text('Ichiran Ramen'), findsNothing);
    expect(find.text('Zomato'), findsWidgets);

    await openSection(tester, 'Tags');
    await tapVisible(tester, find.byTooltip('All tags'));
    expect(find.text('Search tags'), findsOneWidget);
  });

  testWidgets('removing a tag returns an expense to everyday spending', (
    tester,
  ) async {
    final services = await pumpInsights(tester);
    const everyday = AnalyticsFilter();
    final before = await tester.runAsync(
      () => services.analytics.overview(everyday),
    );
    await openSection(tester, 'Tags');
    await tapVisible(tester, find.text('Tokyo trip'));

    await tapVisible(tester, find.text('Shinjuku Hotel'));
    await tapVisible(tester, find.byTooltip('Remove tag Tokyo trip').last);
    await tapVisible(tester, find.text('Save'));

    final after = await tester.runAsync(
      () => services.analytics.overview(everyday),
    );
    expect(after!.summary.netExpense, before!.summary.netExpense + 1840000);
    final trip = await tester.runAsync(
      () => services.analytics.tagAnalytics(everyday, 'tokyo trip'),
    );
    expect(trip!.totalExpense, 8360000 - 1840000);
    expect(find.text('Shinjuku Hotel'), findsNothing);
    final audit = await tester.runAsync(services.auditor.verify);
    expect(audit!.mismatches, isEmpty);
  });

  testWidgets('tags are searched and sorted', (tester) async {
    final services = await pumpInsights(tester);
    await tester.runAsync(
      () => services.review.recordManual(
        amountMinor: 120000,
        currency: 'INR',
        categoryId: 'food',
        tags: const ['Office party'],
      ),
    );
    await tester.pumpAndSettle();
    await openSection(tester, 'Tags');
    expect(find.text('Office party'), findsOneWidget);

    await tester.enterText(
      find.widgetWithText(TextField, 'Search tags'),
      'tok',
    );
    await tester.pumpAndSettle();
    expect(find.text('Office party'), findsNothing);
    expect(find.text('Tokyo trip'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Search tags'), '');
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Sort tags'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Most recent').last);
    await tester.pumpAndSettle();
    expect(cubitOf(tester).state.data!.tags.first.tagName, 'Office party');
    expect(
      tester.getTopLeft(find.text('Office party')).dy,
      lessThan(tester.getTopLeft(find.text('Tokyo trip')).dy),
    );
  });

  testWidgets('a category opens from the overview and lists its transactions', (
    tester,
  ) async {
    final services = await pumpInsights(tester);
    await tapVisible(tester, find.text('Food & dining').last);

    expect(cubitOf(tester).view.section, InsightsSection.categories);
    expect(cubitOf(tester).view.selectedCategoryId, 'food');
    expect(find.text('Untagged spending'), findsOneWidget);
    for (final panel in ['Trend', 'Period comparison', 'Avg. transaction']) {
      expect(find.text(panel), findsOneWidget, reason: panel);
    }
    expect(find.text('₹9,065'), findsWidgets);
    expect(
      tester.widget<SeriesChart>(find.byType(SeriesChart)).kind,
      SeriesChartKind.line,
    );

    // A transaction opens the form Review uses, where its tags can change.
    await tapVisible(tester, find.text('Zomato').first);
    expect(find.text('Do not count this'), findsOneWidget);
    await tapVisible(tester, find.text('Add tags'));
    await tester.enterText(
      find.widgetWithText(TextField, 'Tags (optional)'),
      'Party,',
    );
    await tester.pumpAndSettle();
    await tapVisible(tester, find.text('Save'));

    final tags = await tester.runAsync(
      () => services.analytics.tagSummaries(const AnalyticsFilter()),
    );
    expect(tags!.map((tag) => tag.tagName), contains('Party'));
    expect(
      find.text('₹9,065'),
      findsNothing,
      reason: 'the tagged expense left the untagged figures of the category',
    );

    await tapVisible(tester, find.byTooltip('All categories'));
    expect(find.text('Search categories'), findsOneWidget);
    expect(find.text('Trend'), findsNothing);
  });

  testWidgets('correcting a remembered payee from Insights keeps its rule', (
    tester,
  ) async {
    final services = await pumpInsights(tester);
    cubitOf(tester).selectCategory('rent');
    await tester.pumpAndSettle();

    await tapVisible(tester, find.text('Ramesh Kumar').first);
    expect(
      tester
          .widget<SwitchListTile>(
            find.widgetWithText(SwitchListTile, 'Remember for Ramesh Kumar'),
          )
          .value,
      isTrue,
      reason: 'the entry Review still lists is opened, with its rule',
    );
    await tapVisible(tester, find.text('Add tags'));
    await tester.enterText(
      find.widgetWithText(TextField, 'Tags (optional)'),
      'Home,',
    );
    await tester.pumpAndSettle();
    await tapVisible(tester, find.text('Save'));

    final rules = await tester.runAsync(services.ingestion.ruleBook);
    expect(
      rules!.rules
          .where((rule) => rule.pattern == 'RAMESHKUMAR')
          .single
          .categoryId,
      'rent',
    );
    final tags = await tester.runAsync(
      () => services.analytics.tagSummaries(const AnalyticsFilter()),
    );
    expect(tags!.map((tag) => tag.tagName), contains('Home'));
  });

  testWidgets('categories are searched, selected and compared', (tester) async {
    await pumpInsights(tester);
    await openSection(tester, 'Categories');

    // On a phone the comparison follows the list of categories.
    final list = find
        .descendant(
          of: find.byType(CategoriesSection),
          matching: find.byType(Scrollable),
        )
        .first;
    expect(find.text('Search categories'), findsOneWidget);
    expect(
      find.widgetWithText(ListTile, 'Health'),
      findsNothing,
      reason: 'categories without spending are folded away',
    );
    await tester.scrollUntilVisible(
      find.text('Compare categories'),
      300,
      scrollable: list,
    );
    expect(
      cubitOf(
        tester,
      ).state.data!.categoryComparison.series.map((item) => item.categoryId),
      ['rent', 'fuel', 'groceries'],
    );

    await tapVisible(tester, find.text('Choose categories'));
    await tester.tap(find.widgetWithText(CheckboxListTile, 'Rent & housing'));
    await tester.tap(find.widgetWithText(CheckboxListTile, 'Food & dining'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Compare'));
    await tester.pumpAndSettle();
    expect(cubitOf(tester).view.comparedCategoryIds, [
      'fuel',
      'groceries',
      'food',
    ]);

    await tapVisible(
      tester,
      find.byTooltip('Chart settings: Category comparison'),
    );
    await tapVisible(tester, find.text('Stacked'));
    await tapVisible(tester, find.text('Done'));
    expect(
      tester.widget<SeriesChart>(find.byType(SeriesChart)).kind,
      SeriesChartKind.stacked,
    );

    final search = find.widgetWithText(TextField, 'Search categories');
    await tester.scrollUntilVisible(search, -300, scrollable: list);
    await tester.enterText(search, 'subs');
    await tester.pumpAndSettle();
    expect(find.widgetWithText(ListTile, 'Fuel'), findsNothing);
    await tapVisible(tester, find.widgetWithText(ListTile, 'Subscriptions'));
    expect(cubitOf(tester).view.selectedCategoryId, 'subscriptions');
    expect(find.text('Trend'), findsOneWidget);
  });

  testWidgets('filters are applied from the sheet and removed by their chips', (
    tester,
  ) async {
    await pumpInsights(tester);
    await tester.tap(find.byTooltip('Filters'));
    await tester.pumpAndSettle();

    await tapVisible(tester, find.widgetWithText(ChoiceChip, 'All spending'));
    await tapVisible(
      tester,
      find.widgetWithText(ChoiceChip, 'Previous period'),
    );
    await tapVisible(
      tester,
      find.widgetWithText(FilterChip, 'Axis Ace ••4321'),
    );
    expect(
      cubitOf(tester).view.filter,
      const AnalyticsFilter(),
      reason: 'nothing changes before Apply',
    );
    await tapVisible(tester, find.text('Apply'));

    final filter = cubitOf(tester).view.filter;
    expect(filter.transactionScope, TransactionScope.all);
    expect(filter.comparisonPeriod, ComparisonPeriod.previousPeriod);
    expect(filter.accountIds, {'sample-axis'});
    expect(find.widgetWithText(InputChip, 'All spending'), findsOneWidget);
    expect(
      find.widgetWithText(InputChip, 'vs previous period'),
      findsOneWidget,
    );
    expect(
      find.text('Travel'),
      findsWidgets,
      reason: 'the trip is part of all spending',
    );

    await tapVisible(tester, find.byTooltip('Remove filter Axis Ace ••4321'));
    expect(cubitOf(tester).view.filter.accountIds, isEmpty);
    expect(cubitOf(tester).view.filter.transactionScope, TransactionScope.all);
    expect(find.text('₹2,20,102'), findsNWidgets(2));

    await tapVisible(tester, find.byTooltip('Reset all filters'));
    expect(cubitOf(tester).view.filter, const AnalyticsFilter());
    expect(find.text('Untagged spending'), findsOneWidget);
    expect(find.byTooltip('Reset all filters'), findsNothing);
  });

  testWidgets('the date range is chosen in the header', (tester) async {
    await pumpInsights(tester);
    await tester.tap(find.byTooltip('Date range'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('This month').last);
    await tester.pumpAndSettle();

    expect(find.text('This month'), findsOneWidget);
    expect(find.text('Dec 1 – Dec 20, 2026'), findsOneWidget);
    final data = cubitOf(tester).state.data!;
    expect(data.overviewTimeline.interval, AggregationInterval.daily);
    expect(data.overviewTimeline.points, hasLength(20));
  });

  testWidgets('chart settings offer what a chart can use and redraw it', (
    tester,
  ) async {
    await pumpInsights(tester);
    await tester.tap(find.byTooltip('Chart settings: Spending over time'));
    await tester.pumpAndSettle();
    for (final offered in [
      'Chart type',
      'Metric',
      'Interval',
      'Compare with',
    ]) {
      expect(find.text(offered), findsOneWidget, reason: offered);
    }
    expect(find.text('Sort by'), findsNothing);
    expect(
      find.widgetWithText(ChoiceChip, 'Daily'),
      findsNothing,
      reason: 'six months are too long for daily columns',
    );
    for (final choice in [
      'Line',
      'Transactions',
      'Weekly',
      'Same period last year',
    ]) {
      await tapVisible(tester, find.widgetWithText(ChoiceChip, choice));
    }
    await tapVisible(tester, find.text('Done'));

    final configuration = cubitOf(
      tester,
    ).view.chart(InsightChart.overviewTrend);
    expect(configuration.type, ChartType.line);
    expect(configuration.metric, ChartMetric.count);
    expect(configuration.interval, AggregationInterval.weekly);
    expect(configuration.comparison, ComparisonPeriod.samePeriodLastYear);
    final chart = tester.widget<SeriesChart>(find.byType(SeriesChart));
    expect(chart.kind, SeriesChartKind.line);
    expect(chart.series, hasLength(2));
    expect(chart.wholeNumbers, isTrue);
    expect(
      find.text('Weekly · Transactions · tap an interval'),
      findsOneWidget,
    );

    await tapVisible(
      tester,
      find.byTooltip('Chart settings: Category composition'),
    );
    expect(find.text('Metric'), findsNothing);
    expect(find.text('Interval'), findsNothing);
    await tapVisible(tester, find.widgetWithText(ChoiceChip, 'Bars'));
    await tapVisible(tester, find.widgetWithText(ChoiceChip, 'Name'));
    await tapVisible(tester, find.text('Done'));
    expect(find.byType(DonutChart), findsNothing);
    expect(
      cubitOf(tester).state.data!.overviewComposition.first.categoryName,
      'Bills & utilities',
    );
  });

  testWidgets('tapping an interval of the trend shows what it is made of', (
    tester,
  ) async {
    await pumpInsights(tester);
    final chart = find.byType(SeriesChart);
    final box = tester.getRect(chart);
    // The last of six monthly columns.
    await tester.tapAt(Offset(box.right - 20, box.center.dy));
    await tester.pumpAndSettle();

    final inspection = cubitOf(tester).state.data!.inspection!;
    expect(
      inspection.period,
      DateRange(DateTime.utc(2026, 12, 1), DateTime.utc(2026, 12, 20)),
    );
    expect(find.text('Dec 1 – Dec 20, 2026'), findsWidgets);
    expect(find.textContaining('₹33,804'), findsWidgets);

    await tapVisible(tester, find.byTooltip('Close this interval'));
    expect(cubitOf(tester).state.data!.inspection, isNull);
  });

  testWidgets('a view is saved, opened again, updated and deleted', (
    tester,
  ) async {
    final services = await pumpInsights(tester);
    final cubit = cubitOf(tester);
    cubit
      ..setFilter(
        const AnalyticsFilter(
          dateRangeType: DateRangeType.last12Months,
          transactionScope: TransactionScope.all,
        ),
      )
      ..selectTag('tokyo trip');
    await tester.pumpAndSettle();
    final wanted = cubit.view;

    await tester.tap(find.byTooltip('Saved views'));
    await tester.pumpAndSettle();
    expect(find.text('Nothing saved yet.'), findsOneWidget);
    await tester.tap(find.text('Save current view'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Name of the view'),
      'Tokyo – category breakdown',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Saved Tokyo – category breakdown'), findsOneWidget);
    expect(
      find.text('Save current view'),
      findsNothing,
      reason: 'sheet closed',
    );

    cubit
      ..resetFilters()
      ..selectTag(null)
      ..selectSection(InsightsSection.overview);
    await tester.pumpAndSettle();
    expect(cubit.view, const InsightsView());

    await tester.tap(find.byTooltip('Saved views'));
    await tester.pumpAndSettle();
    expect(find.text('Tags · Last 12 months · All spending'), findsOneWidget);
    await tester.tap(find.text('Tokyo – category breakdown'));
    await tester.pumpAndSettle();
    expect(cubit.view, wanted);
    expect(find.text('Tag: Tokyo trip'), findsOneWidget);
    expect(find.text('Last 12 months'), findsOneWidget);

    // Changing the view offers to write it back.
    cubit.setFilter(wanted.filter.withRange(DateRangeType.thisYear));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Saved views'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Update Tokyo – category breakdown'));
    await tester.pumpAndSettle();
    var saved = await tester.runAsync(services.savedViews.views);
    expect(saved!.single.view.filter.dateRangeType, DateRangeType.thisYear);

    await tester.tap(find.byTooltip('Saved views'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('More for Tokyo – category breakdown'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Rename'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Name of the view'),
      'Tokyo',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Tokyo'), findsOneWidget);

    await tester.tap(find.byTooltip('More for Tokyo'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();
    expect(find.text('Nothing saved yet.'), findsOneWidget);
    saved = await tester.runAsync(services.savedViews.views);
    expect(saved, isEmpty);
  });

  testWidgets('an app without spending explains what will appear', (
    tester,
  ) async {
    await pumpInsights(tester, sample: false);
    expect(find.text('Nothing to analyse yet'), findsOneWidget);
    await openSection(tester, 'Tags');
    expect(find.text('No tags yet'), findsOneWidget);
    await openSection(tester, 'Categories');
    expect(find.text('Nothing was spent in this range.'), findsWidgets);
  });

  group('layout', () {
    for (final (name, size) in const [
      ('a small phone', Size(320, 568)),
      ('a large phone', Size(430, 932)),
      ('a tablet', Size(820, 1180)),
      ('a wide window', Size(1440, 900)),
    ]) {
      testWidgets('every section fits $name', (tester) async {
        await pumpInsights(tester, size: size);
        final wide = size.width >= 840;
        expect(
          find.byType(wide ? NavigationRail : NavigationBar),
          findsOneWidget,
        );
        // Wide windows keep the filters open; elsewhere they are a sheet.
        expect(find.byTooltip('Filters'), wide ? findsNothing : findsOneWidget);
        expect(find.text('Filters'), wide ? findsOneWidget : findsNothing);

        void fits(String what) {
          expect(tester.takeException(), isNull, reason: what);
          for (final chart in tester.renderObjectList<RenderBox>(
            find.byType(SeriesChart),
          )) {
            expect(chart.size.width, lessThanOrEqualTo(size.width));
            expect(chart.size.width, greaterThan(120), reason: what);
          }
        }

        fits('overview');
        await openSection(tester, 'Categories');
        fits('categories');
        // Side by side from tablet width; one after the other on a phone.
        final split = find.widgetWithText(TextField, 'Search categories');
        await tapVisible(tester, find.widgetWithText(ListTile, 'Fuel'));
        fits('category detail');
        expect(find.text('Period comparison'), findsOneWidget);
        expect(split, size.width >= 800 ? findsOneWidget : findsNothing);

        await openSection(tester, 'Tags');
        fits('tags');
        await tapVisible(tester, find.text('Tokyo trip').last);
        fits('tag detail');
        expect(find.text('Categories of Tokyo trip'), findsOneWidget);

        if (!wide) {
          await tapVisible(tester, find.byTooltip('Filters'));
          fits('filter sheet');
          await tapVisible(tester, find.text('Apply'));
        } else {
          await tapVisible(
            tester,
            find.widgetWithText(ChoiceChip, 'All spending'),
          );
          expect(
            cubitOf(tester).view.filter.transactionScope,
            TransactionScope.all,
            reason: 'the side panel applies at once',
          );
        }
        await tapVisible(tester, find.byTooltip('Saved views'));
        fits('saved views');
      });
    }
  });
}
