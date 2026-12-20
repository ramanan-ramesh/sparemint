import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';

import '../../../app/app_services.dart';
import '../../../core/money.dart';
import '../../../shared/widgets/components.dart';
import '../../../shared/widgets/form_sheet.dart';
import '../../../shared/widgets/store_cubit.dart';
import '../../../shared/widgets/visuals.dart';
import '../../accounts/presentation/accounts_cubit.dart';
import '../application/goal_service.dart';
import '../domain/financial_goal.dart';
import '../domain/goal_status.dart';
import 'goal_detail_screen.dart';
import 'goals_cubit.dart';
import 'savings_detail_screen.dart';

enum GoalSort {
  progress('Progress'),
  deadline('Deadline'),
  category('Category');

  const GoalSort(this.label);

  final String label;
}

/// Goals and general savings: overview, progress cards that are easy to
/// compare, upcoming deadlines and the archive of finished goals.
class GoalsScreen extends StatefulWidget {
  const GoalsScreen({super.key});

  @override
  State<GoalsScreen> createState() => _GoalsScreenState();
}

class _GoalsScreenState extends State<GoalsScreen> {
  GoalCategory? _category;
  GoalSort _sort = GoalSort.progress;

  List<GoalSnapshot> _sorted(List<GoalSnapshot> goals) {
    final sorted = [...goals];
    switch (_sort) {
      case GoalSort.progress:
        sorted.sort((a, b) => b.funding.progress.compareTo(a.funding.progress));
      case GoalSort.deadline:
        sorted.sort((a, b) {
          final first = a.goal.targetDate;
          final second = b.goal.targetDate;
          if (first == null || second == null) {
            return first == second ? 0 : (first == null ? 1 : -1);
          }
          return first.compareTo(second);
        });
      case GoalSort.category:
        sorted.sort((a, b) {
          final byCategory = a.goal.category.index.compareTo(
            b.goal.category.index,
          );
          return byCategory != 0
              ? byCategory
              : a.goal.name.compareTo(b.goal.name);
        });
    }
    return sorted;
  }

