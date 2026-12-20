import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../app/app_services.dart';
import '../../../core/money.dart';
import '../../../shared/widgets/components.dart';
import '../../../shared/widgets/form_sheet.dart';
import '../../../shared/widgets/store_cubit.dart';
import '../../../shared/widgets/visuals.dart';
import '../../events/domain/financial_event_type.dart';
import '../../investments/domain/investment_holding.dart';
import '../domain/bank_account.dart';
import '../domain/credit_card.dart';
import 'accounts_cubit.dart';
import 'holding_detail_screen.dart';

/// Bank accounts, credit cards and investments in one place.
class AccountsScreen extends StatelessWidget {
  const AccountsScreen({super.key});

  @override
  Widget build(BuildContext context) => LoadView<AccountsCubit, AccountsData>(
    builder: (context, data) {
      final currency = data.primaryCurrency;
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
        children: [
          _NetCard(data: data, currency: currency),
          SectionHeader(
            'Bank accounts',
            trailing: IconButton(
              tooltip: 'Add bank account',
              icon: const Icon(Icons.add_circle_outline),
              onPressed: () => _editAccount(context, null),
            ),
          ),
          if (data.accounts.isEmpty)
            const _Hint(
              'Add the accounts your messages mention. The last four digits '
              'let Sparemint match alerts to the right account.',
            ),
          for (final account in data.accounts)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: AppCard(
                padding: const EdgeInsets.fromLTRB(16, 8, 4, 8),
                child: Row(
                  children: [
                    Icon(
                      account.kind == AccountKind.cashWallet
                          ? Icons.payments_rounded
                          : Icons.account_balance_rounded,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            account.label,
                            style: Theme.of(context).textTheme.titleSmall,
                          ),
                          if (account.institution.isNotEmpty)
                            Text(
                              account.institution,
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                        ],
                      ),
                    ),
                    Text(
                      Money.format(account.balanceMinor, account.currency),
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    PopupMenuButton<String>(
                      onSelected: (action) => action == 'edit'
                          ? _editAccount(context, account)
                          : _deleteAccount(context, account),
                      itemBuilder: (context) => const [
                        PopupMenuItem(value: 'edit', child: Text('Edit')),
                        PopupMenuItem(value: 'delete', child: Text('Remove')),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          SectionHeader(
            'Credit cards',
            trailing: IconButton(
              tooltip: 'Add credit card',
              icon: const Icon(Icons.add_circle_outline),
              onPressed: () => _editCard(context, null),
            ),
          ),
          if (data.cards.isEmpty)
            const _Hint(
              'Card purchases count as spending when they happen. Paying the '
              'bill later only settles what you owe.',
            ),
          for (final card in data.cards)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: _CardTile(card: card, data: data),
            ),
          SectionHeader(
            'Investments',
            trailing: IconButton(
              tooltip: 'Add investment',
              icon: const Icon(Icons.add_circle_outline),
              onPressed: () => _addHolding(context, data),
            ),
          ),
          if (data.portfolio.holdings.isEmpty)
            const _Hint(
              'Track funds, stocks, deposits and gold. Holdings can stay '
              'independent or be linked to a goal.',
            ),
          for (final holding in data.portfolio.holdings)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: _HoldingTile(holding: holding),
            ),
        ],
      );
    },
  );

  static Future<void> _editAccount(
    BuildContext context,
    BankAccount? account,
  ) async {
    final services = context.read<AppServices>();
    final currency = account?.currency ?? Money.defaultCurrency;
    final values = await showFormSheet(
      context,
      title: account == null ? 'Add bank account' : 'Edit bank account',
      fields: [
        TextSpec('name', 'Name', initial: account?.name ?? '', required: true),
        TextSpec('institution', 'Bank', initial: account?.institution ?? ''),
        TextSpec(
          'last4',
          'Last 4 digits',
          initial: account?.last4 ?? '',
          hint: 'As shown in alerts, for example 1234',
        ),
        ChoiceSpec<AccountKind>(
          'kind',
          'Type',
          required: true,
          initial: account?.kind ?? AccountKind.savings,
          options: const {
            AccountKind.savings: 'Savings',
            AccountKind.current: 'Current',
            AccountKind.salary: 'Salary',
            AccountKind.cashWallet: 'Cash',
          },
        ),
        if (account == null)
          ChoiceSpec<String>(
            'currency',
            'Currency',
            required: true,
            initial: currency,
            options: supportedCurrencies,
          ),
        AmountSpec(
          'balance',
          account == null ? 'Current balance' : 'Balance',
          currency: currency,
          initialMinor: account?.balanceMinor ?? 0,
          allowZero: true,
          showSymbol: account != null,
        ),
      ],
    );
    if (values == null || !context.mounted) return;
    await runAction(
      context,
      () => services.accounts.saveAccount(
        BankAccount(
          id: account?.id ?? services.ids.newId('acc-'),
          name: (values['name']! as String).trim(),
          institution: (values['institution'] as String? ?? '').trim(),
          last4: _last4(values['last4'] as String?),
          kind: values['kind']! as AccountKind,
          currency: values['currency'] as String? ?? currency,
          balanceMinor: values['balance'] as int? ?? 0,
          createdAt: account?.createdAt ?? services.clock.nowUtc(),
        ),
      ),
    );
  }

  static String _last4(String? input) {
    final digits = (input ?? '').replaceAll(RegExp(r'\D'), '');
    return digits.length > 4 ? digits.substring(digits.length - 4) : digits;
  }

  static Future<void> _deleteAccount(
    BuildContext context,
    BankAccount account,
  ) async {
    final services = context.read<AppServices>();
    final confirmed = await confirm(
      context,
      title: 'Remove ${account.name}?',
      message:
          'Past aggregates stay as they are. New alerts for this account '
          'will show up as "not linked".',
      action: 'Remove',
    );
    if (!confirmed || !context.mounted) return;
    await runAction(context, () => services.accounts.deleteAccount(account.id));
  }

  static Future<void> _editCard(BuildContext context, CreditCard? card) async {
    final services = context.read<AppServices>();
    final currency = card?.currency ?? Money.defaultCurrency;
    final values = await showFormSheet(
      context,
      title: card == null ? 'Add credit card' : 'Edit credit card',
      fields: [
        TextSpec('name', 'Name', initial: card?.name ?? '', required: true),
        TextSpec(
          'issuer',
          'Issuer',
          initial: card?.issuer ?? '',
          hint: 'For example HDFC. Used to recognise bill payments',
        ),
        TextSpec('last4', 'Last 4 digits', initial: card?.last4 ?? ''),
        if (card == null)
          ChoiceSpec<String>(
            'currency',
            'Currency',
            required: true,
            initial: currency,
            options: supportedCurrencies,
          ),
        AmountSpec(
          'outstanding',
          'Amount currently owed',
          currency: currency,
          initialMinor: card?.outstandingMinor ?? 0,
          allowZero: true,
          showSymbol: card != null,
        ),
        AmountSpec(
          'limit',
          'Credit limit',
          currency: currency,
          initialMinor: card?.creditLimitMinor,
          required: false,
          showSymbol: card != null,
        ),
      ],
    );
    if (values == null || !context.mounted) return;
    await runAction(
      context,
      () => services.accounts.saveCard(
        CreditCard(
          id: card?.id ?? services.ids.newId('card-'),
          name: (values['name']! as String).trim(),
          issuer: (values['issuer'] as String? ?? '').trim(),
          last4: _last4(values['last4'] as String?),
          currency: values['currency'] as String? ?? currency,
          outstandingMinor: values['outstanding'] as int? ?? 0,
          creditLimitMinor: values['limit'] as int?,
          createdAt: card?.createdAt ?? services.clock.nowUtc(),
        ),
      ),
    );
  }

  static Future<void> _addHolding(
    BuildContext context,
    AccountsData data,
  ) async {
    final services = context.read<AppServices>();
    const currency = Money.defaultCurrency;
    final values = await showFormSheet(
      context,
      title: 'Add investment',
      description:
          'Enter what you already hold. This opening position is not '
          'counted as a new contribution.',
      fields: [
        const TextSpec('name', 'Name', required: true),
        ChoiceSpec<InvestmentType>(
          'type',
          'Type',
          required: true,
          initial: InvestmentType.mutualFund,
          options: {for (final type in InvestmentType.values) type: type.label},
        ),
        const ChoiceSpec<String>(
          'currency',
          'Currency',
          required: true,
          initial: currency,
          options: supportedCurrencies,
        ),
        const NumberSpec('units', 'Units held'),
        const AmountSpec(
          'invested',
          'Invested so far',
          currency: currency,
          required: false,
          allowZero: true,
          showSymbol: false,
        ),
        const AmountSpec(
          'value',
          'Current value',
          currency: currency,
          required: false,
          allowZero: true,
          showSymbol: false,
        ),
        ChoiceSpec<String>(
          'dividendAccount',
          'Dividends are paid into',
          options: {
            for (final account in data.accounts) account.id: account.label,
          },
        ),
      ],
    );
    if (values == null || !context.mounted) return;
    await runAction(
      context,
      () => services.investments.createHolding(
        name: values['name']! as String,
        type: values['type']! as InvestmentType,
        currency: values['currency']! as String,
        units: values['units'] as double? ?? 0,
        investedMinor: values['invested'] as int? ?? 0,
        currentValueMinor: values['value'] as int?,
        dividendAccountId: values['dividendAccount'] as String?,
      ),
    );
  }
}

class _Hint extends StatelessWidget {
  const _Hint(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Text(
      text,
      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    ),
  );
}

class _NetCard extends StatelessWidget {
  const _NetCard({required this.data, required this.currency});

