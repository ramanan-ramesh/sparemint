import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../app/app_services.dart';
import '../../../core/money.dart';
import '../../../shared/widgets/components.dart';
import '../../../shared/widgets/form_sheet.dart';
import '../../../shared/widgets/store_cubit.dart';
import '../../../shared/widgets/visuals.dart';
import '../../events/domain/financial_event_type.dart';
import '../domain/bank_account.dart';
import '../domain/credit_card.dart';
import '../domain/instrument_identifier.dart';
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
                    flippable: true,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              active
                  ? 'Tap the card to turn it over.'
                  : 'Inactive: kept for history, not matched to new alerts '
                        'and left out of totals.',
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
                if (card != null) ...[
                  FilledButton.tonalIcon(
                    onPressed: () => _recordPayment(context, card, data),
                    icon: const Icon(Icons.credit_score_rounded),
                    label: const Text('Record payment'),
                  ),
                  FilledButton.tonalIcon(
                    onPressed: () => _addStatement(context, card),
                    icon: const Icon(Icons.receipt_long_outlined),
                    label: const Text('Add statement'),
                  ),
                ],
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
                    ? _accountRows(context, account)
                    : _cardRows(context, card!, data),
              ),
            ),
          ],
        );
      },
    ),
  );

  static String _status(BalanceStatus status) => switch (status) {
    BalanceStatus.known => 'Exact',
    BalanceStatus.estimated => 'Estimated',
    BalanceStatus.unknown => 'Not set',
  };

  List<Widget> _accountRows(BuildContext context, BankAccount account) {
    final offset = context.read<AppServices>().localOffset;
    final updated = account.balanceUpdatedAt;
    return [
      DetailRow('Name', account.name),
      if (account.institution.isNotEmpty)
        DetailRow('Bank', account.institution),
      if (account.identifier != null)
        DetailRow('Account number', account.identifier!.masked),
      DetailRow('Type', account.kind.label),
      DetailRow(
        'Balance',
        account.hasKnownBalance
            ? Money.format(account.balanceMinor, account.currency)
            : 'Not set',
        hint: [
          _status(account.balanceStatus),
          if (updated != null) 'entered ${formatDate(updated, offset)}',
        ].join(', '),
      ),
    ];
  }

  List<Widget> _cardRows(
    BuildContext context,
    CreditCard card,
    AccountsData data,
  ) {
    final theme = Theme.of(context);
    final services = context.read<AppServices>();
    final statement = data.statementOf(card.id);
    final limit = card.creditLimitMinor;
    final nextStatement = card.billingCycle.nextStatementDate(
      services.localNow,
    );
    final nextDue = card.billingCycle.nextDueDate(services.localNow);
    return [
      DetailRow('Card name', card.name),
      if (card.issuer.isNotEmpty) DetailRow('Issuer', card.issuer),
      if (card.identifier != null)
        DetailRow('Card number', card.identifier!.masked),
      DetailRow(
        'Owed',
        card.hasKnownBalance
            ? Money.format(card.outstandingMinor, card.currency)
            : 'Not set',
        hint: _status(card.balanceStatus),
      ),
      if (limit != null && limit > 0) ...[
        DetailRow('Credit limit', Money.format(limit, card.currency)),
        if (card.hasKnownBalance)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: AnimatedBar(
              fraction: card.outstandingMinor / limit,
              color: theme.colorScheme.tertiary,
              height: 6,
            ),
          ),
      ],
      DetailRow(
        'Billing cycle',
        card.billingCycle.isConfigured
            ? 'Day ${card.billingCycle.statementDay} → '
                  'day ${card.billingCycle.paymentDueDay}'
            : 'Not set up',
        hint: nextStatement == null || nextDue == null
            ? null
            : 'Next statement ${formatDay(nextStatement, Duration.zero)}, '
                  'next due ${formatDay(nextDue, Duration.zero)}',
      ),
      if (statement != null)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Row(
            children: [
              StatusChip(
                switch (statement.statusAt(data.nowUtc)) {
                  StatementStatus.paid => 'Statement paid',
                  StatementStatus.partiallyPaid => 'Partly paid',
                  StatementStatus.overdue => 'Overdue',
                  StatementStatus.open => 'Statement open',
                },
                switch (statement.statusAt(data.nowUtc)) {
                  StatementStatus.paid => const Color(0xFF2E7D32),
                  StatementStatus.overdue => theme.colorScheme.error,
                  _ => const Color(0xFFEF6C00),
                },
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  statement.isSettled
                      ? Money.format(
                          statement.totalDueMinor,
                          statement.currency,
                        )
                      : '${Money.format(statement.remainingMinor, statement.currency)} '
                            'due ${formatDay(statement.dueDate, services.localOffset)}',
                  style: theme.textTheme.bodySmall,
                ),
              ),
            ],
          ),
        ),
    ];
  }

  Future<void> _setActive(BuildContext context, bool active) async {
    final services = context.read<AppServices>();
    if (!active) {
      final confirmed = await confirm(
        context,
        title: 'Deactivate?',
        message:
            'It stays in your wallet and past totals stay as they are. New '
            'alerts are no longer matched to it and it is left out of your '
            'totals.',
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
          'Past totals, goals and investments stay as they are. New alerts '
          'for it will show up as "not linked".',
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

  static Future<void> _addStatement(
    BuildContext context,
    CreditCard card,
  ) async {
    final services = context.read<AppServices>();
    final values = await showFormSheet(
      context,
      title: 'Add statement',
      description:
          'A statement only says what is due. Purchases and payments are '
          'tracked on their own.',
      fields: [
        DateSpec(
          'statementDate',
          'Statement date',
          required: true,
          initial: services.localNow,
        ),
        const DateSpec('dueDate', 'Due date', required: true),
        AmountSpec('total', 'Total due', currency: card.currency),
        AmountSpec(
          'minimum',
          'Minimum due',
          currency: card.currency,
          required: false,
        ),
      ],
    );
    if (values == null || !context.mounted) return;
    final due = values['dueDate']! as DateTime;
    await runAction(
      context,
      () => services.accounts.saveStatement(
        CreditCardStatement(
          id: services.ids.newId('stmt-'),
          creditCardId: card.id,
          statementDate: (values['statementDate']! as DateTime).subtract(
            services.localOffset,
          ),
          dueDate: DateTime.utc(
            due.year,
            due.month,
            due.day,
            23,
            59,
          ).subtract(services.localOffset),
          totalDueMinor: values['total']! as int,
          minimumDueMinor: values['minimum'] as int? ?? 0,
          currency: card.currency,
        ),
      ),
    );
  }

  static Future<void> _recordPayment(
    BuildContext context,
    CreditCard card,
    AccountsData data,
  ) async {
    final services = context.read<AppServices>();
    final accounts = data.accounts
        .where((account) => account.currency == card.currency)
        .toList();
    final values = await showFormSheet(
      context,
      title: 'Record card payment',
      description:
          'Paying the bill reduces what you owe. It is not counted as '
          'spending again.',
      fields: [
        AmountSpec(
          'amount',
          'Amount paid',
          currency: card.currency,
          initialMinor: data.statementOf(card.id)?.remainingMinor,
        ),
        ChoiceSpec<String>(
          'account',
          'Paid from',
          options: {for (final account in accounts) account.id: account.label},
          initial: accounts.firstOrNull?.id,
        ),
        DateSpec('date', 'Date', initial: services.localNow),
      ],
    );
    if (values == null || !context.mounted) return;
    await runAction(
      context,
      () => services.review.recordManual(
        type: FinancialEventType.creditCardBillPayment,
        amountMinor: values['amount']! as int,
        currency: card.currency,
        accountId: values['account'] as String?,
        creditCardId: card.id,
        at: services.instantFor(values['date'] as DateTime?),
      ),
      success: 'Payment recorded',
    );
  }
}
