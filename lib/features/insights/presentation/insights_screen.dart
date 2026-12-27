import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';

import '../../../shared/widgets/components.dart';
import '../../../shared/widgets/store_cubit.dart';
import '../domain/analytics_filter.dart';
import '../domain/insight_rules.dart';
import '../domain/insight_view.dart';
import 'categories_section.dart';
import 'insight_formats.dart';
import 'insights_cubit.dart';
import 'insights_filters.dart';
import 'overview_section.dart';
import 'saved_views_sheet.dart';
import 'tags_section.dart';

/// The Insights destination: spending analytics in three sections that
/// share one set of filters. Overview shows overall spending, Categories
/// one category or several over time, Tags the spending grouped under a
/// tag. The sections are switched here, not in the app's navigation.
///
/// Every figure comes from [InsightsCubit]; the widgets below only lay out
/// and draw. The arrangement follows the width: one column and a filter
/// sheet on a phone, two columns on a tablet, and on a large screen the
/// filters stay open at the side.
class InsightsScreen extends StatelessWidget {
  const InsightsScreen({super.key});

  /// From this width the filters stay open at the side instead of opening
  /// in a bottom sheet.
  static const double sidebarFrom = 1040;

  @override
  Widget build(BuildContext context) =>
      BlocBuilder<InsightsCubit, LoadState<InsightsData>>(
        builder: (context, state) {
          final data = state.data;
          if (data == null) {
            return state.error == null
                ? const Center(child: CircularProgressIndicator())
                : _LoadError(message: state.error!);
          }
          return LayoutBuilder(
            builder: (context, constraints) => _InsightsBody(
              data: data,
              sidebar: constraints.maxWidth >= sidebarFrom,
              staleBecause: state.error,
            ),
          );
        },
      );
}

class _LoadError extends StatelessWidget {
  const _LoadError({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) => Center(
    child: EmptyState(
      icon: Icons.error_outline,
      title: 'Insights could not be loaded',
      message: message,
      action: FilledButton.tonal(
        onPressed: context.read<InsightsCubit>().refresh,
        child: const Text('Try again'),
      ),
    ),
  );
}

class _InsightsBody extends StatelessWidget {
  const _InsightsBody({
    required this.data,
    required this.sidebar,
    required this.staleBecause,
  });

  final InsightsData data;

  /// Whether there is room to keep the filters open at the side.
  final bool sidebar;

  /// Why the last reload failed, when the figures shown are older than the
  /// data.
  final String? staleBecause;

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<InsightsCubit>();
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 8, 0),
          child: _Header(data: data, showFilterAction: !sidebar),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Align(
            alignment: Alignment.centerLeft,
            child: SegmentedButton<InsightsSection>(
              showSelectedIcon: false,
              style: const ButtonStyle(visualDensity: VisualDensity.compact),
              segments: [
                for (final section in InsightsSection.values)
                  ButtonSegment(value: section, label: Text(section.label)),
              ],
              selected: {data.view.section},
              onSelectionChanged: (selection) =>
                  cubit.selectSection(selection.first),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
          child: ActiveFilterChips(data: data),
        ),
        if (staleBecause != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
            child: _StaleNotice(reason: staleBecause!),
          ),
        Expanded(
          child: IndexedStack(
            index: data.view.section.index,
            children: [
              OverviewSection(key: const ValueKey('overview'), data: data),
              CategoriesSection(key: const ValueKey('categories'), data: data),
              TagsSection(key: const ValueKey('tags'), data: data),
            ],
          ),
        ),
      ],
    );
    if (!sidebar) return content;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 304,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 0, 96),
            children: [
              AppCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'Filters',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 12),
                    InsightsFilterEditor(
                      filter: data.view.filter,
                      data: data,
                      onChanged: cubit.setFilter,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        Expanded(child: content),
      ],
    );
  }
}

/// The selected date range, which opens the presets, and the actions for
/// filters and saved views.
class _Header extends StatelessWidget {
  const _Header({required this.data, required this.showFilterAction});