  final AccountsData data;
  final String currency;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AppCard(
      color: theme.colorScheme.primaryContainer,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Net position', style: theme.textTheme.labelLarge),
          const SizedBox(height: 4),
          Text(
            Money.format(data.netMinor(currency), currency, whole: true),
            style: theme.textTheme.headlineMedium?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: StatTile(
                  label: 'Cash & bank',
                  value: Money.format(
                    data.cashMinor(currency),
                    currency,
                    compact: true,
                  ),
                ),
              ),
              Expanded(
                child: StatTile(
                  label: 'Investments',
                  value: Money.format(
                    data.investedValueMinor(currency),
                    currency,
                    compact: true,
                  ),
                ),
              ),
              Expanded(
                child: StatTile(
                  label: 'Owed on cards',
                  value: Money.format(
                    data.outstandingMinor(currency),
                    currency,
                    compact: true,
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

class _CardTile extends StatelessWidget {
  const _CardTile({required this.card, required this.data});

  final CreditCard card;
  final AccountsData data;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final statement = data.statementOf(card.id);
    final limit = card.creditLimitMinor;
    return AppCard(
      padding: const EdgeInsets.fromLTRB(16, 8, 4, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.credit_card_rounded),
              const SizedBox(width: 12),
              Expanded(
                child: Text(card.label, style: theme.textTheme.titleSmall),
              ),
              Text(
                Money.format(card.outstandingMinor, card.currency),
                style: theme.textTheme.titleMedium,
              ),
              PopupMenuButton<String>(
                onSelected: (action) => _onAction(context, action),
                itemBuilder: (context) => const [
                  PopupMenuItem(value: 'pay', child: Text('Record payment')),
                  PopupMenuItem(
                    value: 'statement',
                    child: Text('Add statement'),
                  ),
                  PopupMenuItem(value: 'edit', child: Text('Edit')),
                  PopupMenuItem(value: 'delete', child: Text('Remove')),
                ],
              ),
            ],
          ),
          if (limit != null && limit > 0)
            Padding(
              padding: const EdgeInsets.only(right: 12, top: 4),
              child: AnimatedBar(
                fraction: card.outstandingMinor / limit,
                color: theme.colorScheme.tertiary,
                height: 6,
              ),
            ),
          if (statement != null)
            Padding(
              padding: const EdgeInsets.only(right: 12, top: 10),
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
                                'due ${formatDay(statement.dueDate, context.read<AppServices>().localOffset)}',
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _onAction(BuildContext context, String action) async {
    final services = context.read<AppServices>();
    switch (action) {
      case 'edit':
        await AccountsScreen._editCard(context, card);
      case 'delete':
        final confirmed = await confirm(
          context,
          title: 'Remove ${card.name}?',
          message: 'Past aggregates stay as they are.',
          action: 'Remove',
        );
        if (!confirmed || !context.mounted) return;
        await runAction(context, () => services.accounts.deleteCard(card.id));
      case 'statement':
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
      case 'pay':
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
              options: {
                for (final account in accounts) account.id: account.label,
              },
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
}

class _HoldingTile extends StatelessWidget {
  const _HoldingTile({required this.holding});

  final InvestmentHolding holding;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final gain = holding.unrealizedGainMinor;
    return AppCard(
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => HoldingDetailScreen(
            services: context.read<AppServices>(),
            holdingId: holding.id,
          ),
        ),
      ),
      child: Row(
        children: [
          Icon(Visuals.investment(holding.type)),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(holding.name, style: theme.textTheme.titleSmall),
                Text(holding.type.label, style: theme.textTheme.bodySmall),
              ],
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                Money.format(holding.currentValueMinor, holding.currency),
                style: theme.textTheme.titleMedium,
              ),
              Text(
                Money.format(gain, holding.currency, signed: true),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: Visuals.gain(gain, theme.colorScheme),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