  @override
  Widget build(BuildContext context) => LoadView<GoalsCubit, GoalsData>(
    builder: (context, data) {
      final theme = Theme.of(context);
      final all = data.overview.goals;
      final open = all.where((goal) => goal.status.isOpen).toList();
      final archived = all.where((goal) => !goal.status.isOpen).toList();
      final categories = {for (final goal in open) goal.goal.category};
      final category = categories.contains(_category) ? _category : null;
      final visible = _sorted([
        for (final goal in open)
          if (category == null || goal.goal.category == category) goal,
      ]);
      final deadlines =
          open.where((goal) => goal.goal.targetDate != null).toList()
            ..sort((a, b) => a.goal.targetDate!.compareTo(b.goal.targetDate!));

      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
        children: [
          _OverviewCard(data: data, open: open),
          if (deadlines.isNotEmpty) ...[
            const SectionHeader('Upcoming deadlines'),
            SizedBox(
              height: 40,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: deadlines.length > 5 ? 5 : deadlines.length,
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (context, index) {
                  final goal = deadlines[index];
                  final days = goal.goal.targetDate!
                      .difference(data.localNow)
                      .inDays;
                  return ActionChip(
                    avatar: Icon(
                      Visuals.goal(goal.goal.category).icon,
                      size: 18,
                    ),
                    label: Text(
                      days < 0
                          ? '${goal.goal.name} · overdue'
                          : '${goal.goal.name} · $days days',
                    ),
                    onPressed: () => _openGoal(context, goal.goal.id),
                  );
                },
              ),
            ),
          ],
          SectionHeader(
            'Active goals',
            trailing: PopupMenuButton<GoalSort>(
              tooltip: 'Sort',
              initialValue: _sort,
              onSelected: (sort) => setState(() => _sort = sort),
              itemBuilder: (context) => [
                for (final sort in GoalSort.values)
                  PopupMenuItem(value: sort, child: Text('By ${sort.label}')),
              ],
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.sort, size: 18),
                    const SizedBox(width: 4),
                    Text(_sort.label, style: theme.textTheme.labelLarge),
                  ],
                ),
              ),
            ),
          ),
          if (categories.length > 1)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Wrap(
                spacing: 8,
                children: [
                  FilterChip(
                    label: const Text('All'),
                    selected: category == null,
                    onSelected: (_) => setState(() => _category = null),
                  ),
                  for (final item in categories)
                    FilterChip(
                      label: Text(item.label),
                      selected: category == item,
                      onSelected: (_) => setState(() => _category = item),
                    ),
                ],
              ),
            ),
          if (open.isEmpty)
            EmptyState(
              icon: Icons.flag_rounded,
              title: 'No goals yet',
              message:
                  'Plan a trip, a purchase or an emergency fund. Money you '
                  'set aside is never counted as spending.',
              action: FilledButton.icon(
                onPressed: () => FundingActions.editGoal(context),
                icon: const Icon(Icons.add),
                label: const Text('New goal'),
              ),
            ),
          for (final (index, goal) in visible.indexed)
            Padding(
              key: ValueKey(goal.goal.id),
              padding: const EdgeInsets.only(bottom: 10),
              child: _Entrance(
                index: index,
                child: GoalCard(
                  snapshot: goal,
                  onTap: () => _openGoal(context, goal.goal.id),
                ),
              ),
            ),
          SectionHeader(
            'General savings',
            trailing: IconButton(
              tooltip: 'New savings pot',
              icon: const Icon(Icons.add_circle_outline),
              onPressed: () => _newSavings(context, data),
            ),
          ),
          if (data.overview.savings.isEmpty)
            Text(
              'Savings pots have no target and no deadline. They simply '
              'accumulate what you set aside.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          for (final pot in data.overview.savings)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: _SavingsCard(
                snapshot: pot,
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) =>
                        SavingsDetailScreen(savingsId: pot.allocation.id),
                  ),
                ),
              ),
            ),
          if (archived.isNotEmpty)
            Theme(
              data: theme.copyWith(dividerColor: Colors.transparent),
              child: ExpansionTile(
                tilePadding: EdgeInsets.zero,
                title: Text(
                  'Archive (${archived.length})',
                  style: theme.textTheme.titleMedium,
                ),
                children: [
                  for (final goal in archived)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: GoalCard(
                        snapshot: goal,
                        onTap: () => _openGoal(context, goal.goal.id),
                      ),
                    ),
                ],
              ),
            ),
        ],
      );
    },
  );

  void _openGoal(BuildContext context, String goalId) =>
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => GoalDetailScreen(goalId: goalId),
        ),
      );

  Future<void> _newSavings(BuildContext context, GoalsData data) async {
    final services = context.read<AppServices>();
    final values = await showFormSheet(
      context,
      title: 'New savings pot',
      description: 'No target, no deadline. It accumulates indefinitely.',
      fields: [
        const TextSpec('name', 'Name', required: true),
        const ChoiceSpec<String>(
          'currency',
          'Currency',
          required: true,
          initial: Money.defaultCurrency,
          options: supportedCurrencies,
        ),
        ChoiceSpec<String>(
          'account',
          'Kept in',
          options: {
            for (final account in data.accounts) account.id: account.label,
          },
          noneLabel: 'No particular account',
        ),
        const TextSpec('notes', 'Notes', maxLines: 2),
      ],
    );
    if (values == null || !context.mounted) return;
    await runAction(
      context,
      () => services.goals.createSavings(
        name: values['name']! as String,
        currency: values['currency']! as String,
        linkedAccountId: values['account'] as String?,
        notes: values['notes'] as String? ?? '',
      ),
    );
  }
}

/// Fades and slides a card in, slightly later for each position.
class _Entrance extends StatelessWidget {
  const _Entrance({required this.index, required this.child});

  final int index;
  final Widget child;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(begin: 0, end: 1),
    duration: Duration(milliseconds: 350 + 70 * (index > 6 ? 6 : index)),
    curve: Curves.easeOutCubic,
    builder: (context, value, child) => Opacity(
      opacity: value,
      child: Transform.translate(
        offset: Offset(0, 16 * (1 - value)),
        child: child,
      ),
    ),
    child: child,
  );
}

class _OverviewCard extends StatelessWidget {
  const _OverviewCard({required this.data, required this.open});