  final InsightsData data;
  final bool showFilterAction;

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<InsightsCubit>();
    final filter = data.view.filter;
    final type = filter.dateRangeType;
    // One for every filter that shows as a removable chip.
    final restrictions =
        (filter.tagIds.isEmpty &&
                filter.transactionScope != TransactionScope.untaggedOnly
            ? 1
            : 0) +
        (filter.aggregationInterval == null ? 0 : 1) +
        (filter.comparisonPeriod == ComparisonPeriod.none ? 0 : 1) +
        filter.categoryIds.length +
        filter.tagIds.length +
        filter.accountIds.length;
    return Row(
      children: [
        Expanded(
          child: Align(
            alignment: Alignment.centerLeft,
            child: PopupMenuButton<DateRangeType>(
              tooltip: 'Date range',
              initialValue: type,
              onSelected: (selected) async {
                if (selected != DateRangeType.custom) {
                  cubit.setFilter(filter.withRange(selected));
                  return;
                }
                final picked = await pickCustomRange(context, filter, data);
                if (picked != null) cubit.setFilter(picked);
              },
              itemBuilder: (context) => [
                for (final option in DateRangeType.values)
                  PopupMenuItem(
                    value: option,
                    child: Text(
                      option == DateRangeType.custom
                          ? '${option.label}…'
                          : option.label,
                    ),
                  ),
              ],
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.calendar_today_outlined, size: 20),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            type.label,
                            style: Theme.of(context).textTheme.titleSmall,
                            overflow: TextOverflow.ellipsis,
                          ),
                          Text(
                            InsightFormats.range(data.range),
                            style: Theme.of(context).textTheme.bodySmall,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                    const Icon(Icons.arrow_drop_down),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (showFilterAction)
          IconButton(
            tooltip: 'Filters',
            icon: Badge(
              isLabelVisible: restrictions > 0,
              label: Text('$restrictions'),
              child: const Icon(Icons.filter_list),
            ),
            onPressed: () => showInsightsFilterSheet(context),
          ),
        IconButton(
          tooltip: 'Saved views',
          icon: Icon(
            data.activeView == null
                ? Icons.bookmarks_outlined
                : Icons.bookmarks,
          ),
          onPressed: () => showSavedViewsSheet(context),
        ),
      ],
    );
  }
}

/// Says that the figures on screen are older than the data, and why.
class _StaleNotice extends StatelessWidget {
  const _StaleNotice({required this.reason});

  final String reason;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AppCard(
      color: scheme.errorContainer,
      padding: const EdgeInsets.fromLTRB(16, 4, 8, 4),
      child: Row(
        children: [
          Icon(Icons.sync_problem, color: scheme.onErrorContainer),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              'These figures may be out of date: the last update failed. '
              '$reason',
              style: TextStyle(color: scheme.onErrorContainer),
            ),
          ),
          TextButton(
            onPressed: context.read<InsightsCubit>().refresh,
            child: const Text('Retry'),
          ),
        ],
      ),
    );
  }
}

/// A compact insight. Expanding it shows the formula and the numbers that
/// went into it, so the statement can be checked.
class InsightCard extends StatelessWidget {
  const InsightCard({super.key, required this.insight, this.compact = false});

  final Insight insight;
  final bool compact;

  static String _evidenceLabel(String key) {
    final words = key.replaceAllMapped(
      RegExp('[A-Z]'),
      (match) => ' ${match.group(0)!.toLowerCase()}',
    );
    return '${words[0].toUpperCase()}${words.substring(1)}';
  }

  static String _evidenceValue(String key, num value) {
    if (key.toLowerCase().contains('percent') || key.contains('Points')) {
      return '${value.toStringAsFixed(1)}%';
    }
    return NumberFormat.decimalPattern('en_IN').format(value / 100);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final (icon, color) = switch (insight.tone) {
      InsightTone.positive => (
        Icons.trending_up_rounded,
        const Color(0xFF2E7D32),
      ),
      InsightTone.warning => (
        Icons.warning_amber_rounded,
        const Color(0xFFEF6C00),
      ),
      InsightTone.neutral => (Icons.lightbulb_outline_rounded, scheme.primary),
    };
    final header = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        CircleAvatar(
          radius: 18,
          backgroundColor: color.withValues(alpha: 0.14),
          child: Icon(icon, color: color, size: 20),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(insight.title, style: theme.textTheme.titleSmall),
              const SizedBox(height: 2),
              Text(insight.message, style: theme.textTheme.bodyMedium),
            ],
          ),
        ),
      ],
    );
    if (compact) return AppCard(child: header);
    return AppCard(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
      child: Column(
        children: [
          header,
          Theme(
            data: theme.copyWith(dividerColor: Colors.transparent),
            child: ExpansionTile(
              tilePadding: EdgeInsets.zero,
              childrenPadding: const EdgeInsets.only(bottom: 12),
              dense: true,
              title: Text(
                'How this is calculated',
                style: theme.textTheme.labelLarge?.copyWith(
                  color: scheme.primary,
                ),
              ),
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    insight.formula,
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontStyle: FontStyle.italic,
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                for (final entry in insight.evidence.entries)
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          _evidenceLabel(entry.key),
                          style: theme.textTheme.bodySmall,
                        ),
                      ),
                      Text(
                        _evidenceValue(entry.key, entry.value),
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
