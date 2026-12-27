import 'package:flutter/material.dart';

import '../../../core/money.dart';
import '../../../shared/widgets/visuals.dart';
import '../domain/analytics_filter.dart';
import '../domain/analytics_models.dart';
import '../domain/insight_view.dart';
import 'charts.dart';
import 'insight_formats.dart';
import 'insights_widgets.dart';

/// Spending per interval as columns or a line, with the comparison period
/// alongside. The interval that was tapped is spelled out above the chart,
/// so every figure can be read without judging heights.
class TimelineChart extends StatelessWidget {
  const TimelineChart({
    super.key,
    required this.description,
    required this.interval,
    required this.points,
    required this.configuration,
    required this.currency,
    this.comparisonPoints = const [],
    this.comparisonLabel = 'Compared period',
    this.seriesLabel = 'Selected range',
    this.selectedIndex,
    this.onSelected,
    this.height = 200,
  });

  /// What the chart is about, for screen readers.
  final String description;
  final AggregationInterval interval;
  final List<TrendDataPoint> points;
  final ChartConfiguration configuration;
  final String currency;
  final List<TrendDataPoint> comparisonPoints;
  final String comparisonLabel;
  final String seriesLabel;
  final int? selectedIndex;
  final ValueChanged<int>? onSelected;
  final double height;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final metric = configuration.metric;
    String money(int minor) => Money.format(minor, currency);
    String worth(TrendDataPoint point) =>
        InsightFormats.metricValue(point, metric, money);

    if (points.every((point) => point.transactionCount == 0) &&
        points.every((point) => point.amount == 0)) {
      return const PanelEmpty('Nothing was spent in this range.');
    }

    final spansYears =
        points.isNotEmpty &&
        points.first.periodStart.year != points.last.periodEnd.year;
    final labels = [
      for (final point in points)
        InsightFormats.intervalLabel(
          point.period,
          interval,
          spansYears: spansYears,
        ),
    ];
    final current = ChartSeries(
      label: seriesLabel,
      color: scheme.primary,
      values: [for (final point in points) point.valueOf(metric)],
    );
    final compared = comparisonPoints.isEmpty
        ? null
        : ChartSeries(
            label: comparisonLabel,
            color: scheme.outline,
            values: [
              for (final point in comparisonPoints) point.valueOf(metric),
            ],
            dashed: true,
          );

    final index = selectedIndex;
    final selected = index != null && index < points.length
        ? points[index]
        : null;
    final before = index != null && index < comparisonPoints.length
        ? comparisonPoints[index]
        : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: selected == null
              ? Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    '${interval.label} · ${metric.label}'
                    '${onSelected == null ? '' : ' · tap an interval'}',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                )
              : Semantics(
                  liveRegion: true,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        InsightFormats.intervalTitle(selected.period, interval),
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                      Text(
                        [
                          worth(selected),
                          if (metric == ChartMetric.total)
                            InsightFormats.transactions(
                              selected.transactionCount,
                            ),
                          if (metric == ChartMetric.count)
                            money(selected.amount),
                          if (before != null) 'before: ${worth(before)}',
                        ].join(' · '),
                        style: theme.textTheme.titleSmall,
                      ),
                    ],
                  ),
                ),
        ),
        const SizedBox(height: 4),
        SeriesChart(
          kind: configuration.type == ChartType.line
              ? SeriesChartKind.line
              : SeriesChartKind.column,
          labels: labels,
          series: [?compared, current],
          selectedIndex: selected == null ? null : index,
          onSelected: onSelected,
          wholeNumbers: metric == ChartMetric.count,
          formatValue: (value) => metric == ChartMetric.count
              ? value.toString()
              : Money.formatCompact(value, currency),
          height: height,
          semanticLabel:
              '$description, ${interval.label.toLowerCase()}, '
              '${metric.label.toLowerCase()}. '
              '${[for (final point in points) '${InsightFormats.intervalTitle(point.period, interval)}: ${worth(point)}'].join('; ')}',
        ),
        if (compared != null) ...[
          const SizedBox(height: 8),
          ChartLegend(series: [current, compared]),
        ],
      ],
    );
  }
}

/// Shares of categories as a donut with a ranked list beside it, or as
/// ranked bars alone. Names, amounts and percentages are always written
/// out; a tap on the ring highlights one share, a tap on a row opens it.
class CompositionChart extends StatefulWidget {
  const CompositionChart({
    super.key,
    required this.entries,
    required this.type,
    required this.currency,
    required this.total,
    required this.description,
    this.onOpen,
    this.selectedId,
  });

  /// In the order they are listed.
  final List<CategoryBreakdown> entries;

  /// [ChartType.donut], or anything else for bars alone.
  final ChartType type;
  final String currency;

  /// Net spending of everything the chart covers.
  final int total;
  final String description;

  /// Called with the id of the category whose row was tapped.
  final ValueChanged<String>? onOpen;
  final String? selectedId;

  @override
  State<CompositionChart> createState() => _CompositionChartState();
}

class _CompositionChartState extends State<CompositionChart> {
  String? _highlighted;

  Color _color(CategoryBreakdown entry, ColorScheme scheme) => entry.isRemainder
      ? scheme.outline
      : Visuals.category(entry.categoryId).color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final entries = widget.entries;
    String money(int minor) => Money.format(minor, widget.currency);
    if (entries.isEmpty) {
      return const PanelEmpty(
        'Nothing was spent in this range.',
        icon: Icons.donut_large_outlined,
      );
    }
    final donut = widget.type == ChartType.donut;
    final highlighted = entries
        .where((entry) => entry.categoryId == _highlighted)
        .firstOrNull;

    final list = RankedBars(
      selectedId: widget.selectedId ?? highlighted?.categoryId,
      onTap: widget.onOpen == null
          ? null
          : (id) {
              if (id != CategoryBreakdown.remainderId) widget.onOpen!(id);
            },
      bars: [
        for (final entry in entries)
          RankedBar(
            id: entry.categoryId,
            label: entry.categoryName,
            color: _color(entry, scheme),
            icon: donut || entry.isRemainder
                ? null
                : Visuals.category(entry.categoryId).icon,
            value:
                '${money(entry.amount)} · '
                '${InsightFormats.share(entry.percentage)}',
            fraction: entry.percentage / 100,
          ),
      ],
    );
    if (!donut) return list;

    final ring = DonutChart(
      selectedIndex: highlighted == null ? null : entries.indexOf(highlighted),
      onSelected: (index) => setState(
        () => _highlighted = index == null ? null : entries[index].categoryId,
      ),
      semanticLabel:
          '${widget.description}. '
          '${[for (final entry in entries) '${entry.categoryName}: ${money(entry.amount)}, ${InsightFormats.share(entry.percentage)}'].join('; ')}',
      slices: [
        for (final entry in entries)
          DonutSlice(value: entry.amount, color: _color(entry, scheme)),
      ],
      center: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            highlighted?.categoryName ?? 'Total',
            style: theme.textTheme.labelMedium?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
          Text(
            money(highlighted?.amount ?? widget.total),
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          if (highlighted != null)
            Text(
              InsightFormats.share(highlighted.percentage),
              style: theme.textTheme.labelMedium,
            ),
        ],
      ),
    );
    return LayoutBuilder(
      builder: (context, constraints) => constraints.maxWidth >= 440
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                ring,
                const SizedBox(width: 20),
                Expanded(child: list),
              ],
            )
          : Column(children: [ring, const SizedBox(height: 12), list]),
    );
  }
}
