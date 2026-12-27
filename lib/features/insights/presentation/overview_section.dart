import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../core/money.dart';
import '../../../shared/widgets/components.dart';
import '../../../shared/widgets/visuals.dart';
import '../domain/analytics_models.dart';
import '../domain/insight_view.dart';
import 'chart_settings.dart';
import 'charts.dart';
import 'contribution_list.dart';
import 'insight_formats.dart';
import 'insights_cubit.dart';
import 'insights_screen.dart';
import 'insights_widgets.dart';
import 'spending_charts.dart';

/// Overall spending: the summary figures, the trend, what it was spent on
/// and, below, merchants, investing and the rule-based insight cards.
class OverviewSection extends StatelessWidget {
  const OverviewSection({super.key, required this.data});

  final InsightsData data;

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<InsightsCubit>();
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final overview = data.overview;
    final summary = overview.summary;
    final timeline = data.overviewTimeline;
    final inspection = data.inspection;
    final currency = data.currency;
    String money(int minor, {bool signed = false}) =>
        Money.format(minor, currency, signed: signed);

    final top = summary.highestSpendingCategory;
    final unclassified = overview.unclassified;
    final compared = summary.comparedWith;
    final selected = inspection == null
        ? null
        : timeline.points.indexWhere(
            (point) => point.period == inspection.period,
          );

    final composition = DashboardPanel(
      InsightPanel(
        title: 'Where it went',
        subtitle: unclassified == null
            ? null
            : 'Includes ${money(unclassified.amount)} without a '
                  'category',
        action: ChartSettingsButton(
          chart: InsightChart.overviewComposition,
          range: data.range,
        ),
        child: CompositionChart(
          entries: data.overviewComposition,
          type: data.view.chart(InsightChart.overviewComposition).type,
          currency: currency,
          total: summary.netExpense,
          description: 'Spending by category',
          onOpen: cubit.selectCategory,
        ),
      ),
    );
    final inspected = inspection == null
        ? null
        : DashboardPanel.wide(
            InsightPanel(
              title: InsightFormats.intervalTitle(
                inspection.period,
                timeline.interval,
              ),
              subtitle:
                  '${money(inspection.netExpense)} · '
                  '${InsightFormats.transactions(inspection.transactionCount)}',
              action: IconButton(
                tooltip: 'Close this interval',
                icon: const Icon(Icons.close),
                onPressed: () => cubit.inspectPeriod(null),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _ranking(
                    inspection.categoryBreakdown.take(5),
                    money,
                    cubit.selectCategory,
                  ),
                  const SizedBox(height: 12),
                  ContributionList(
                    key: ValueKey(inspection.period),
                    slices: inspection.contributions,
                    currency: currency,
                    merchantNames: data.merchantNames,
                    instruments: data.instruments,
                  ),
                ],
              ),
            ),
          );
    return LayoutBuilder(
      builder: (context, constraints) {
        // In one column, what an interval is made of follows its chart at
        // once.
        final single = DashboardGrid.columnsFor(constraints.maxWidth - 32) == 1;
        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 96),
          children: [
            if (!data.hasSpending)
              const EmptyState(
                icon: Icons.insights_rounded,
                title: 'Nothing to analyse yet',
                message:
                    'Spending shows up here once it has a category. Give the '
                    'transactions in Review a category, or add an expense.',
              )
            else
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
                              : InsightFormats.transactions(
                                  summary.transactionCount,
                                ),
                        ),
                        InsightStat(
                          'Monthly average',
                          InsightFormats.whole(
                            summary.monthlyAverage,
                            currency,
                          ),
                          hint: 'per month',
                        ),
                        InsightStat(
                          'Top category',
                          top?.categoryName ?? '—',
                          hint: top == null
                              ? null
                              : '${money(top.amount)} · '
                                    '${InsightFormats.share(top.percentage)}',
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
                      ],
                    ),
                  ),
                  DashboardPanel.lead(
                    InsightPanel(
                      title: 'Spending over time',
                      action: ChartSettingsButton(
                        chart: InsightChart.overviewTrend,
                        range: data.range,
                      ),
                      child: TimelineChart(
                        description: 'Spending over time',
                        interval: timeline.interval,
                        points: timeline.points,
                        comparisonPoints: timeline.comparisonPoints,
                        comparisonLabel: timeline.comparisonRange == null
                            ? ''
                            : InsightFormats.range(timeline.comparisonRange!),
                        seriesLabel: InsightFormats.range(timeline.range),
                        configuration: data.view.chart(
                          InsightChart.overviewTrend,
                        ),
                        currency: currency,
                        selectedIndex: selected == null || selected < 0
                            ? null
                            : selected,
                        onSelected: (index) {
                          final period = timeline.points[index].period;
                          cubit.inspectPeriod(
                            period == inspection?.period ? null : period,
                          );
                        },
                      ),
                    ),
                  ),
                  if (single) ?inspected,
                  composition,
                  if (!single) ?inspected,
                  DashboardPanel(
                    InsightPanel(
                      title: 'Top categories',
                      action: TextButton(
                        onPressed: () =>
                            cubit.selectSection(InsightsSection.categories),
                        child: const Text('All'),
                      ),
                      child: overview.categoryBreakdown.isEmpty
                          ? const PanelEmpty('Nothing was spent in this range.')
                          : _ranking(
                              overview.categoryBreakdown.take(5),
                              money,
                              cubit.selectCategory,
                            ),
                    ),
                  ),
                  if (overview.topMerchants.isNotEmpty)
                    DashboardPanel(
                      InsightPanel(
                        title: 'Top merchants',
                        child: Column(
                          children: [
                            for (final merchant in overview.topMerchants)
                              DetailRow(merchant.name, money(merchant.amount)),
                          ],
                        ),
                      ),
                    ),
                  if (!overview.investing.isEmpty)
                    DashboardPanel(
                      InsightPanel(
                        title: 'Investing',
                        subtitle: 'Not spending; shown for the same range',
                        child: Row(
                          children: [
                            Expanded(
                              child: StatTile(
                                label: 'Invested',
                                value: money(overview.investing.invested),
                              ),
                            ),
                            Expanded(
                              child: StatTile(
                                label: 'Realised returns',
                                value: money(
                                  overview.investing.realisedReturns,
                                  signed: true,
                                ),
                                color: Visuals.gain(
                                  overview.investing.realisedReturns,
                                  scheme,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            const SectionHeader('Insights'),
            if (data.insights.isEmpty)
              Text(
                'Insights appear once there are at least two complete months '
                'to compare. Each one shows the calculation behind it.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              )
            else
              DashboardGrid(
                panels: [
                  for (final insight in data.insights)
                    DashboardPanel(InsightCard(insight: insight)),
                ],
              ),
          ],
        );
      },
    );
  }

  /// A ranked list of categories with name, amount and share. Tapping one
  /// opens it in Categories.
  static Widget _ranking(
    Iterable<CategoryBreakdown> breakdown,
    String Function(int minor) money,
    ValueChanged<String> onOpen,
  ) => RankedBars(
    onTap: onOpen,
    bars: [
      for (final entry in breakdown)
        RankedBar(
          id: entry.categoryId,
          label: entry.categoryName,
          icon: Visuals.category(entry.categoryId).icon,
          color: Visuals.category(entry.categoryId).color,
          value:
              '${money(entry.amount)} · '
              '${InsightFormats.share(entry.percentage)}',
          fraction: entry.percentage / 100,
        ),
    ],
  );
}
