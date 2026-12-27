import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../shared/widgets/visuals.dart';
import '../../ingestion/domain/categories.dart';
import '../domain/analytics_filter.dart';
import '../domain/analytics_periods.dart';
import '../domain/insight_view.dart';
import 'insight_formats.dart';
import 'insights_cubit.dart';

/// Asks for the first and last day of a range that then stays fixed.
Future<AnalyticsFilter?> pickCustomRange(
  BuildContext context,
  AnalyticsFilter filter,
  InsightsData data,
) async {
  final today = data.allTime.end;
  final current = filter.resolveRange(today, earliest: data.allTime.start);
  // The picker must be able to show the range it starts from.
  final first = DateTime.utc(today.year - 20);
  final last = DateTime.utc(today.year + 1, 12, 31);
  final picked = await showDateRangePicker(
    context: context,
    firstDate: current.start.isBefore(first) ? current.start : first,
    lastDate: current.end.isAfter(last) ? current.end : last,
    initialDateRange: DateTimeRange(start: current.start, end: current.end),
    helpText: 'Custom range',
  );
  return picked == null
      ? null
      : filter.withRange(
          DateRangeType.custom,
          start: DateRange.dayOf(picked.start),
          end: DateRange.dayOf(picked.end),
        );
}

/// The filters shared by Overview, Categories and Tags: period, interval,
/// scope, comparison, categories, tags, accounts and currency. It edits
/// [filter] and reports every change; a bottom sheet and the side panel of
/// wide screens both show it.
class InsightsFilterEditor extends StatelessWidget {
  const InsightsFilterEditor({
    super.key,
    required this.filter,
    required this.data,
    required this.onChanged,
  });

  final AnalyticsFilter filter;

  /// What can be chosen from: tags, accounts, currencies.
  final InsightsData data;
  final ValueChanged<AnalyticsFilter> onChanged;

  static Set<String> _toggled(Set<String> ids, String id, bool on) => {
    for (final existing in ids)
      if (existing != id) existing,
    if (on) id,
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final range = filter.resolveRange(
      data.allTime.end,
      earliest: data.allTime.start,
    );
    final intervals = AnalyticsPeriods.allowedIntervals(range);
    final custom = filter.dateRangeType == DateRangeType.custom;
    final categories = [
      ...Categories.all,
      if (data.overview.unclassified != null ||
          filter.categoryIds.contains(Categories.unclassified))
        const SpendingCategory(Categories.unclassified, 'Unclassified'),
    ];

    Widget section(String title, List<Widget> chips, {String? note}) => Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: theme.textTheme.titleSmall),
          const SizedBox(height: 6),
          Wrap(spacing: 8, runSpacing: 4, children: chips),
          if (note != null) ...[
            const SizedBox(height: 4),
            Text(note, style: muted),
          ],
        ],
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        section('Date range', [
          for (final type in DateRangeType.values)
            if (type.isRolling)
              ChoiceChip(
                label: Text(type.label),
                selected: filter.dateRangeType == type,
                onSelected: (_) => onChanged(filter.withRange(type)),
              ),
          ChoiceChip(
            avatar: custom ? null : const Icon(Icons.date_range_outlined),
            label: Text(
              custom ? InsightFormats.range(range) : DateRangeType.custom.label,
            ),
            selected: custom,
            onSelected: (_) async {
              final picked = await pickCustomRange(context, filter, data);
              if (picked != null) onChanged(picked);
            },
          ),
        ], note: InsightFormats.range(range)),
        section('Interval', [
          ChoiceChip(
            label: const Text('Automatic'),
            selected:
                filter.aggregationInterval == null ||
                !intervals.contains(filter.aggregationInterval),
            onSelected: (_) =>
                onChanged(filter.copyWith(aggregationInterval: null)),
          ),
          for (final interval in intervals)
            ChoiceChip(
              label: Text(interval.label),
              selected: filter.aggregationInterval == interval,
              onSelected: (_) =>
                  onChanged(filter.copyWith(aggregationInterval: interval)),
            ),
        ]),
        section(
          'Scope',
          [
            for (final scope in TransactionScope.values)
              ChoiceChip(
                label: Text(scope.label),
                selected:
                    filter.tagIds.isEmpty && filter.transactionScope == scope,
                onSelected: filter.tagIds.isNotEmpty
                    ? null
                    : (_) =>
                          onChanged(filter.copyWith(transactionScope: scope)),
              ),
          ],
          note: filter.tagIds.isNotEmpty
              ? 'Limited to the selected tags.'
              : 'Tagged spending, such as a trip, is analysed under Tags '
                    'and stays out of the other figures unless included here.',
        ),
        section('Compare with', [
          for (final period in ComparisonPeriod.values)
            ChoiceChip(
              label: Text(period.label),
              selected: filter.comparisonPeriod == period,
              onSelected: (_) =>
                  onChanged(filter.copyWith(comparisonPeriod: period)),
            ),
        ]),
        section('Categories', [
          for (final category in categories)
            FilterChip(
              avatar: filter.categoryIds.contains(category.id)
                  ? null
                  : Icon(
                      Visuals.category(category.id).icon,
                      color: Visuals.category(category.id).color,
                    ),
              label: Text(category.label),
              selected: filter.categoryIds.contains(category.id),
              onSelected: (on) => onChanged(
                filter.copyWith(
                  categoryIds: _toggled(filter.categoryIds, category.id, on),
                ),
              ),
            ),
        ], note: filter.categoryIds.isEmpty ? 'All categories.' : null),
        if (data.tags.isNotEmpty)
          section('Tags', [
            for (final tag in data.tags)
              FilterChip(
                label: Text(tag.tagName),
                selected: filter.tagIds.contains(tag.tagId),
                onSelected: (on) => onChanged(
                  filter.copyWith(
                    tagIds: _toggled(filter.tagIds, tag.tagId, on),
                  ),
                ),
              ),
          ]),
        if (data.instruments.isNotEmpty)
          section('Accounts and cards', [
            for (final instrument in data.instruments.entries)
              FilterChip(
                label: Text(instrument.value),
                selected: filter.accountIds.contains(instrument.key),
                onSelected: (on) => onChanged(
                  filter.copyWith(
                    accountIds: _toggled(filter.accountIds, instrument.key, on),
                  ),
                ),
              ),
          ]),
        if (data.currencies.length > 1)
          section('Currency', [
            for (final currency in data.currencies)
              ChoiceChip(
                label: Text(currency),
                selected: data.currency == currency
                    ? filter.currencyCode == null ||
                          filter.currencyCode == currency
                    : filter.currencyCode == currency,
                onSelected: (_) =>
                    onChanged(filter.copyWith(currencyCode: currency)),
              ),
          ], note: 'Amounts in different currencies are never added up.'),
      ],
    );
  }
}

