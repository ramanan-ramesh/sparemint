import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../app/app_services.dart';
import '../../../core/money.dart';
import '../../../shared/widgets/form_sheet.dart';
import '../../../shared/widgets/store_cubit.dart';
import '../../../shared/widgets/visuals.dart';
import '../../accounts/domain/bank_account.dart';
import '../../accounts/domain/credit_card.dart';
import '../../accounts/presentation/accounts_cubit.dart';
import '../../investments/domain/investment_holding.dart';
import '../application/goal_service.dart';
import '../domain/financial_goal.dart';
import '../domain/goal_funding.dart';
import '../domain/goal_funding_records.dart';

class GoalsData {
  const GoalsData({
    required this.overview,
    required this.holdings,
    required this.accounts,
    required this.cards,
    required this.localNow,
  });

  final GoalsOverview overview;
  final List<InvestmentHolding> holdings;
  final List<BankAccount> accounts;
  final List<CreditCard> cards;
  final DateTime localNow;

  GoalSnapshot? goal(String id) =>
      overview.goals.where((item) => item.goal.id == id).firstOrNull;

  SavingsSnapshot? savings(String id) =>
      overview.savings.where((item) => item.allocation.id == id).firstOrNull;
}

class GoalsCubit extends StoreCubit<GoalsData> {
  GoalsCubit(super.services);

  @override
  Future<GoalsData> load() async => GoalsData(
    overview: await services.goals.overview(),
    holdings: await services.investmentRepository.holdings(),
    accounts: await services.accounts.accounts(),
    cards: await services.accounts.cards(),
    localNow: services.localNow,
  );
}

/// Forms shared by goals and savings pots.
class FundingActions {
  const FundingActions._();

  static Future<void> contribute(
    BuildContext context,
    FundingOwner owner,
    String currency,
  ) async {
    final services = context.read<AppServices>();
    final values = await showFormSheet(
      context,
      title: 'Set money aside',
      description:
          'This earmarks money. It is not an expense and does not move '
          'your bank balance.',
      submitLabel: 'Add',
      fields: [
        AmountSpec('amount', 'Amount', currency: currency),
        DateSpec('date', 'Date', initial: services.localNow),
        const TextSpec('note', 'Note'),
      ],
    );
    if (values == null || !context.mounted) return;
    await runAction(
      context,
      () => services.goals.contribute(
        owner,
        values['amount']! as int,
        at: services.instantFor(values['date'] as DateTime?),
        note: values['note'] as String? ?? '',
      ),
      success: 'Contribution added',
    );
  }

  static Future<void> withdraw(
    BuildContext context,
    FundingOwner owner,
    String currency,
    int availableMinor,
  ) async {
    final services = context.read<AppServices>();
    final values = await showFormSheet(
      context,
      title: 'Withdraw',
      description:
          'Up to ${Money.format(availableMinor, currency)} of cash is still '
          'set aside.',
      submitLabel: 'Withdraw',
      fields: [
        AmountSpec('amount', 'Amount', currency: currency),
        DateSpec('date', 'Date', initial: services.localNow),
        const TextSpec('note', 'Note'),
      ],
    );
    if (values == null || !context.mounted) return;
    await runAction(
      context,
      () => services.goals.withdraw(
        owner,
        values['amount']! as int,
        at: services.instantFor(values['date'] as DateTime?),
        note: values['note'] as String? ?? '',
      ),
      success: 'Withdrawal recorded',
    );
  }

