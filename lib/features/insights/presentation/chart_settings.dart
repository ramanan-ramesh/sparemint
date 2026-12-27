import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../domain/analytics_filter.dart';
import '../domain/analytics_periods.dart';
import '../domain/insight_view.dart';
import 'insights_cubit.dart';

/// Opens the settings of one chart. Only what the chart can use is
/// offered; the screen itself stays free of permanent controls.
class ChartSettingsButton extends StatelessWidget {
  const ChartSettingsButton({
    super.key,
    required this.chart,
    required this.range,
  });

  final InsightChart chart;

  /// The days the chart covers, which decide the intervals on offer.
  final DateRange range;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: 'Chart settings: ${chart.title}',
    icon: const Icon(Icons.tune),
    onPressed: () async {
      final cubit = context.read<InsightsCubit>();
      final configuration = await showModalBottomSheet<ChartConfiguration>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        showDragHandle: true,
        constraints: const BoxConstraints(maxWidth: 560),
        builder: (context) => _ChartSettings(
          chart: chart,
          initial: cubit.view.chart(chart),
          intervals: AnalyticsPeriods.allowedIntervals(range),
        ),
      );
      if (configuration != null) cubit.configureChart(chart, configuration);
    },
  );
}

class _ChartSettings extends StatefulWidget {
  const _ChartSettings({
    required this.chart,
    required this.initial,
    required this.intervals,
  });

  final InsightChart chart;
  final ChartConfiguration initial;
  final List<AggregationInterval> intervals;

  @override
  State<_ChartSettings> createState() => _ChartSettingsState();
}

class _ChartSettingsState extends State<_ChartSettings> {
  late ChartConfiguration _configuration = widget.initial;

  void _set(ChartConfiguration configuration) =>
      setState(() => _configuration = configuration);

  /// A composition is drawn as horizontal bars, not columns.
  String _typeLabel(ChartType type) =>
      type == ChartType.column && widget.chart.hasSorting ? 'Bars' : type.label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final chart = widget.chart;
    final configuration = _configuration;

    Widget section(String title, List<Widget> chips) => Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: theme.textTheme.titleSmall),
          const SizedBox(height: 6),
          Wrap(spacing: 8, runSpacing: 4, children: chips),
        ],
      ),
    );

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(chart.title, style: theme.textTheme.titleLarge),
            const SizedBox(height: 16),
            if (chart.types.length > 1)
              section('Chart type', [
                for (final type in chart.types)
                  ChoiceChip(
                    label: Text(_typeLabel(type)),
                    selected: configuration.type == type,
                    onSelected: (_) => _set(configuration.copyWith(type: type)),
                  ),
              ]),
            if (chart.metrics.length > 1)
              section('Metric', [
                for (final metric in chart.metrics)
                  ChoiceChip(
                    label: Text(metric.label),
                    selected: configuration.metric == metric,
                    onSelected: (_) =>
                        _set(configuration.copyWith(metric: metric)),
                  ),
              ]),
            if (chart.hasIntervals)
              section('Interval', [
                ChoiceChip(
                  label: const Text('Same as filters'),
                  selected:
                      configuration.interval == null ||
                      !widget.intervals.contains(configuration.interval),
                  onSelected: (_) =>
                      _set(configuration.copyWith(interval: null)),
                ),
                for (final interval in widget.intervals)
                  ChoiceChip(
                    label: Text(interval.label),
                    selected: configuration.interval == interval,
                    onSelected: (_) =>
                        _set(configuration.copyWith(interval: interval)),
                  ),
              ]),
            if (chart.hasComparison)
              section('Compare with', [
                ChoiceChip(
                  label: const Text('Same as filters'),
                  selected: configuration.comparison == null,
                  onSelected: (_) =>
                      _set(configuration.copyWith(comparison: null)),
                ),
                for (final period in ComparisonPeriod.values)
                  ChoiceChip(
                    label: Text(period.label),
                    selected: configuration.comparison == period,
                    onSelected: (_) =>
                        _set(configuration.copyWith(comparison: period)),
                  ),
              ]),
            if (chart.hasSorting)
              section('Sort by', [
                for (final sorting in ChartSorting.values)
                  ChoiceChip(
                    label: Text(sorting.label),
                    selected: configuration.sorting == sorting,
                    onSelected: (_) =>
                        _set(configuration.copyWith(sorting: sorting)),
                  ),
              ]),
            if (chart.hasCumulative)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Cumulative'),
                subtitle: const Text('Each interval shows the total so far'),
                value: configuration.cumulative,
                onChanged: (value) =>
                    _set(configuration.copyWith(cumulative: value)),
              ),
            const SizedBox(height: 4),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(configuration),
              child: const Text('Done'),
            ),
            TextButton(
              onPressed: configuration == chart.defaults
                  ? null
                  : () => _set(chart.defaults),
              child: const Text('Reset to default'),
            ),
          ],
        ),
      ),
    );
  }
}
