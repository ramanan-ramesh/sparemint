import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';

import '../../../app/app_services.dart';
import '../../../core/money.dart';
import '../../../shared/widgets/components.dart';
import '../../../shared/widgets/form_sheet.dart';
import '../../../shared/widgets/store_cubit.dart';
import '../../../shared/widgets/visuals.dart';
import '../../ingestion/domain/categories.dart';
import '../application/goal_service.dart';
import '../domain/financial_goal.dart';
import '../domain/goal_funding_records.dart';
import 'goals_cubit.dart';

class GoalDetailScreen extends StatelessWidget {
  const GoalDetailScreen({super.key, required this.goalId});

  final String goalId;

  @override
  Widget build(BuildContext context) => LoadView<GoalsCubit, GoalsData>(
    builder: (context, data) {
      final snapshot = data.goal(goalId);
      if (snapshot == null) {
        return Scaffold(
          appBar: AppBar(),
          body: const Center(child: Text('This goal was removed.')),
        );
      }
      return _GoalView(data: data, snapshot: snapshot);
    },
  );
}

class _GoalView extends StatelessWidget {
  const _GoalView({required this.data, required this.snapshot});

  final GoalsData data;
  final GoalSnapshot snapshot;

  FinancialGoal get goal => snapshot.goal;

  FundingOwner get owner => FundingOwner.goal(goal.id);

