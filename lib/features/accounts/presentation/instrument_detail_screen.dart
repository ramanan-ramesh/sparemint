import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../app/app_services.dart';
import '../../../shared/widgets/components.dart';
import '../../../shared/widgets/store_cubit.dart';
import '../../../shared/widgets/visuals.dart';
import '../domain/bank_account.dart';
import '../domain/credit_card.dart';
import 'accounts_cubit.dart';
import 'instrument_preview.dart';
import 'instrument_setup_cubit.dart';
import 'instrument_setup_screen.dart';

/// The tag shared by a card in the wallet and on its detail screen.
String instrumentHeroTag(String id) => 'instrument-$id';

/// One bank account or credit card: its card, its details and what can be
/// done with it.
class InstrumentDetailScreen extends StatelessWidget {
  const InstrumentDetailScreen.account(this.id, {super.key})
    : kind = InstrumentKind.bankAccount;

  const InstrumentDetailScreen.card(this.id, {super.key})
    : kind = InstrumentKind.creditCard;

  final InstrumentKind kind;
  final String id;

  bool get _isBank => kind == InstrumentKind.bankAccount;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(_isBank ? 'Bank account' : 'Credit card')),
    body: LoadView<AccountsCubit, AccountsData>(
      builder: (context, data) {
        final account = _isBank
            ? data.accounts.where((account) => account.id == id).firstOrNull
            : null;
        final card = _isBank
            ? null
            : data.cards.where((card) => card.id == id).firstOrNull;
        if (account == null && card == null) return const SizedBox.shrink();
        final theme = Theme.of(context);
        final active = account?.isActive ?? card!.isActive;
        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
          children: [
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Hero(
                  tag: instrumentHeroTag(id),
                  child: FinancialInstrumentPreview(
                    data: account != null
                        ? InstrumentPreviewData.ofAccount(account)
                        : InstrumentPreviewData.ofCard(card!),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              active
                  ? 'Alerts that name these last 4 digits are matched to it. '
                        'Only the last 4 digits are kept.'
                  : 'Inactive: kept for history and no longer matched to new '
                        'alerts.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  onPressed: () => openInstrumentSetup(
                    context,
                    kind: kind,
                    account: account,
                    card: card,
                  ),
                  icon: const Icon(Icons.edit_outlined),
                  label: const Text('Edit'),
                ),
                OutlinedButton.icon(
                  onPressed: () => _setActive(context, !active),
                  icon: Icon(
                    active
                        ? Icons.pause_circle_outline_rounded
                        : Icons.play_circle_outline_rounded,
                  ),
                  label: Text(active ? 'Deactivate' : 'Reactivate'),
                ),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: theme.colorScheme.error,
                  ),
                  onPressed: () =>
                      _delete(context, account?.name ?? card!.name),
                  icon: const Icon(Icons.delete_outline_rounded),
                  label: const Text('Delete'),
                ),
              ],
            ),
            const SizedBox(height: 16),
            AppCard(
              child: Column(
                children: account != null
                    ? _accountRows(account)
                    : _cardRows(card!),
              ),
            ),
          ],
        );
      },
    ),
  );

  List<Widget> _accountRows(BankAccount account) => [
    DetailRow('Name', account.name),
    if (account.institution.isNotEmpty) DetailRow('Bank', account.institution),
    if (account.identifier != null)
      DetailRow('Account number', account.identifier!.masked),
    DetailRow('Type', account.kind.label),
    DetailRow('Currency', account.currency),
  ];

  List<Widget> _cardRows(CreditCard card) => [
    DetailRow('Card name', card.name),
    if (card.issuer.isNotEmpty) DetailRow('Issuer', card.issuer),
    if (card.identifier != null)
      DetailRow('Card number', card.identifier!.masked),
    DetailRow('Currency', card.currency),
  ];

  Future<void> _setActive(BuildContext context, bool active) async {
    final services = context.read<AppServices>();
    if (!active) {
      final confirmed = await confirm(
        context,
        title: 'Deactivate?',
        message:
            'It stays in your wallet and what you spent with it stays '
            'counted. New alerts are no longer matched to it.',
        action: 'Deactivate',
      );
      if (!confirmed || !context.mounted) return;
    }
    final now = services.clock.nowUtc();
    await runAction(
      context,
      () => _isBank
          ? services.accounts.updateAccount(
              id,
              (current) => current.copyWith(isActive: active, updatedAt: now),
            )
          : services.accounts.updateCard(
              id,
              (current) => current.copyWith(isActive: active, updatedAt: now),
            ),
    );
  }

  Future<void> _delete(BuildContext context, String name) async {
    final services = context.read<AppServices>();
    final confirmed = await confirm(
      context,
      title: 'Delete $name?',
      message:
          'What you spent with it stays counted. New alerts for it will '
          'wait for you instead of being categorised by themselves.',
      action: 'Delete',
    );
    if (!confirmed || !context.mounted) return;
    final deleted = await runAction(
      context,
      () => _isBank
          ? services.accounts.deleteAccount(id)
          : services.accounts.deleteCard(id),
    );
    if (deleted && context.mounted) Navigator.of(context).pop();
  }
}