  final GoalsData data;
  final List<GoalSnapshot> open;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final funded = <String, int>{};
    final targets = <String, int>{};
    for (final goal in open) {
      final currency = goal.goal.currency;
      funded[currency] =
          (funded[currency] ?? 0) + goal.funding.fundingValueMinor;
      targets[currency] = (targets[currency] ?? 0) + goal.goal.targetMinor;
    }
    final savings = data.overview.savingsBalanceByCurrency;
    final onTrack = open
        .where((goal) => goal.status == GoalStatus.onTrack)
        .length;
    final needAttention = open
        .where(
          (goal) =>
              goal.status == GoalStatus.atRisk ||
              goal.status == GoalStatus.behindSchedule,
        )
        .length;
    String join(Map<String, int> totals) => totals.isEmpty
        ? Money.format(0, Money.defaultCurrency)
        : totals.entries
              .map((entry) => Money.format(entry.value, entry.key, whole: true))
              .join(' + ');

    return AppCard(
      color: theme.colorScheme.primaryContainer,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Funded towards goals', style: theme.textTheme.labelLarge),
          const SizedBox(height: 4),
          Text(
            join(funded),
            style: theme.textTheme.headlineMedium?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          if (targets.isNotEmpty)
            Text('of ${join(targets)}', style: theme.textTheme.bodyMedium),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: StatTile(label: 'General savings', value: join(savings)),
              ),
              Expanded(
                child: StatTile(label: 'On track', value: '$onTrack'),
              ),
              Expanded(
                child: StatTile(
                  label: 'Need attention',
                  value: '$needAttention',
                  color: needAttention > 0 ? theme.colorScheme.error : null,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// A goal at a glance: progress ring, status, funding and what is next.
class GoalCard extends StatelessWidget {
  const GoalCard({super.key, required this.snapshot, this.onTap});

  final GoalSnapshot snapshot;
  final VoidCallback? onTap;

  static String outlook(GoalSnapshot snapshot) {
    final goal = snapshot.goal;
    final projection = snapshot.projection;
    switch (snapshot.status) {
      case GoalStatus.completed:
        return 'Fully funded';
      case GoalStatus.paused:
        return 'Paused';
      case GoalStatus.cancelled:
        return 'Cancelled';
      default:
        break;
    }
    final deadline = goal.targetDate;
    if (deadline != null) {
      final due = 'Due ${DateFormat.yMMMd().format(deadline)}';
      final shortfall = projection.shortfallMinor ?? 0;
      if (shortfall <= 0) return '$due · plan reaches the target';
      final needed = projection.requiredMonthlyContributionMinor ?? 0;
      return '$due · needs '
          '${Money.format(needed, goal.currency, compact: true)}/month';
    }
    final completion = projection.estimatedCompletion;
    return completion == null
        ? 'No deadline'
        : 'Estimated ${DateFormat.yMMM().format(completion)}';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final goal = snapshot.goal;
    final visual = Visuals.goal(goal.category);
    final statusColor = Visuals.status(snapshot.status, theme.colorScheme);
    return AppCard(
      onTap: onTap,
      color: Color.alphaBlend(
        visual.color.withValues(alpha: 0.08),
        theme.colorScheme.surfaceContainerLow,
      ),
      child: Row(
        children: [
          ProgressRing(
            progress: snapshot.funding.progress,
            color: visual.color,
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(visual.icon, size: 18, color: visual.color),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        goal.name,
                        style: theme.textTheme.titleMedium,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    StatusChip(snapshot.status.label, statusColor),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  '${Money.format(snapshot.funding.fundingValueMinor, goal.currency, whole: true)} '
                  'of ${Money.format(goal.targetMinor, goal.currency)}',
                  style: theme.textTheme.bodyLarge?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  outlook(snapshot),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SavingsCard extends StatelessWidget {
  const _SavingsCard({required this.snapshot, required this.onTap});

  final SavingsSnapshot snapshot;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final currency = snapshot.allocation.currency;
    final returns = snapshot.investmentReturnsMinor;
    return AppCard(
      onTap: onTap,
      child: Row(
        children: [
          CircleAvatar(
            backgroundColor: theme.colorScheme.secondaryContainer,
            child: Icon(
              Icons.savings_rounded,
              color: theme.colorScheme.onSecondaryContainer,
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  snapshot.allocation.name,
                  style: theme.textTheme.titleMedium,
                ),
                Text(
                  'Contributed ${Money.format(snapshot.contributedMinor, currency)}'
                  '${snapshot.linkedInvestments.isEmpty ? '' : ' · returns ${Money.format(returns, currency, signed: true)}'}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          Text(
            Money.format(snapshot.balanceMinor, currency, whole: true),
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}
