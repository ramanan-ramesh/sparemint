import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../core/money.dart';
import '../../../shared/widgets/components.dart';
import '../../../shared/widgets/visuals.dart';
import '../../ingestion/domain/categories.dart';
import '../domain/analytics_filter.dart';
import '../domain/analytics_models.dart';
import '../domain/insight_view.dart';
import 'chart_settings.dart';
import 'charts.dart';
import 'contribution_list.dart';
import 'insight_formats.dart';
import 'insights_cubit.dart';
import 'insights_widgets.dart';
import 'spending_charts.dart';

/// Categories: a searchable list to choose from, one category in detail,
/// and several categories side by side. On a wide screen the list stays
/// next to the detail; on a phone the detail takes its place.
class CategoriesSection extends StatelessWidget {
  const CategoriesSection({super.key, required this.data});

  /// From this width the list and the detail are shown side by side.
  static const double _splitWidth = 760;

  final InsightsData data;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final cubit = context.read<InsightsCubit>();
      final detail = data.categoryDetail;
      const padding = EdgeInsets.fromLTRB(16, 4, 16, 96);
      final selector = CategorySelector(
        categories: data.categories,
        currency: data.currency,
        selectedId: data.view.selectedCategoryId,
        onSelected: cubit.selectCategory,
      );
      if (constraints.maxWidth >= _splitWidth) {
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 300,
              child: ListView(
                padding: padding.copyWith(right: 0),
                children: [AppCard(child: selector)],
              ),
            ),
            Expanded(
              child: ListView(
                padding: padding,
                children: [
                  if (detail == null)
                    _Comparison(data: data)
                  else
                    _CategoryDetail(data: data, detail: detail, split: true),
                ],
              ),
            ),
          ],
        );
      }
      return ListView(
        padding: padding,
        children: detail == null
            ? [
                AppCard(child: selector),
                const SizedBox(height: 12),
                _Comparison(data: data),
              ]
            : [_CategoryDetail(data: data, detail: detail, split: false)],
      );
    },
  );
}

/// Every category with its icon, name and what was spent on it, found by
/// typing. The selected one is marked. Categories without spending in the
/// range are folded away until they are asked for or searched.
class CategorySelector extends StatefulWidget {
  const CategorySelector({
    super.key,
    required this.categories,
    required this.currency,
    required this.onSelected,
    this.selectedId,
  });

  final List<CategoryBreakdown> categories;
  final String currency;
  final String? selectedId;
  final ValueChanged<String> onSelected;

  @override
  State<CategorySelector> createState() => _CategorySelectorState();
}

class _CategorySelectorState extends State<CategorySelector> {
  String _query = '';
  bool _showUnused = false;

  Widget _tile(BuildContext context, CategoryBreakdown category) {
    final scheme = Theme.of(context).colorScheme;
    final visual = Visuals.category(category.categoryId);
    final selected = category.categoryId == widget.selectedId;
    return ListTile(
      dense: true,
      selected: selected,
      selectedTileColor: scheme.secondaryContainer.withValues(alpha: 0.6),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      contentPadding: const EdgeInsets.symmetric(horizontal: 8),
      leading: Icon(visual.icon, color: visual.color),
      title: Text(category.categoryName, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        category.amount == 0
            ? 'Nothing in this range'
            : '${Money.format(category.amount, widget.currency)} · '
                  '${InsightFormats.share(category.percentage)}',
      ),
      trailing: selected
          ? Icon(Icons.check_circle, color: scheme.primary)
          : null,
      onTap: () => widget.onSelected(category.categoryId),
    );
  }

  @override
  Widget build(BuildContext context) {
    final query = _query.trim().toLowerCase();
    final unused = widget.categories
        .where(
          (category) =>
              category.amount == 0 && category.categoryId != widget.selectedId,
        )
        .length;
    final matches = [
      for (final category in widget.categories)
        if (query.isEmpty
            ? _showUnused ||
                  category.amount != 0 ||
                  category.categoryId == widget.selectedId
            : category.categoryName.toLowerCase().contains(query))
          category,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          onChanged: (value) => setState(() => _query = value),
          decoration: const InputDecoration(
            isDense: true,
            hintText: 'Search categories',
            prefixIcon: Icon(Icons.search),
          ),
        ),
        const SizedBox(height: 8),
        if (matches.isEmpty)
          PanelEmpty(
            query.isEmpty
                ? 'Nothing was spent in this range.'
                : 'No category matches.',
            icon: Icons.search_off,
          )
        else
          for (final category in matches) _tile(context, category),
        if (query.isEmpty && unused > 0)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: () => setState(() => _showUnused = !_showUnused),
              child: Text(
                _showUnused
                    ? 'Hide categories without spending'
                    : 'Show $unused without spending',
              ),
            ),
          ),
      ],
    );
  }
}

