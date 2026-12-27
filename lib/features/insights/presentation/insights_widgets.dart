import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../shared/widgets/components.dart';

class DashboardPanel {
  const DashboardPanel(this.child, {this.span = 1});

  /// Spans every column.
  const DashboardPanel.wide(this.child) : span = 99;

  /// Leaves one column for the panel that follows, where there are at
  /// least two: a chart with its companion beside it.
  const DashboardPanel.lead(this.child) : span = -1;

  final Widget child;

  /// How many columns the panel takes, where there are that many.
  final int span;

  int _columns(int available) =>
      span < 0 ? math.max(1, available + span) : math.min(span, available);
}

/// Arranges panels in one, two or three columns, depending on the width it
/// is given: one on a phone, two on a tablet, up to three on a large screen.
/// Panels keep their order and wrap into rows. The figures and the cubit
/// are the same at every width; only the arrangement differs.
class DashboardGrid extends StatelessWidget {
  const DashboardGrid({super.key, required this.panels, this.gap = 12});

  final List<DashboardPanel> panels;
  final double gap;

  static int columnsFor(double width) => width < 600
      ? 1
      : width < 1100
      ? 2
      : 3;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final columns = columnsFor(constraints.maxWidth);
      final column = ((constraints.maxWidth - gap * (columns - 1)) / columns)
          .floorToDouble();
      return Wrap(
        spacing: gap,
        runSpacing: gap,
        children: [
          for (final panel in panels)
            SizedBox(
              width:
                  column * panel._columns(columns) +
                  gap * (panel._columns(columns) - 1),
              child: panel.child,
            ),
        ],
      );
    },
  );
}

/// A titled card of the dashboard. [action] is typically the settings of
/// the chart inside.
class InsightPanel extends StatelessWidget {
  const InsightPanel({
    super.key,
    required this.title,
    required this.child,
    this.subtitle,
    this.action,
  });

  final String title;
  final String? subtitle;
  final Widget? action;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AppCard(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(title, style: theme.textTheme.titleMedium),
                      if (subtitle != null)
                        Text(
                          subtitle!,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                    ],
                  ),
                ),
                ?action,
              ],
            ),
          ),
          const SizedBox(height: 4),
          child,
        ],
      ),
    );
  }
}

/// Stands in for a chart or list that has nothing to show.
class PanelEmpty extends StatelessWidget {
  const PanelEmpty(this.message, {super.key, this.icon = Icons.bar_chart});

  final String message;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = theme.colorScheme.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 24),
      child: Column(
        children: [
          Icon(icon, color: color, size: 32),
          const SizedBox(height: 8),
          Text(
            message,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(color: color),
          ),
        ],
      ),
    );
  }
}

class InsightStat {
  const InsightStat(this.label, this.value, {this.hint, this.tooltip});

  final String label;
  final String value;

  /// A short line under the value, such as what it is compared with.
  final String? hint;

  /// A longer explanation, shown on hover or long press.
  final String? tooltip;
}

/// Compact figures in a grid: two across on a phone, as many as fit on a
/// wider screen. A value that does not fit is scaled down, never cut off.
class StatGrid extends StatelessWidget {
  const StatGrid({super.key, required this.stats, this.gap = 12});

  final List<InsightStat> stats;
  final double gap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = constraints.maxWidth < 560
            ? (constraints.maxWidth < 240 ? 1 : 2)
            : math.min(stats.length, (constraints.maxWidth / 172).floor());
        final width = ((constraints.maxWidth - gap * (columns - 1)) / columns)
            .floorToDouble();
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final stat in stats)
              SizedBox(
                width: width,
                child: Tooltip(
                  message: stat.tooltip ?? '',
                  child: AppCard(
                    padding: const EdgeInsets.all(12),
                    child: MergeSemantics(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            stat.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: muted,
                            ),
                          ),
                          const SizedBox(height: 2),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Text(
                              stat.value,
                              maxLines: 1,
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          Text(
                            stat.hint ?? '',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: muted,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}
