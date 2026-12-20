import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../app/app_services.dart';
import '../../../core/money.dart';
import '../../../shared/widgets/components.dart';
import '../../../shared/widgets/form_sheet.dart';
import '../../../shared/widgets/store_cubit.dart';
import '../../../shared/widgets/visuals.dart';
import '../../goals/domain/goal_funding_records.dart';
import '../../investments/domain/investment_holding.dart';
import 'accounts_cubit.dart';

/// One holding: value, actual returns, dividends, valuation history and
/// the goals it is linked to.
class HoldingDetailScreen extends StatelessWidget {
  const HoldingDetailScreen({
    super.key,
    required this.services,
    required this.holdingId,
  });

  final AppServices services;
  final String holdingId;

  @override
  Widget build(BuildContext context) => BlocProvider(
    create: (_) => HoldingCubit(services, holdingId),
    child: LoadView<HoldingCubit, HoldingData>(
      builder: (context, data) {
        final holding = data.holding;
        if (holding == null) {
          return Scaffold(
            appBar: AppBar(),
            body: const Center(child: Text('This holding was removed.')),
          );
        }
        return _HoldingView(services: services, data: data, holding: holding);
      },
    ),
  );
}

class _HoldingView extends StatelessWidget {
  const _HoldingView({
    required this.services,
    required this.data,
    required this.holding,
  });

  final AppServices services;
  final HoldingData data;
  final InvestmentHolding holding;

  String _money(int minor, {bool signed = false}) =>
      Money.format(minor, holding.currency, signed: signed);

  Map<String, String> get _accountOptions => {
    for (final account in data.accounts)
      if (account.currency == holding.currency) account.id: account.label,
  };