class _CategoryDetail extends StatefulWidget {
  const _CategoryDetail({
    required this.data,
    required this.detail,
    required this.split,
  });

  final InsightsData data;
  final CategoryAnalytics detail;

  /// The list of categories is shown next to the detail.
  final bool split;

  @override
  State<_CategoryDetail> createState() => _CategoryDetailState();
}

class _CategoryDetailState extends State<_CategoryDetail> {
  /// The interval of the trend whose transactions are listed.
  DateRange? _period;

  @override
  void didUpdateWidget(_CategoryDetail oldWidget) {
    super.didUpdateWidget(oldWidget);
    final period = _period;
    if (period != null &&
        !widget.detail.timeline.points.any((point) => point.period == period)) {
      _period = null;
    }
  }

  Future<void> _change(BuildContext context) async {
    final cubit = context.read<InsightsCubit>();
    final data = widget.data;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      constraints: const BoxConstraints(maxWidth: 560),
      builder: (context) => Padding(
        padding: EdgeInsets.fromLTRB(
          20,
          0,
          20,
          MediaQuery.viewInsetsOf(context).bottom + 20,
        ),
        child: SingleChildScrollView(
          child: CategorySelector(
            categories: data.categories,
            currency: data.currency,
            selectedId: data.view.selectedCategoryId,
            onSelected: (id) {
              cubit.selectCategory(id);
              Navigator.of(context).pop();
            },
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cubit = context.read<InsightsCubit>();
    final data = widget.data;
    final detail = widget.detail;
    final summary = detail.summary;
    final timeline = detail.timeline;
    final currency = data.currency;
    final visual = Visuals.category(detail.categoryId);
    String money(int minor) => Money.format(minor, currency);

    final highest = timeline.highest;
    final trend = detail.trendPerInterval;
    final compared = summary.comparedWith;
    final period = _period;
    final selected = period == null
        ? -1
        : timeline.points.indexWhere((point) => point.period == period);
    final each = InsightFormats.unit(timeline.interval);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            IconButton(
              tooltip: widget.split ? 'Compare categories' : 'All categories',
              icon: const Icon(Icons.arrow_back),
              onPressed: () => cubit.selectCategory(null),
            ),
            Icon(visual.icon, color: visual.color),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                detail.categoryName,
                style: theme.textTheme.titleLarge,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (!widget.split)
              TextButton(
                onPressed: () => _change(context),
                child: const Text('Change'),
              ),
          ],
        ),
        const SizedBox(height: 8),
        DashboardGrid(
          panels: [
            DashboardPanel.wide(
              StatGrid(
                stats: [
                  InsightStat(
                    'Total spent',
                    money(summary.netExpense),
                    hint: summary.totalRefund > 0
                        ? 'after ${money(summary.totalRefund)} refunds'
                        : null,
                  ),
                  InsightStat(
                    'Monthly average',
                    InsightFormats.whole(summary.monthlyAverage, currency),
                    hint: 'per month',
                  ),
                  InsightStat(
                    'Highest',
                    highest == null ? '—' : money(highest.amount),
                    hint: highest == null
                        ? null
                        : InsightFormats.intervalTitle(
                            highest.period,
                            timeline.interval,
                          ),
                  ),
                  InsightStat(
                    'Change',
                    InsightFormats.change(summary.percentageChange),
                    hint: compared == null
                        ? null
                        : 'vs ${money(summary.previousPeriodExpense ?? 0)}',
                    tooltip: compared == null
                        ? null
                        : 'Compared with ${InsightFormats.range(compared)}',
                  ),
                  InsightStat(
                    'Transactions',
                    summary.transactionCount.toString(),
                    hint:
                        '${detail.transactionsPerMonth.toStringAsFixed(1)} '
                        'per month',
                  ),
                  InsightStat(
                    'Avg. transaction',
                    InsightFormats.whole(summary.averageTransaction, currency),
                  ),
                  InsightStat(
                    'Direction',
                    trend == null
                        ? '—'
                        : InsightFormats.whole(trend, currency, signed: true),
                    hint: trend == null ? 'needs 3 ${each}s' : 'per $each',
                    tooltip:
                        'Slope of the straight line that fits the figures of '
                        'every $each best: the average change from one $each '
                        'to the next.',
                  ),
                ],
              ),
            ),
            DashboardPanel.lead(
              InsightPanel(
                title: 'Trend',
                action: ChartSettingsButton(
                  chart: InsightChart.categoryTrend,
                  range: data.range,
                ),
                child: TimelineChart(
                  description: '${detail.categoryName} over time',
                  interval: timeline.interval,
                  points: timeline.points,
                  comparisonPoints: timeline.comparisonPoints,
                  comparisonLabel: timeline.comparisonRange == null
                      ? ''
                      : InsightFormats.range(timeline.comparisonRange!),
                  seriesLabel: InsightFormats.range(timeline.range),
                  configuration: data.view.chart(InsightChart.categoryTrend),
                  currency: currency,
                  selectedIndex: selected < 0 ? null : selected,
                  onSelected: (index) => setState(() {
                    final tapped = timeline.points[index].period;
                    _period = tapped == _period ? null : tapped;
                  }),
                ),
              ),
            ),
            DashboardPanel(
              InsightPanel(
                title: 'Period comparison',
                child: Column(
                  children: [
                    for (final comparison in detail.periodComparisons)
                      _PeriodComparisonRow(
                        comparison: comparison,
                        currency: currency,
                      ),
                  ],
                ),
              ),
            ),
            DashboardPanel.wide(
              InsightPanel(
                title: 'Transactions',
                subtitle: 'Tap one to change its category or tags',
                child: ContributionList(
                  key: ValueKey(detail.categoryId),
                  slices: detail.contributions,
                  currency: currency,
                  merchantNames: data.merchantNames,
                  instruments: data.instruments,
                  period: selected < 0 ? null : period,
                  periodLabel: selected < 0 || period == null
                      ? null
                      : InsightFormats.intervalTitle(period, timeline.interval),
                  onClearPeriod: () => setState(() => _period = null),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _PeriodComparisonRow extends StatelessWidget {
  const _PeriodComparisonRow({
    required this.comparison,
    required this.currency,
  });

  final PeriodComparison comparison;
  final String currency;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    Widget side(String label, DateRange range, int amount) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: muted, maxLines: 1, overflow: TextOverflow.ellipsis),
        Text(Money.format(amount, currency), style: theme.textTheme.titleSmall),
        Text(
          InsightFormats.range(range),
          style: muted,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ],
    );
    final current = side(
      comparison.kind.currentLabel,
      comparison.current,
      comparison.currentAmount,
    );
    final previous = side(
      comparison.kind.previousLabel,
      comparison.previous,
      comparison.previousAmount,
    );
    final change = Text(
      InsightFormats.change(comparison.percentageChange),
      textAlign: TextAlign.end,
      style: theme.textTheme.titleSmall,
    );
    return MergeSemantics(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        // Side by side where both periods fit, otherwise one under the other
        // so that no date is cut off.
        child: LayoutBuilder(
          builder: (context, constraints) => constraints.maxWidth >= 380
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: current),
                    const SizedBox(width: 8),
                    Expanded(child: previous),
                    const SizedBox(width: 8),
                    SizedBox(width: 56, child: change),
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: current),
                        const SizedBox(width: 8),
                        change,
                      ],
                    ),
                    const SizedBox(height: 4),
                    previous,
                  ],
                ),
        ),
      ),
    );
  }
}

