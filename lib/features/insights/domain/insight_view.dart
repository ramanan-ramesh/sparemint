import 'package:equatable/equatable.dart';

import '../../../core/json.dart';
import 'analytics_filter.dart';
import 'analytics_models.dart';

/// The sections inside the Insights destination.
enum InsightsSection {
  overview('Overview'),
  categories('Categories'),
  tags('Tags');

  const InsightsSection(this.label);

  final String label;
}

enum ChartType {
  column('Columns'),
  line('Line'),
  stackedBar('Stacked'),
  donut('Donut');

  const ChartType(this.label);

  final String label;
}

enum ChartSorting {
  amount('Amount'),
  alphabetical('Name');

  const ChartSorting(this.label);

  final String label;
}

/// The charts that can be configured, each with the settings that make
/// sense for it. The first chart type and metric are the defaults.
enum InsightChart {
  overviewTrend(
    'Spending over time',
    types: [ChartType.column, ChartType.line],
    metrics: ChartMetric.values,
    hasIntervals: true,
    hasComparison: true,
  ),
  overviewComposition(
    'Category composition',
    types: [ChartType.donut, ChartType.column],
    hasSorting: true,
  ),
  categoryTrend(
    'Category trend',
    types: [ChartType.line, ChartType.column],
    metrics: ChartMetric.values,
    hasIntervals: true,
    hasComparison: true,
  ),
  categoryComparison(
    'Category comparison',
    types: [ChartType.line, ChartType.stackedBar, ChartType.column],
    metrics: [ChartMetric.total, ChartMetric.count],
    hasIntervals: true,
  ),
  tagComposition(
    'Tag composition',
    types: [ChartType.donut, ChartType.column],
    hasSorting: true,
  ),
  tagTimeline(
    'Tag timeline',
    types: [ChartType.column, ChartType.line],
    metrics: [ChartMetric.total, ChartMetric.count],
    hasIntervals: true,
    hasCumulative: true,
  );

  const InsightChart(
    this.title, {
    required this.types,
    this.metrics = const [ChartMetric.total],
    this.hasIntervals = false,
    this.hasComparison = false,
    this.hasSorting = false,
    this.hasCumulative = false,
  });

  final String title;
  final List<ChartType> types;
  final List<ChartMetric> metrics;
  final bool hasIntervals;
  final bool hasComparison;
  final bool hasSorting;
  final bool hasCumulative;

  ChartConfiguration get defaults =>
      ChartConfiguration(type: types.first, metric: metrics.first);
}

const Object _keep = Object();

/// How one chart shows its data. A null [interval] or [comparison] follows
/// the filters shared by all sections.
class ChartConfiguration extends Equatable {
  const ChartConfiguration({
    required this.type,
    this.metric = ChartMetric.total,
    this.interval,
    this.comparison,
    this.sorting = ChartSorting.amount,
    this.cumulative = false,
  });

  factory ChartConfiguration.fromJson(InsightChart chart, Json json) {
    final type = enumFromJson(
      ChartType.values,
      json['type'],
      chart.types.first,
    );
    final metric = enumFromJson(
      ChartMetric.values,
      json['metric'],
      chart.metrics.first,
    );
    return ChartConfiguration(
      type: chart.types.contains(type) ? type : chart.types.first,
      metric: chart.metrics.contains(metric) ? metric : chart.metrics.first,
      interval: !chart.hasIntervals || json['interval'] == null
          ? null
          : enumFromJson(
              AggregationInterval.values,
              json['interval'],
              AggregationInterval.monthly,
            ),
      comparison: !chart.hasComparison || json['comparison'] == null
          ? null
          : enumFromJson(
              ComparisonPeriod.values,
              json['comparison'],
              ComparisonPeriod.none,
            ),
      sorting: enumFromJson(
        ChartSorting.values,
        json['sorting'],
        ChartSorting.amount,
      ),
      cumulative: chart.hasCumulative && json['cumulative'] == true,
    );
  }

  final ChartType type;
  final ChartMetric metric;
  final AggregationInterval? interval;
  final ComparisonPeriod? comparison;
  final ChartSorting sorting;

  /// Adds up the intervals of a timeline, so each point is the total so far.
  final bool cumulative;

  ChartConfiguration copyWith({
    ChartType? type,
    ChartMetric? metric,
    Object? interval = _keep,
    Object? comparison = _keep,
    ChartSorting? sorting,
    bool? cumulative,
  }) => ChartConfiguration(
    type: type ?? this.type,
    metric: metric ?? this.metric,
    interval: identical(interval, _keep)
        ? this.interval
        : interval as AggregationInterval?,
    comparison: identical(comparison, _keep)
        ? this.comparison
        : comparison as ComparisonPeriod?,
    sorting: sorting ?? this.sorting,
    cumulative: cumulative ?? this.cumulative,
  );

