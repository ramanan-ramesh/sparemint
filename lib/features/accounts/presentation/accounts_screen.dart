import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../app/app_services.dart';
import '../../../core/money.dart';
import '../../../shared/widgets/components.dart';
import '../../../shared/widgets/form_sheet.dart';
import '../../../shared/widgets/store_cubit.dart';
import '../../../shared/widgets/visuals.dart';
import '../../investments/domain/investment_holding.dart';
import 'accounts_cubit.dart';
import 'holding_detail_screen.dart';
import 'instrument_detail_screen.dart';
import 'instrument_preview.dart';
import 'instrument_setup_cubit.dart';
import 'instrument_setup_screen.dart';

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
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _AddTile(
                  icon: Icons.account_balance_rounded,
                  title: 'Add bank account',
                  description: 'Savings, salary or cash',
                  onTap: () => openInstrumentSetup(
                    context,
                    kind: InstrumentKind.bankAccount,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _AddTile(
                  icon: Icons.credit_card_rounded,
                  title: 'Add credit card',
                  description: 'Track what you owe',
                  tinted: true,
                  onTap: () => openInstrumentSetup(
                    context,
                    kind: InstrumentKind.creditCard,
                  ),
                ),
              ),
            ],
          ),
          const SectionHeader('Bank accounts'),
          if (data.accounts.isEmpty)
            const _Hint(
              'Add the accounts your messages mention. The last four digits '
              'let Sparemint match alerts to the right account.',
            )
          else
            _Wallet(
              cards: [
                for (final account in data.accounts)
                  (
                    account.id,
                    InstrumentPreviewData.ofAccount(account),
                    InstrumentDetailScreen.account(account.id),
                  ),
              ],
            ),
          const SectionHeader('Credit cards'),
          if (data.cards.isEmpty)
            const _Hint(
              'Card purchases count as spending when they happen. Paying the '
              'bill later only settles what you owe.',
            )
          else
            _Wallet(
              cards: [
                for (final card in data.cards)
                  (
                    card.id,
                    InstrumentPreviewData.ofCard(card),
                    InstrumentDetailScreen.card(card.id),
                  ),
              ],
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
          if (data.hasUnknownBalance(currency)) ...[
            const SizedBox(height: 12),
            Text(
              'Balances that are not set yet are left out.',
              style: theme.textTheme.bodySmall,
            ),
          ],
        ],
      ),
    );
  }
}

/// One of the two ways into the setup.
class _AddTile extends StatelessWidget {
  const _AddTile({
    required this.icon,
    required this.title,
    required this.description,
    required this.onTap,
    this.tinted = false,
  });

  final IconData icon;
  final String title;
  final String description;
  final VoidCallback onTap;
  final bool tinted;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final ink = tinted
        ? scheme.onTertiaryContainer
        : scheme.onSecondaryContainer;
    return Semantics(
      button: true,
      child: AppCard(
        color: tinted ? scheme.tertiaryContainer : scheme.secondaryContainer,
        padding: const EdgeInsets.all(14),
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, color: ink),
                const Spacer(),
                Icon(Icons.add_rounded, color: ink),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              title,
              style: theme.textTheme.titleSmall?.copyWith(color: ink),
            ),
            Text(
              description,
              style: theme.textTheme.bodySmall?.copyWith(color: ink),
            ),
          ],
        ),
      ),
    );
  }
}

/// A row of cards to swipe through. Tapping one opens its details; a new
/// card slides into place.
class _Wallet extends StatelessWidget {
  const _Wallet({required this.cards});

  /// Id, what to draw and the screen a tap opens.
  final List<(String, InstrumentPreviewData, Widget)> cards;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final width = math.min(300.0, constraints.maxWidth * 0.82);
      final still = MediaQuery.disableAnimationsOf(context);
      return SizedBox(
        height: width / FinancialInstrumentPreview.aspectRatio + 16,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          clipBehavior: Clip.none,
          padding: const EdgeInsets.only(top: 4, bottom: 12),
          itemCount: cards.length,
          separatorBuilder: (_, _) => const SizedBox(width: 14),
          itemBuilder: (context, index) {
            final (id, data, details) = cards[index];
            return TweenAnimationBuilder<double>(
              key: ValueKey(id),
              tween: Tween(begin: still ? 1 : 0, end: 1),
              duration: const Duration(milliseconds: 420),
              curve: Curves.easeOutCubic,
              builder: (context, value, child) => Opacity(
                opacity: value,
                child: Transform.translate(
                  offset: Offset(24 * (1 - value), 0),
                  child: child,
                ),
              ),
              child: SizedBox(
                width: width,
                child: Hero(
                  tag: instrumentHeroTag(id),
                  child: FinancialInstrumentPreview(
                    data: data,
                    onTap: () => Navigator.of(
                      context,
                    ).push(MaterialPageRoute<void>(builder: (_) => details)),
                  ),
                ),
              ),
            );
          },
        ),
      );
    },
  );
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