  static Future<void> linkInvestment(
    BuildContext context,
    FundingOwner owner,
    String currency,
    GoalsData data,
    List<LinkedInvestmentValue> existing,
  ) async {
    final services = context.read<AppServices>();
    final linked = {for (final link in existing) link.allocation.holdingId};
    final options = {
      for (final holding in data.holdings)
        if (holding.currency == currency && !linked.contains(holding.id))
          holding.id:
              '${holding.name} · ${Money.format(holding.currentValueMinor, holding.currency)}',
    };
    if (options.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'There is no other investment in this currency to link. Add one '
            'under Accounts.',
          ),
        ),
      );
      return;
    }
    final values = await showFormSheet(
      context,
      title: 'Link an investment',
      description:
          'The linked part counts towards progress at its market value. No '
          'part of a holding can belong to two goals.',
      submitLabel: 'Link',
      fields: [
        ChoiceSpec<String>(
          'holding',
          'Investment',
          required: true,
          options: options,
          initial: options.keys.first,
        ),
        const ChoiceSpec<AllocationBasis>(
          'basis',
          'Link by',
          required: true,
          initial: AllocationBasis.percentage,
          options: {
            AllocationBasis.percentage: 'Percentage of the holding',
            AllocationBasis.units: 'Number of units',
          },
        ),
        const NumberSpec('value', 'How much', required: true),
      ],
    );
    if (values == null || !context.mounted) return;
    await runAction(
      context,
      () => services.goals.linkInvestment(
        owner,
        values['holding']! as String,
        basis: values['basis']! as AllocationBasis,
        value: values['value']! as double,
      ),
      success: 'Investment linked',
    );
  }

  static Future<void> editLink(
    BuildContext context,
    LinkedInvestmentValue link,
  ) async {
    final services = context.read<AppServices>();
    final percentage = link.allocation.basis == AllocationBasis.percentage;
    final values = await showFormSheet(
      context,
      title: link.holdingName,
      description: 'Set the value to 0 to remove the link.',
      fields: [
        NumberSpec(
          'value',
          percentage ? 'Percentage of the holding' : 'Units',
          initial: link.allocation.value,
          required: true,
          suffix: percentage ? '%' : 'units',
        ),
      ],
    );
    if (values == null || !context.mounted) return;
    final value = values['value']! as double;
    await runAction(
      context,
      () => value <= 0
          ? services.goals.unlinkInvestment(link.allocation.id)
          : services.goals.updateAllocation(link.allocation.id, value),
    );
  }

  /// Creates a goal, or edits [existing].
  static Future<void> editGoal(
    BuildContext context, [
    FinancialGoal? existing,
  ]) async {
    final services = context.read<AppServices>();
    final currency = existing?.currency ?? Money.defaultCurrency;
    final values = await showFormSheet(
      context,
      title: existing == null ? 'New goal' : 'Edit goal',
      fields: [
        TextSpec('name', 'Name', initial: existing?.name ?? '', required: true),
        ChoiceSpec<GoalCategory>(
          'category',
          'Category',
          required: true,
          initial: existing?.category ?? GoalCategory.trip,
          options: {
            for (final category in GoalCategory.values)
              category: category.label,
          },
        ),
        if (existing == null)
          ChoiceSpec<String>(
            'currency',
            'Currency',
            required: true,
            initial: currency,
            options: supportedCurrencies,
          ),
        AmountSpec(
          'target',
          'Target budget',
          currency: currency,
          initialMinor: existing?.targetMinor,
          showSymbol: existing != null,
        ),
        DateSpec(
          'targetDate',
          'Target date (optional)',
          initial: existing?.targetDate,
        ),
        DateSpec(
          'startDate',
          'Start date',
          required: true,
          initial: existing?.startDate ?? services.localNow,
        ),
        AmountSpec(
          'planned',
          'Planned contribution',
          currency: currency,
          initialMinor: existing?.plannedContributionMinor,
          required: false,
          allowZero: true,
          showSymbol: existing != null,
        ),
        ChoiceSpec<ContributionFrequency>(
          'frequency',
          'How often',
          required: true,
          initial: existing?.frequency ?? ContributionFrequency.monthly,
          options: {
            for (final frequency in ContributionFrequency.values)
              frequency: frequency.label,
          },
        ),
        NumberSpec(
          'return',
          'Assumed yearly return (optional)',
          initial: existing?.assumedAnnualReturnPercent,
          suffix: '%',
        ),
        TextSpec(
          'description',
          'Description',
          initial: existing?.description ?? '',
        ),
        TextSpec('notes', 'Notes', initial: existing?.notes ?? '', maxLines: 3),
      ],
    );
    if (values == null || !context.mounted) return;
    DateTime day(DateTime date) =>
        DateTime.utc(date.year, date.month, date.day);
    final targetDate = values['targetDate'] as DateTime?;
    final assumedReturn = values['return'] as double?;
    await runAction(
      context,
      () => existing == null
          ? services.goals.createGoal(
              name: values['name']! as String,
              category: values['category']! as GoalCategory,
              currency: values['currency']! as String,
              targetMinor: values['target']! as int,
              targetDate: targetDate,
              startDate: day(values['startDate']! as DateTime),
              frequency: values['frequency']! as ContributionFrequency,
              plannedContributionMinor: values['planned'] as int? ?? 0,
              assumedAnnualReturnPercent: assumedReturn,
              description: values['description'] as String? ?? '',
              notes: values['notes'] as String? ?? '',
            )
          : services.goals.updateGoal(
              existing.copyWith(
                name: (values['name']! as String).trim(),
                category: values['category']! as GoalCategory,
                targetMinor: values['target']! as int,
                targetDate: targetDate,
                clearTargetDate: targetDate == null,
                startDate: day(values['startDate']! as DateTime),
                frequency: values['frequency']! as ContributionFrequency,
                plannedContributionMinor: values['planned'] as int? ?? 0,
                assumedAnnualReturnPercent: assumedReturn,
                clearReturnAssumption: assumedReturn == null,
                description: (values['description'] as String? ?? '').trim(),
                notes: (values['notes'] as String? ?? '').trim(),
              ),
            ),
      success: existing == null ? 'Goal created' : null,
    );
  }
}