  Json toJson() => {
    'type': type.name,
    'metric': metric.name,
    'interval': interval?.name,
    'comparison': comparison?.name,
    'sorting': sorting.name,
    'cumulative': cumulative ? true : null,
  }..removeWhere((key, value) => value == null);

  @override
  List<Object?> get props => [
    type,
    metric,
    interval,
    comparison,
    sorting,
    cumulative,
  ];
}

/// Everything that decides what Insights shows: the section, the filters,
/// what is selected and how each chart is set up. This is what a saved
/// view keeps; what is merely being looked at, such as a search text, is
/// not part of it.
class InsightsView extends Equatable {
  const InsightsView({
    this.section = InsightsSection.overview,
    this.filter = const AnalyticsFilter(),
    this.selectedCategoryId,
    this.comparedCategoryIds = const [],
    this.selectedTagId,
    this.charts = const {},
  });

  factory InsightsView.fromJson(Json json) => InsightsView(
    section: enumFromJson(
      InsightsSection.values,
      json['analyticsSection'],
      InsightsSection.overview,
    ),
    filter: AnalyticsFilter.fromJson(
      Map<String, dynamic>.from(json['filters'] as Map? ?? const {}),
      Map<String, dynamic>.from(
        json['dateRangeConfiguration'] as Map? ?? const {},
      ),
    ),
    selectedCategoryId: json['selectedCategoryId'] as String?,
    comparedCategoryIds: stringListFromJson(json['comparedCategoryIds']),
    selectedTagId: json['selectedTagId'] as String?,
    charts: {
      for (final entry
          in (json['chartConfiguration'] as Map? ?? const {}).entries)
        for (final chart in InsightChart.values)
          if (chart.name == entry.key)
            chart: ChartConfiguration.fromJson(
              chart,
              Map<String, dynamic>.from(entry.value as Map),
            ),
    },
  );

  final InsightsSection section;
  final AnalyticsFilter filter;

  /// The category whose detail is open in Categories.
  final String? selectedCategoryId;

  /// The categories compared in Categories; empty compares the largest.
  final List<String> comparedCategoryIds;

  /// The tag whose detail is open in Tags.
  final String? selectedTagId;

  /// Charts that differ from their defaults.
  final Map<InsightChart, ChartConfiguration> charts;

  ChartConfiguration chart(InsightChart chart) =>
      charts[chart] ?? chart.defaults;

  InsightsView copyWith({
    InsightsSection? section,
    AnalyticsFilter? filter,
    Object? selectedCategoryId = _keep,
    List<String>? comparedCategoryIds,
    Object? selectedTagId = _keep,
    Map<InsightChart, ChartConfiguration>? charts,
  }) => InsightsView(
    section: section ?? this.section,
    filter: filter ?? this.filter,
    selectedCategoryId: identical(selectedCategoryId, _keep)
        ? this.selectedCategoryId
        : selectedCategoryId as String?,
    comparedCategoryIds: comparedCategoryIds ?? this.comparedCategoryIds,
    selectedTagId: identical(selectedTagId, _keep)
        ? this.selectedTagId
        : selectedTagId as String?,
    charts: charts ?? this.charts,
  );

  Json toJson() => {
    'analyticsSection': section.name,
    'filters': filter.filtersToJson(),
    'dateRangeConfiguration': filter.dateRangeToJson(),
    'chartConfiguration': {
      for (final entry in charts.entries) entry.key.name: entry.value.toJson(),
    },
    'selectedCategoryId': selectedCategoryId,
    'comparedCategoryIds': comparedCategoryIds.isEmpty
        ? null
        : comparedCategoryIds,
    'selectedTagId': selectedTagId,
  }..removeWhere((key, value) => value == null);

  @override
  List<Object?> get props => [
    section,
    filter,
    selectedCategoryId,
    comparedCategoryIds,
    selectedTagId,
    charts,
  ];
}

/// A view of Insights that the user saved under a name, to open again.
class SavedInsightView extends Equatable {
  const SavedInsightView({
    required this.id,
    required this.name,
    required this.view,
    required this.createdAt,
    required this.updatedAt,
  });

  factory SavedInsightView.fromJson(Json json) => SavedInsightView(
    id: json['id'] as String,
    name: json['name'] as String,
    view: InsightsView.fromJson(json),
    createdAt: dateFromJson(json['createdAt'])!,
    updatedAt: dateFromJson(json['updatedAt'])!,
  );

  static const int maxNameLength = 40;

  final String id;
  final String name;
  final InsightsView view;
  final DateTime createdAt;
  final DateTime updatedAt;

  Json toJson() => {
    'id': id,
    'name': name,
    ...view.toJson(),
    'createdAt': dateToJson(createdAt),
    'updatedAt': dateToJson(updatedAt),
  };

  @override
  List<Object?> get props => [id, name, view, createdAt, updatedAt];
}
