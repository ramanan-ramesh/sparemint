import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../core/money.dart';
import '../../../shared/widgets/components.dart';
import '../../ingestion/domain/categories.dart';
import '../domain/analytics_filter.dart';
import '../domain/analytics_models.dart';
import '../domain/insight_view.dart';
import 'chart_settings.dart';
import 'contribution_list.dart';
import 'insight_formats.dart';
import 'insights_cubit.dart';
import 'insights_widgets.dart';
import 'spending_charts.dart';

/// Tags: every tag as a card, and one tag in detail with its own category
/// composition and course over time. A tag is its own context: what it
/// shows never mixes with the untagged figures of the other sections.
class TagsSection extends StatelessWidget {
  const TagsSection({super.key, required this.data});

  final InsightsData data;

  @override
  Widget build(BuildContext context) {
    final detail = data.tagDetail;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 96),
      children: [
        if (detail == null)
          _TagList(data: data)
        else
          _TagDetail(key: ValueKey(detail.tagId), data: data, detail: detail),
      ],
    );
  }
}

class _TagList extends StatefulWidget {
  const _TagList({required this.data});

  final InsightsData data;

  @override
  State<_TagList> createState() => _TagListState();
}

class _TagListState extends State<_TagList> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final cubit = context.read<InsightsCubit>();
    final data = widget.data;
    final currency = data.currency;
    String money(int minor) => Money.format(minor, currency);

    if (data.tags.isEmpty) {
      return const EmptyState(
        icon: Icons.sell_outlined,
        title: 'No tags yet',
        message:
            'Add a tag, such as a trip, to an expense when you categorise '
            'it in Review. Its spending is then analysed here on its own and '
            'left out of the general category trends.',
      );
    }
    final query = _query.trim().toLowerCase();
    final tags = [
      for (final tag in data.tags)
        if (query.isEmpty || tag.tagName.toLowerCase().contains(query)) tag,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: TextField(
                onChanged: (value) => setState(() => _query = value),
                decoration: const InputDecoration(
                  isDense: true,
                  hintText: 'Search tags',
                  prefixIcon: Icon(Icons.search),
                ),
              ),
            ),
            const SizedBox(width: 8),
            PopupMenuButton<TagSort>(
              tooltip: 'Sort tags',
              initialValue: data.tagSort,
              onSelected: cubit.setTagSort,
              itemBuilder: (context) => [
                for (final sort in TagSort.values)
                  PopupMenuItem(value: sort, child: Text(sort.label)),
              ],
              child: Chip(
                avatar: const Icon(Icons.sort),
                label: Text(data.tagSort.label),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (tags.isEmpty)
          const PanelEmpty('No tag matches.', icon: Icons.search_off)
        else
          DashboardGrid(
            panels: [
              for (final tag in tags)
                DashboardPanel(
                  AppCard(
                    onTap: () => cubit.selectTag(tag.tagId),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              Icons.sell_rounded,
                              size: 20,
                              color: theme.colorScheme.primary,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                tag.tagName,
                                style: theme.textTheme.titleMedium,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            Icon(Icons.chevron_right_rounded, color: muted),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Text(
                          money(tag.totalExpense),
                          style: theme.textTheme.headlineSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Text(
                          [
                            InsightFormats.transactions(tag.transactionCount),
                            if (tag.topCategory != null)
                              'mostly ${tag.topCategory!.categoryName}',
                          ].join(' · '),
                          style: theme.textTheme.bodyMedium,
                        ),
                        Text(
                          tag.startDate == null
                              ? 'Nothing in this range'
                              : InsightFormats.range(
                                  DateRange(tag.startDate!, tag.endDate!),
                                ),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: muted,
                          ),
                        ),
                        if (tag.outsideRange != 0)
                          Text(
                            '${money(tag.outsideRange)} more outside this '
                            'range',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: muted,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
      ],
    );
  }
}

class _TagDetail extends StatefulWidget {
  const _TagDetail({super.key, required this.data, required this.detail});

  final InsightsData data;
  final TagAnalytics detail;

  @override
  State<_TagDetail> createState() => _TagDetailState();
}

class _TagDetailState extends State<_TagDetail> {
  /// The interval of the timeline whose transactions are listed.
  DateRange? _period;

  /// The category of the composition whose transactions are listed.
  String? _categoryId;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cubit = context.read<InsightsCubit>();
    final data = widget.data;
    final detail = widget.detail;
    final currency = data.currency;
    String money(int minor) => Money.format(minor, currency);

    final summary = data.tags
        .where((tag) => tag.tagId == detail.tagId)
        .firstOrNull;
    final name = summary?.tagName ?? detail.tagName;
    final timeline = detail.spendingTimeline;
    final configuration = data.view.chart(InsightChart.tagTimeline);
    final points = configuration.cumulative
        ? detail.cumulativeTimeline
        : timeline.points;
    final period = _period;
    final selected = period == null
        ? -1
        : timeline.points.indexWhere((point) => point.period == period);
    final categoryId =
        detail.categoryBreakdown.any((entry) => entry.categoryId == _categoryId)
        ? _categoryId
        : null;
    final outside = summary?.outsideRange ?? 0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            IconButton(
              tooltip: 'All tags',
              icon: const Icon(Icons.arrow_back),
              onPressed: () => cubit.selectTag(null),
            ),
            Icon(Icons.sell_rounded, color: theme.colorScheme.primary),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                name,
                style: theme.textTheme.titleLarge,
                overflow: TextOverflow.ellipsis,
              ),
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
                    money(detail.totalExpense),
                    hint: detail.totalRefund > 0
                        ? 'after ${money(detail.totalRefund)} refunds'
                        : null,
                  ),
                  InsightStat(
                    'Transactions',
                    detail.transactionCount.toString(),
                  ),
                  InsightStat(
                    'Avg. transaction',
                    InsightFormats.whole(
                      detail.averageTransactionAmount,
                      currency,
                    ),
                  ),
                  InsightStat(
                    'First transaction',
                    detail.startDate == null
                        ? '—'
                        : InsightFormats.day(detail.startDate!),
                  ),
                  InsightStat(
                    'Last transaction',
                    detail.endDate == null
                        ? '—'
                        : InsightFormats.day(detail.endDate!),
                  ),
                ],
              ),
            ),
            if (outside != 0)
              DashboardPanel.wide(
                AppCard(
                  color: theme.colorScheme.secondaryContainer,
                  padding: const EdgeInsets.fromLTRB(16, 4, 8, 4),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${money(outside)} more under this tag lies outside '
                          '${InsightFormats.range(data.range)}.',
                        ),
                      ),
                      TextButton(
                        onPressed: () => cubit.setFilter(
                          data.view.filter.withRange(DateRangeType.allTime),
                        ),
                        child: const Text('Show all time'),
                      ),
                    ],
                  ),
                ),
              ),
            DashboardPanel(
              InsightPanel(
                title: 'Categories of $name',
                subtitle: 'Tap a category to list its transactions',
                action: ChartSettingsButton(
                  chart: InsightChart.tagComposition,
                  range: data.range,
                ),
                child: CompositionChart(
                  entries: data.tagComposition,
                  type: data.view.chart(InsightChart.tagComposition).type,
                  currency: currency,
                  total: detail.totalExpense,
                  description: 'Spending of $name by category',
                  selectedId: categoryId,
                  onOpen: (id) => setState(
                    () => _categoryId = id == _categoryId ? null : id,
                  ),
                ),
              ),
            ),
            DashboardPanel.lead(
              InsightPanel(
                title: configuration.cumulative
                    ? 'Spent so far'
                    : 'Spending over time',
                action: ChartSettingsButton(
                  chart: InsightChart.tagTimeline,
                  range: timeline.range,
                ),
                child: TimelineChart(
                  description: 'Spending of $name over time',
                  interval: timeline.interval,
                  points: points,
                  configuration: configuration,
                  currency: currency,
                  selectedIndex: selected < 0 ? null : selected,
                  onSelected: (index) => setState(() {
                    final tapped = timeline.points[index].period;
                    _period = tapped == _period ? null : tapped;
                  }),
                ),
              ),
            ),
            DashboardPanel.wide(
              InsightPanel(
                title: 'Transactions',
                subtitle: 'Tap one to change its category or tags',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (categoryId != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                '${Categories.label(categoryId)} within '
                                '$name. Its figures outside this tag are in '
                                'Categories.',
                                style: theme.textTheme.bodySmall,
                              ),
                            ),
                            TextButton(
                              onPressed: () => cubit.selectCategory(categoryId),
                              child: const Text('Open in Categories'),
                            ),
                          ],
                        ),
                      ),
                    ContributionList(
                      slices: detail.contributions,
                      currency: currency,
                      merchantNames: data.merchantNames,
                      instruments: data.instruments,
                      period: selected < 0 ? null : period,
                      periodLabel: selected < 0 || period == null
                          ? null
                          : InsightFormats.intervalTitle(
                              period,
                              timeline.interval,
                            ),
                      onClearPeriod: () => setState(() => _period = null),
                      categoryId: categoryId,
                      onClearCategory: () => setState(() => _categoryId = null),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