/// Several categories over the same intervals: lines, stacked or grouped
/// columns, and the amounts ranked. At most
/// [CategoryComparison.maxCategories] at a time keep the chart readable.
class _Comparison extends StatefulWidget {
  const _Comparison({required this.data});

  final InsightsData data;

  @override
  State<_Comparison> createState() => _ComparisonState();
}

class _ComparisonState extends State<_Comparison> {
  int? _selected;

  Future<void> _choose(BuildContext context) async {
    final cubit = context.read<InsightsCubit>();
    final data = widget.data;
    final chosen = await showDialog<List<String>>(
      context: context,
      builder: (context) => _ComparisonPicker(
        categories: data.categories,
        initial: [
          for (final series in data.categoryComparison.series)
            series.categoryId,
        ],
      ),
    );
    if (chosen != null) cubit.setComparedCategories(chosen);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cubit = context.read<InsightsCubit>();
    final data = widget.data;
    final comparison = data.categoryComparison;
    final configuration = data.view.chart(InsightChart.categoryComparison);
    final metric = configuration.metric;
    final currency = data.currency;
    String money(int minor) => Money.format(minor, currency);

    final spansYears = InsightFormats.spansYears(comparison.range);
    final series = [
      for (final item in comparison.series)
        ChartSeries(
          label: item.categoryName,
          color: Visuals.category(item.categoryId).color,
          values: [for (final point in item.points) point.valueOf(metric)],
        ),
    ];
    final ranked = comparison.ranked;
    final peak = ranked.isEmpty ? 0 : ranked.first.amount;
    final selected = _selected != null && _selected! < comparison.periods.length
        ? _selected
        : null;
    final empty = comparison.series.every(
      (item) => item.amount == 0 && item.transactionCount == 0,
    );

    return InsightPanel(
      title: 'Compare categories',
      subtitle: InsightFormats.range(comparison.range),
      action: ChartSettingsButton(
        chart: InsightChart.categoryComparison,
        range: data.range,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final item in comparison.series)
                InputChip(
                  avatar: Icon(
                    Visuals.category(item.categoryId).icon,
                    color: Visuals.category(item.categoryId).color,
                  ),
                  label: Text(item.categoryName),
                  deleteButtonTooltipMessage:
                      'Remove ${item.categoryName} from the comparison',
                  onDeleted: comparison.series.length <= 1
                      ? null
                      : () => cubit.setComparedCategories([
                          for (final other in comparison.series)
                            if (other.categoryId != item.categoryId)
                              other.categoryId,
                        ]),
                  onPressed: () => cubit.selectCategory(item.categoryId),
                ),
              ActionChip(
                avatar: const Icon(Icons.compare_arrows),
                label: const Text('Choose categories'),
                onPressed: () => _choose(context),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (comparison.series.isEmpty || empty)
            const PanelEmpty('Nothing was spent in this range.')
          else ...[
            if (selected != null)
              Semantics(
                liveRegion: true,
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    '${InsightFormats.intervalTitle(comparison.periods[selected], comparison.interval)}: '
                    '${[for (final item in comparison.series) '${item.categoryName} ${InsightFormats.metricValue(item.points[selected], metric, money)}'].join(' · ')}',
                    style: theme.textTheme.bodyMedium,
                  ),
                ),
              ),
            SeriesChart(
              kind: switch (configuration.type) {
                ChartType.stackedBar => SeriesChartKind.stacked,
                ChartType.column => SeriesChartKind.column,
                _ => SeriesChartKind.line,
              },
              labels: [
                for (final period in comparison.periods)
                  InsightFormats.intervalLabel(
                    period,
                    comparison.interval,
                    spansYears: spansYears,
                  ),
              ],
              series: series,
              selectedIndex: selected,
              onSelected: (index) =>
                  setState(() => _selected = index == _selected ? null : index),
              wholeNumbers: metric == ChartMetric.count,
              formatValue: (value) => metric == ChartMetric.count
                  ? value.toString()
                  : Money.formatCompact(value, currency),
              semanticLabel:
                  'Categories compared, '
                  '${comparison.interval.label.toLowerCase()}. '
                  '${[for (final item in comparison.series) '${item.categoryName}: ${money(item.amount)}'].join('; ')}',
            ),
            const SizedBox(height: 8),
            ChartLegend(series: series),
            const SizedBox(height: 12),
            RankedBars(
              onTap: cubit.selectCategory,
              bars: [
                for (final item in ranked)
                  RankedBar(
                    id: item.categoryId,
                    label: item.categoryName,
                    icon: Visuals.category(item.categoryId).icon,
                    color: Visuals.category(item.categoryId).color,
                    value: money(item.amount),
                    hint: InsightFormats.transactions(item.transactionCount),
                    fraction: peak <= 0 ? 0 : item.amount / peak,
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _ComparisonPicker extends StatefulWidget {
  const _ComparisonPicker({required this.categories, required this.initial});

  final List<CategoryBreakdown> categories;
  final List<String> initial;

  @override
  State<_ComparisonPicker> createState() => _ComparisonPickerState();
}

class _ComparisonPickerState extends State<_ComparisonPicker> {
  late final List<String> _chosen = [...widget.initial];

  @override
  Widget build(BuildContext context) {
    final full = _chosen.length >= CategoryComparison.maxCategories;
    return AlertDialog(
      title: const Text('Compare categories'),
      contentPadding: const EdgeInsets.fromLTRB(8, 12, 8, 0),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text(
                'Choose up to ${CategoryComparison.maxCategories}. More would '
                'make the chart hard to read.',
              ),
            ),
            const SizedBox(height: 8),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final category in widget.categories)
                    CheckboxListTile(
                      dense: true,
                      secondary: Icon(
                        Visuals.category(category.categoryId).icon,
                        color: Visuals.category(category.categoryId).color,
                      ),
                      title: Text(Categories.label(category.categoryId)),
                      value: _chosen.contains(category.categoryId),
                      onChanged: full && !_chosen.contains(category.categoryId)
                          ? null
                          : (on) => setState(
                              () => on == true
                                  ? _chosen.add(category.categoryId)
                                  : _chosen.remove(category.categoryId),
                            ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _chosen.isEmpty
              ? null
              : () => Navigator.of(context).pop(_chosen),
          child: const Text('Compare'),
        ),
      ],
    );
  }
}