  Map<String, String> get _unitLinks => {
    for (final link in data.links)
      if (link.allocation.basis == AllocationBasis.units)
        link.allocation.id: '${link.ownerName} (${link.share})',
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final percent = holding.returnPercent;
    return Scaffold(
      appBar: AppBar(
        title: Text(holding.name),
        actions: [
          PopupMenuButton<String>(
            onSelected: (action) =>
                action == 'edit' ? _edit(context) : _delete(context),
            itemBuilder: (context) => const [
              PopupMenuItem(value: 'edit', child: Text('Edit')),
              PopupMenuItem(value: 'delete', child: Text('Remove')),
            ],
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          AppCard(
            color: scheme.primaryContainer,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Visuals.investment(holding.type)),
                    const SizedBox(width: 8),
                    Text(holding.type.label, style: theme.textTheme.labelLarge),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  _money(holding.currentValueMinor),
                  style: theme.textTheme.headlineMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  [
                    if (holding.units > 0)
                      '${holding.units.toStringAsFixed(3)} units',
                    if (holding.valuationDate != null)
                      'valued ${formatDate(holding.valuationDate!, services.localOffset)}',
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
              FilledButton.tonalIcon(
                onPressed: () => _buy(context),
                icon: const Icon(Icons.add),
                label: const Text('Buy'),
              ),
              FilledButton.tonalIcon(
                onPressed: () => _sell(context),
                icon: const Icon(Icons.remove),
                label: const Text('Sell'),
              ),
              FilledButton.tonalIcon(
                onPressed: () => _dividend(context),
                icon: const Icon(Icons.paid_outlined),
                label: const Text('Dividend'),
              ),
              FilledButton.tonalIcon(
                onPressed: () => _revalue(context),
                icon: const Icon(Icons.refresh),
                label: const Text('Update value'),
              ),
            ],
          ),
          const SectionHeader('Actual performance'),
          AppCard(
            child: Column(
              children: [
                DetailRow(
                  'Invested (cost basis)',
                  _money(holding.costBasisMinor),
                ),
                DetailRow(
                  'Unrealised gain',
                  _money(holding.unrealizedGainMinor, signed: true),
                  color: Visuals.gain(holding.unrealizedGainMinor, scheme),
                  hint: 'Appreciation is not income until it is realised',
                ),
                DetailRow(
                  'Realised gain',
                  _money(holding.realizedGainMinor, signed: true),
                  color: Visuals.gain(holding.realizedGainMinor, scheme),
                ),
                DetailRow(
                  'Dividends paid out',
                  _money(holding.dividendsCashMinor),
                ),
                DetailRow(
                  'Dividends reinvested',
                  _money(holding.dividendsReinvestedMinor),
                  hint: 'Already part of the current value',
                ),
                const Divider(),
                DetailRow(
                  'Total return',
                  percent == null
                      ? _money(holding.totalReturnMinor, signed: true)
                      : '${_money(holding.totalReturnMinor, signed: true)} '
                            '(${percent.toStringAsFixed(1)}%)',
                  color: Visuals.gain(holding.totalReturnMinor, scheme),
                ),
              ],
            ),
          ),
          if (data.links.isNotEmpty) ...[
            const SectionHeader('Linked to'),
            AppCard(
              child: Column(
                children: [
                  for (final link in data.links)
                    DetailRow(
                      link.ownerName,
                      Money.format(
                        link.valueMinor,
                        holding.currency,
                        whole: true,
                      ),
                      hint: link.share,
                    ),
                ],
              ),
            ),
          ],
          if (data.dividends.isNotEmpty) ...[
            const SectionHeader('Dividends'),
            AppCard(
              child: Column(
                children: [
                  for (final dividend in data.dividends.take(12))
                    DetailRow(
                      formatDate(dividend.date, services.localOffset),
                      _money(dividend.amountMinor),
                      hint: dividend.reinvested
                          ? 'Reinvested'
                          : 'Paid into ${data.accounts.where((a) => a.id == dividend.accountId).firstOrNull?.label ?? 'an unlinked account'}',
                    ),
                ],
              ),
            ),
          ],
          const SectionHeader('Valuation history'),
          AppCard(
            child: Column(
              children: [
                for (final valuation in data.valuations.reversed.take(8))
                  DetailRow(
                    formatDate(valuation.date, services.localOffset),
                    _money(valuation.valueMinor),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _buy(BuildContext context) async {
    final values = await showFormSheet(
      context,
      title: 'Buy ${holding.name}',
      description: 'A contribution is an asset movement, not spending.',
      fields: [
        AmountSpec('amount', 'Amount invested', currency: holding.currency),
        const NumberSpec('units', 'Units bought'),
        DateSpec('date', 'Date', initial: services.localNow),
        ChoiceSpec<String>('account', 'Paid from', options: _accountOptions),
        if (_unitLinks.isNotEmpty)
          ChoiceSpec<String>(
            'link',
            'Add the units to',
            options: _unitLinks,
            noneLabel: 'Not for a goal',
          ),
      ],
    );
    if (values == null || !context.mounted) return;
    await runAction(
      context,
      () => services.investments.contribute(
        holding.id,
        values['amount']! as int,
        units: values['units'] as double?,
        at: services.instantFor(values['date'] as DateTime?),
        fromAccountId: values['account'] as String?,
        allocationId: values['link'] as String?,
      ),
      success: 'Contribution recorded',
    );
  }

  Future<void> _sell(BuildContext context) async {
    final values = await showFormSheet(
      context,
      title: 'Sell ${holding.name}',
      description:
          'The gain is the proceeds minus the average cost of what you sell.',
      fields: [
        AmountSpec('amount', 'Proceeds', currency: holding.currency),
        const NumberSpec('units', 'Units sold'),
        DateSpec('date', 'Date', initial: services.localNow),
        ChoiceSpec<String>('account', 'Paid into', options: _accountOptions),
        if (_unitLinks.isNotEmpty)
          ChoiceSpec<String>(
            'link',
            'Take the units from',
            options: _unitLinks,
            noneLabel: 'Units no goal owns',
          ),
      ],
    );
    if (values == null || !context.mounted) return;
    await runAction(
      context,
      () => services.investments.withdraw(
        holding.id,
        values['amount']! as int,
        units: values['units'] as double?,
        at: services.instantFor(values['date'] as DateTime?),
        toAccountId: values['account'] as String?,
        fromAllocationId: values['link'] as String?,
      ),
      success: 'Redemption recorded',
    );
  }

  Future<void> _dividend(BuildContext context) async {
    final values = await showFormSheet(
      context,
      title: 'Record dividend',
      fields: [
        AmountSpec('amount', 'Dividend', currency: holding.currency),
        DateSpec('date', 'Date', initial: services.localNow),
        const SwitchSpec(
          'reinvested',
          'Reinvested',
          subtitle: 'Adds to the holding instead of paying cash',
        ),
        NumberSpec(
          'units',
          'Units added',
          visibleWhen: (values) => values['reinvested'] == true,
        ),
        ChoiceSpec<String>(
          'account',
          'Paid into',
          options: _accountOptions,
          initial: _accountOptions.containsKey(holding.dividendAccountId)
              ? holding.dividendAccountId
              : null,
          visibleWhen: (values) => values['reinvested'] != true,
        ),
      ],
    );
    if (values == null || !context.mounted) return;
    await runAction(
      context,
      () => services.investments.recordDividend(
        holding.id,
        values['amount']! as int,
        at: services.instantFor(values['date'] as DateTime?),
        reinvested: values['reinvested'] as bool? ?? false,
        unitsAdded: values['units'] as double? ?? 0,
        toAccountId: values['account'] as String?,
      ),
      success: 'Dividend recorded',
    );
  }

  Future<void> _revalue(BuildContext context) async {
    final values = await showFormSheet(
      context,
      title: 'Update value',
      description: 'Changes the unrealised gain only. It is never income.',
      fields: [
        AmountSpec(
          'value',
          'Current market value',
          currency: holding.currency,
          initialMinor: holding.currentValueMinor,
          allowZero: true,
        ),
        DateSpec('date', 'As of', initial: services.localNow),
      ],
    );
    if (values == null || !context.mounted) return;
    await runAction(
      context,
      () => services.investments.recordValuation(
        holding.id,
        values['value']! as int,
        at: services.instantFor(values['date'] as DateTime?),
      ),
    );
  }

  Future<void> _edit(BuildContext context) async {
    final values = await showFormSheet(
      context,
      title: 'Edit investment',
      fields: [
        TextSpec('name', 'Name', initial: holding.name, required: true),
        ChoiceSpec<InvestmentType>(
          'type',
          'Type',
          required: true,
          initial: holding.type,
          options: {for (final type in InvestmentType.values) type: type.label},
        ),
        ChoiceSpec<String>(
          'account',
          'Dividends are paid into',
          options: _accountOptions,
          initial: _accountOptions.containsKey(holding.dividendAccountId)
              ? holding.dividendAccountId
              : null,
        ),
        TextSpec('notes', 'Notes', initial: holding.notes, maxLines: 3),
      ],
    );
    if (values == null || !context.mounted) return;
    final account = values['account'] as String?;
    await runAction(
      context,
      () => services.investments.updateHolding(
        holding.id,
        name: values['name']! as String,
        type: values['type']! as InvestmentType,
        dividendAccountId: account,
        clearDividendAccount: account == null,
        notes: values['notes'] as String? ?? '',
      ),
    );
  }

  Future<void> _delete(BuildContext context) async {
    final confirmed = await confirm(
      context,
      title: 'Remove ${holding.name}?',
      message:
          'The holding, its valuation history and dividends are removed. '
          'Past aggregates stay as they are.',
      action: 'Remove',
    );
    if (!confirmed || !context.mounted) return;
    final navigator = Navigator.of(context);
    final removed = await runAction(
      context,
      () => services.investments.deleteHolding(holding.id),
    );
    if (removed) navigator.pop();
  }
}