  String _money(int minor, {bool signed = false}) =>
      Money.format(minor, goal.currency, signed: signed, whole: true);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final visual = Visuals.goal(goal.category);
    final funding = snapshot.funding;
    final lifecycle = goal.lifecycle;
    return Scaffold(
      appBar: AppBar(
        title: Text(goal.name),
        actions: [
          PopupMenuButton<String>(
            onSelected: (action) => _onMenu(context, action),
            itemBuilder: (context) => [
              const PopupMenuItem(value: 'edit', child: Text('Edit')),
              if (lifecycle == GoalLifecycle.active)
                const PopupMenuItem(value: 'pause', child: Text('Pause')),
              if (lifecycle != GoalLifecycle.active)
                const PopupMenuItem(value: 'resume', child: Text('Reopen')),
              if (lifecycle != GoalLifecycle.completed)
                const PopupMenuItem(
                  value: 'complete',
                  child: Text('Mark as completed'),
                ),
              if (lifecycle != GoalLifecycle.cancelled)
                const PopupMenuItem(
                  value: 'cancel',
                  child: Text('Cancel goal'),
                ),
              const PopupMenuItem(value: 'delete', child: Text('Delete')),
            ],
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          AppCard(
            color: Color.alphaBlend(
              visual.color.withValues(alpha: 0.12),
              scheme.surfaceContainerLow,
            ),
            child: Row(
              children: [
                ProgressRing(
                  progress: funding.progress,
                  color: visual.color,
                  size: 96,
                  strokeWidth: 10,
                ),
                const SizedBox(width: 20),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      StatusChip(
                        snapshot.status.label,
                        Visuals.status(snapshot.status, scheme),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        _money(funding.fundingValueMinor),
                        style: theme.textTheme.headlineSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        'of ${_money(goal.targetMinor)} · '
                        '${_money(funding.remainingTargetMinor)} to go',
                        style: theme.textTheme.bodyMedium,
                      ),
                      if (goal.description.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(
                            goal.description,
                            style: theme.textTheme.bodySmall,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                onPressed: () =>
                    FundingActions.contribute(context, owner, goal.currency),
                icon: const Icon(Icons.add),
                label: const Text('Contribute'),
              ),
              FilledButton.tonalIcon(
                onPressed: () => _recordPurchase(context),
                icon: const Icon(Icons.shopping_bag_outlined),
                label: const Text('Record purchase'),
              ),
              FilledButton.tonalIcon(
                onPressed: () => FundingActions.linkInvestment(
                  context,
                  owner,
                  goal.currency,
                  data,
                  funding.linkedInvestments,
                ),
                icon: const Icon(Icons.link),
                label: const Text('Link investment'),
              ),
              if (funding.allocatedCashMinor > 0)
                OutlinedButton.icon(
                  onPressed: () => FundingActions.withdraw(
                    context,
                    owner,
                    goal.currency,
                    funding.allocatedCashMinor,
                  ),
                  icon: const Icon(Icons.remove),
                  label: const Text('Withdraw'),
                ),
            ],
          ),
          const SectionHeader('Funding'),
          AppCard(
            child: Column(
              children: [
                DetailRow(
                  'Allocated cash',
                  _money(funding.allocatedCashMinor),
                  hint: 'Set aside and not yet spent',
                ),
                DetailRow(
                  'Linked investments',
                  _money(funding.investmentValueMinor),
                  hint: 'Current market value',
                ),
                DetailRow(
                  'Your contributions',
                  _money(funding.actualContributionsMinor),
                  hint: 'Cash plus what you invested',
                ),
                DetailRow(
                  'Investment returns',
                  _money(funding.investmentReturnsMinor, signed: true),
                  color: Visuals.gain(funding.investmentReturnsMinor, scheme),
                  hint: 'Actual, unrealised',
                ),
                const Divider(),
                DetailRow('Spent on this goal', _money(funding.spentMinor)),
                DetailRow(
                  'Remaining budget',
                  _money(funding.remainingBudgetMinor),
                  color: funding.remainingBudgetMinor < 0 ? scheme.error : null,
                ),
                DetailRow(
                  'Available to spend',
                  _money(funding.availableFundingMinor),
                ),
              ],
            ),
          ),
          const SectionHeader('Outlook'),
          _OutlookCard(snapshot: snapshot),
          SectionHeader(
            'Budget breakdown',
            trailing: TextButton.icon(
              onPressed: () => _editBudgetItem(context, null),
              icon: const Icon(Icons.add, size: 18),
              label: const Text('Add item'),
            ),
          ),
          _BudgetCard(
            snapshot: snapshot,
            onTap: (item) => _editBudgetItem(context, item),
          ),
          if (funding.linkedInvestments.isNotEmpty) ...[
            const SectionHeader('Linked investments'),
            AppCard(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(
                children: [
                  for (final link in funding.linkedInvestments)
                    ListTile(
                      title: Text(link.holdingName),
                      subtitle: Text(
                        '${(link.fraction * 100).toStringAsFixed(1)}% of the '
                        'holding · return '
                        '${_money(link.returnMinor, signed: true)}',
                      ),
                      trailing: Text(
                        _money(link.marketValueMinor),
                        style: theme.textTheme.titleSmall,
                      ),
                      onTap: () => FundingActions.editLink(context, link),
                    ),
                ],
              ),
            ),
          ],
          if (snapshot.contributions.isNotEmpty) ...[
            const SectionHeader('Funding history'),
            FundingHistoryCard(
              contributions: snapshot.contributions,
              currency: goal.currency,
            ),
          ],
          if (goal.notes.isNotEmpty) ...[
            const SectionHeader('Notes'),
            Text(goal.notes),
          ],
        ],
      ),
    );
  }

  Future<void> _recordPurchase(BuildContext context) async {
    final services = context.read<AppServices>();
    final instruments = {
      for (final account in data.accounts)
        if (account.currency == goal.currency) 'a:${account.id}': account.label,
      for (final card in data.cards)
        if (card.currency == goal.currency) 'c:${card.id}': card.label,
    };
    final values = await showFormSheet(
      context,
      title: 'Record a purchase',
      description:
          'A purchase for the goal is an expense, counted once. It lowers '
          'the funding still available for ${goal.name}.',
      fields: [
        AmountSpec('amount', 'Amount', currency: goal.currency),
        ChoiceSpec<String>(
          'category',
          'Category',
          options: {
            for (final category in Categories.all) category.id: category.label,
          },
          initial: goal.category == GoalCategory.trip ? 'travel' : 'shopping',
        ),
        if (snapshot.budget.items.isNotEmpty)
          ChoiceSpec<String>(
            'item',
            'Budget item',
            options: {
              for (final item in snapshot.budget.items) item.id: item.name,
            },
          ),
        ChoiceSpec<String>('instrument', 'Paid with', options: instruments),
        DateSpec('date', 'Date', initial: services.localNow),
      ],
    );
    if (values == null || !context.mounted) return;
    final instrument = values['instrument'] as String?;
    await runAction(
      context,
      () => services.goals.recordExpense(
        goal.id,
        values['amount']! as int,
        categoryId: values['category'] as String?,
        budgetItemId: values['item'] as String?,
        accountId: instrument != null && instrument.startsWith('a:')
            ? instrument.substring(2)
            : null,
        creditCardId: instrument != null && instrument.startsWith('c:')
            ? instrument.substring(2)
            : null,
        at: services.instantFor(values['date'] as DateTime?),
      ),
      success: 'Purchase recorded',
    );
  }

  Future<void> _editBudgetItem(
    BuildContext context,
    GoalBudgetItem? item,
  ) async {
    final services = context.read<AppServices>();
    final values = await showFormSheet(
      context,
      title: item == null ? 'Add budget item' : 'Edit budget item',
      description:
          '${_money(snapshot.budget.unallocatedMinor + (item?.plannedMinor ?? 0))} '
          'of the budget is available for this item.',
      fields: [
        TextSpec(
          'name',
          'Name',
          initial: item?.name ?? '',
          required: true,
          hint: 'Flights, accommodation, food…',
        ),
        AmountSpec(
          'amount',
          'Planned amount',
          currency: goal.currency,
          initialMinor: item?.plannedMinor,
        ),
        if (item != null && item.spentMinor == 0)
          const SwitchSpec('remove', 'Remove this item'),
      ],
    );
    if (values == null || !context.mounted) return;
    await runAction(context, () {
      if (item == null) {
        return services.goals.addBudgetItem(
          goal.id,
          values['name']! as String,
          values['amount']! as int,
        );
      }
      if (values['remove'] == true) {
        return services.goals.removeBudgetItem(item.id);
      }
      return services.goals.updateBudgetItem(
        item.id,
        name: values['name']! as String,
        plannedMinor: values['amount']! as int,
      );
    });
  }

  Future<void> _onMenu(BuildContext context, String action) async {
    final services = context.read<AppServices>();
    switch (action) {
      case 'edit':
        await FundingActions.editGoal(context, goal);
      case 'pause':
        await runAction(
          context,
          () => services.goals.setLifecycle(goal.id, GoalLifecycle.paused),
        );
      case 'resume':
        await runAction(
          context,
          () => services.goals.setLifecycle(goal.id, GoalLifecycle.active),
        );
      case 'complete':
        await runAction(
          context,
          () => services.goals.setLifecycle(goal.id, GoalLifecycle.completed),
        );
      case 'cancel':
        await runAction(
          context,
          () => services.goals.setLifecycle(goal.id, GoalLifecycle.cancelled),
        );
      case 'delete':
        final confirmed = await confirm(
          context,
          title: 'Delete ${goal.name}?',
          message: 'Only goals without funding or spending can be deleted.',
          action: 'Delete',
        );
        if (!confirmed || !context.mounted) return;
        final navigator = Navigator.of(context);
        final deleted = await runAction(
          context,
          () => services.goals.deleteGoal(goal.id),
        );
        if (deleted) navigator.pop();
    }
  }
}

class _OutlookCard extends StatelessWidget {
  const _OutlookCard({required this.snapshot});

  final GoalSnapshot snapshot;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final goal = snapshot.goal;
    final projection = snapshot.projection;
    String money(int minor) => Money.format(minor, goal.currency, whole: true);
    final deadline = goal.targetDate;
    final shortfall = projection.shortfallMinor;
    final completion = projection.estimatedCompletion;
    final historical = projection.historicalMonthlyRateMinor;
    final finished = !snapshot.status.isOpen;
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (deadline != null) ...[
            DetailRow(
              'Target date',
              DateFormat.yMMMd().format(deadline),
              hint: '${projection.periodsRemaining} monthly contributions left',
            ),
            DetailRow(
              'Planned per month',
              money(projection.plannedMonthlyContributionMinor),
              hint: '${goal.frequency.label} plan',
            ),
            DetailRow(
              'Required per month',
              money(projection.requiredMonthlyContributionMinor ?? 0),
            ),
            DetailRow(
              'Projected value on the target date',
              money(projection.projectedValueAtDeadlineMinor ?? 0),
            ),
            if (shortfall != null)
              DetailRow(
                shortfall > 0 ? 'Projected shortfall' : 'Projected surplus',
                money(shortfall.abs()),
                color: shortfall > 0 ? scheme.error : const Color(0xFF2E7D32),
              ),
          ] else ...[
            DetailRow(
              'Planned per month',
              money(projection.plannedMonthlyContributionMinor),
            ),
            DetailRow(
              'Your average so far',
              historical == null ? 'Not enough history' : money(historical),
              hint: 'Net contributions per month',
            ),
          ],
          if (!finished)
            DetailRow(
              'Estimated completion',
              completion == null
                  ? 'Needs a contribution pattern'
                  : DateFormat.yMMM().format(completion),
              hint: historical == null
                  ? 'Based on the planned contribution'
                  : 'Based on your actual contributions',
            ),
          const SizedBox(height: 8),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.info_outline, size: 16, color: scheme.outline),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  projection.usesReturnAssumption
                      ? 'Projection, not a promise. It assumes the '
                            '${projection.assumedAnnualReturnPercent!.toStringAsFixed(1)}% '
                            'yearly return you configured.'
                      : 'Projection, not a promise. No investment return is '
                            'assumed.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _BudgetCard extends StatelessWidget {
  const _BudgetCard({required this.snapshot, required this.onTap});

  final GoalSnapshot snapshot;
  final ValueChanged<GoalBudgetItem> onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final budget = snapshot.budget;
    final currency = snapshot.goal.currency;
    final color = Visuals.goal(snapshot.goal.category).color;
    if (budget.items.isEmpty) {
      return Text(
        'Split the budget into parts such as flights, stay and food to see '
        'where the money goes.',
        style: theme.textTheme.bodyMedium?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      );
    }
    return AppCard(
      child: Column(
        children: [
          for (final item in budget.items)
            InkWell(
              onTap: () => onTap(item),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            item.name,
                            style: theme.textTheme.titleSmall,
                          ),
                        ),
                        Text(
                          '${Money.format(item.spentMinor, currency)} of '
                          '${Money.format(item.plannedMinor, currency)}',
                          style: theme.textTheme.bodySmall,
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    AnimatedBar(
                      fraction: item.plannedMinor <= 0
                          ? 0
                          : item.spentMinor / item.plannedMinor,
                      color: item.spentMinor > item.plannedMinor
                          ? theme.colorScheme.error
                          : color,
                      height: 6,
                    ),
                  ],
                ),
              ),
            ),
          const Divider(),
          DetailRow(
            'Not yet assigned',
            Money.format(budget.unallocatedMinor, currency),
            hint:
                '${Money.format(budget.plannedMinor, currency)} of '
                '${Money.format(budget.targetMinor, currency)} is planned',
          ),
        ],
      ),
    );
  }
}

/// Latest contributions and withdrawals of a goal or savings pot.
class FundingHistoryCard extends StatelessWidget {
  const FundingHistoryCard({
    super.key,
    required this.contributions,
    required this.currency,
  });

  final List<GoalContribution> contributions;
  final String currency;

  @override
  Widget build(BuildContext context) {
    final offset = context.read<AppServices>().localOffset;
    final scheme = Theme.of(context).colorScheme;
    return AppCard(
      child: Column(
        children: [
          for (final record in contributions.reversed.take(10))
            DetailRow(
              switch (record.kind) {
                GoalContributionKind.cashContribution => 'Contribution',
                GoalContributionKind.cashWithdrawal => 'Withdrawal',
                GoalContributionKind.investmentContribution =>
                  'Investment contribution',
                GoalContributionKind.investmentWithdrawal =>
                  'Investment redemption',
              },
              Money.format(record.signedAmountMinor, currency, signed: true),
              color: Visuals.gain(record.signedAmountMinor, scheme),
              hint: [
                formatDate(record.occurredAt, offset),
                if (record.note.isNotEmpty) record.note,
              ].join(' · '),
            ),
        ],
      ),
    );
  }
}