/// The filters in a bottom sheet. Changes are tried out on a copy and only
/// reach the figures with Apply.
Future<void> showInsightsFilterSheet(BuildContext context) {
  final cubit = context.read<InsightsCubit>();
  final data = cubit.state.data;
  if (data == null) return Future.value();
  var draft = cubit.view.filter;
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    constraints: const BoxConstraints(maxWidth: 720),
    builder: (context) => StatefulBuilder(
      builder: (context, setState) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Filters',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                TextButton(
                  onPressed: draft == const AnalyticsFilter()
                      ? null
                      : () => setState(() => draft = const AnalyticsFilter()),
                  child: const Text('Reset'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Flexible(
              child: SingleChildScrollView(
                child: InsightsFilterEditor(
                  filter: draft,
                  data: data,
                  onChanged: (filter) => setState(() => draft = filter),
                ),
              ),
            ),
            const SizedBox(height: 8),
            FilledButton(
              onPressed: () {
                cubit.setFilter(draft);
                Navigator.of(context).pop();
              },
              child: const Text('Apply'),
            ),
          ],
        ),
      ),
    ),
  );
}

/// What limits the figures on screen, as chips: the scope first, since it
/// decides whether tagged spending is in them, then every other filter.
/// A chip removes its filter; Reset removes them all.
class ActiveFilterChips extends StatelessWidget {
  const ActiveFilterChips({super.key, required this.data});

  final InsightsData data;

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<InsightsCubit>();
    final filter = data.view.filter;
    final inTags = data.view.section == InsightsSection.tags;
    final tagNames = {for (final tag in data.tags) tag.tagId: tag.tagName};
    final tag = inTags ? data.tagDetail : null;

    Widget removable(String label, AnalyticsFilter without, {IconData? icon}) =>
        InputChip(
          avatar: icon == null ? null : Icon(icon),
          label: Text(label),
          deleteButtonTooltipMessage: 'Remove filter $label',
          onDeleted: () => cubit.setFilter(without),
        );

    final chips = <Widget>[
      // The context of Tags is tagged spending by definition.
      if (inTags)
        Chip(
          avatar: const Icon(Icons.sell_outlined),
          label: Text(
            tag == null
                ? TransactionScope.taggedOnly.label
                : 'Tag: ${tagNames[tag.tagId] ?? tag.tagName}',
          ),
        )
      else if (filter.tagIds.isNotEmpty)
        for (final id in filter.tagIds)
          removable(
            'Tag: ${tagNames[id] ?? id}',
            filter.copyWith(
              tagIds: {
                for (final other in filter.tagIds)
                  if (other != id) other,
              },
            ),
            icon: Icons.sell_outlined,
          )
      else if (filter.transactionScope == TransactionScope.untaggedOnly)
        Chip(
          avatar: const Icon(Icons.filter_alt_outlined),
          label: Text(filter.transactionScope.label),
        )
      else
        removable(
          filter.transactionScope.label,
          filter.copyWith(transactionScope: TransactionScope.untaggedOnly),
          icon: Icons.filter_alt_outlined,
        ),
      if (filter.aggregationInterval != null)
        removable(
          filter.aggregationInterval!.label,
          filter.copyWith(aggregationInterval: null),
        ),
      if (filter.comparisonPeriod != ComparisonPeriod.none)
        removable(
          'vs ${filter.comparisonPeriod.label.toLowerCase()}',
          filter.copyWith(comparisonPeriod: ComparisonPeriod.none),
        ),
      for (final id in filter.categoryIds)
        removable(
          Categories.label(id),
          filter.copyWith(
            categoryIds: {
              for (final other in filter.categoryIds)
                if (other != id) other,
            },
          ),
        ),
      for (final id in filter.accountIds)
        removable(
          data.instruments[id] ?? 'Removed account',
          filter.copyWith(
            accountIds: {
              for (final other in filter.accountIds)
                if (other != id) other,
            },
          ),
        ),
      if (data.currencies.length > 1) Chip(label: Text(data.currency)),
      if (filter != const AnalyticsFilter())
        ActionChip(
          avatar: const Icon(Icons.restart_alt),
          label: const Text('Reset'),
          tooltip: 'Reset all filters',
          onPressed: cubit.resetFilters,
        ),
    ];
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final (index, chip) in chips.indexed)
            Padding(
              padding: EdgeInsets.only(left: index == 0 ? 0 : 8),
              child: chip,
            ),
        ],
      ),
    );
  }
}
