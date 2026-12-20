import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';

import '../../../app/app_services.dart';
import '../../../core/money.dart';
import '../../../shared/widgets/components.dart';
import '../../../shared/widgets/store_cubit.dart';
import '../../../shared/widgets/visuals.dart';
import '../application/goal_service.dart';
import '../domain/goal_funding_records.dart';
import 'goal_detail_screen.dart';
import 'goals_cubit.dart';

/// A general savings pot: balance, contributions and, kept apart from
/// them, the returns of linked investments.
class SavingsDetailScreen extends StatelessWidget {
  const SavingsDetailScreen({super.key, required this.savingsId});

  final String savingsId;

  @override
  Widget build(BuildContext context) => LoadView<GoalsCubit, GoalsData>(
    builder: (context, data) {
      final snapshot = data.savings(savingsId);
      if (snapshot == null) {
        return Scaffold(
          appBar: AppBar(),
          body: const Center(child: Text('This savings pot was removed.')),
        );
      }
      return _SavingsView(data: data, snapshot: snapshot);
    },
  );
}

class _SavingsView extends StatelessWidget {
  const _SavingsView({required this.data, required this.snapshot});

  final GoalsData data;
  final SavingsSnapshot snapshot;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final pot = snapshot.allocation;
    final owner = FundingOwner.savings(pot.id);
    final offset = context.read<AppServices>().localOffset;
    String money(int minor, {bool signed = false}) =>
        Money.format(minor, pot.currency, signed: signed, whole: true);
    final history = snapshot.history;
    final recent = history.length > 8
        ? history.sublist(history.length - 8)
        : history;

    return Scaffold(
      appBar: AppBar(title: Text(pot.name)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          AppCard(
            color: scheme.secondaryContainer,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Balance', style: theme.textTheme.labelLarge),
                const SizedBox(height: 4),
                Text(
                  money(snapshot.balanceMinor),
                  style: theme.textTheme.headlineMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  [
                    'No target and no deadline',
                    if (data.accounts.any(
                      (account) => account.id == pot.linkedAccountId,
                    ))
                      'kept in ${data.accounts.firstWhere((account) => account.id == pot.linkedAccountId).label}',
                  ].join(' · '),
                  style: theme.textTheme.bodySmall,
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
                    FundingActions.contribute(context, owner, pot.currency),
                icon: const Icon(Icons.add),
                label: const Text('Add money'),
              ),
              FilledButton.tonalIcon(
                onPressed: () => FundingActions.linkInvestment(
                  context,
                  owner,
                  pot.currency,
                  data,
                  snapshot.linkedInvestments,
                ),
                icon: const Icon(Icons.link),
                label: const Text('Link investment'),
              ),
              if (snapshot.cashBalanceMinor > 0)
                OutlinedButton.icon(
                  onPressed: () => FundingActions.withdraw(
                    context,
                    owner,
                    pot.currency,
                    snapshot.cashBalanceMinor,
                  ),
                  icon: const Icon(Icons.remove),
                  label: const Text('Withdraw'),
                ),
            ],
          ),
          const SectionHeader('What it is made of'),
          AppCard(
            child: Column(
              children: [
                DetailRow('Cash set aside', money(snapshot.cashBalanceMinor)),
                DetailRow(
                  'Linked investments',
                  money(snapshot.investmentValueMinor),
                  hint: 'Current market value',
                ),
                const Divider(),
                DetailRow(
                  'Your contributions',
                  money(snapshot.contributedMinor),
                ),
                DetailRow(
                  'Investment returns',
                  money(snapshot.investmentReturnsMinor, signed: true),
                  color: Visuals.gain(snapshot.investmentReturnsMinor, scheme),
                  hint: 'Growth, shown apart from what you put in',
                ),
              ],
            ),
          ),
          if (snapshot.linkedInvestments.isNotEmpty) ...[
            const SectionHeader('Linked investments'),
            AppCard(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(
                children: [
                  for (final link in snapshot.linkedInvestments)
                    ListTile(
                      title: Text(link.holdingName),
                      subtitle: Text(
                        '${(link.fraction * 100).toStringAsFixed(1)}% of the '
                        'holding',
                      ),
                      trailing: Text(
                        money(link.marketValueMinor),
                        style: theme.textTheme.titleSmall,
                      ),
                      onTap: () => FundingActions.editLink(context, link),
                    ),
                ],
              ),
            ),
          ],
          if (recent.length > 1) ...[
            const SectionHeader('Contributions over time'),
            AppCard(
              child: BarChart(
                color: scheme.secondary,
                height: 120,
                data: [
                  for (final point in recent)
                    BarDatum(
                      DateFormat.MMMd().format(point.at.add(offset)),
                      point.contributedMinor,
                    ),
                ],
              ),
            ),
          ],
          if (snapshot.contributions.isNotEmpty) ...[
            const SectionHeader('History'),
            FundingHistoryCard(
              contributions: snapshot.contributions,
              currency: pot.currency,
            ),
          ],
          if (pot.notes.isNotEmpty) ...[
            const SectionHeader('Notes'),
            Text(pot.notes),
          ],
        ],
      ),
    );
  }
}
