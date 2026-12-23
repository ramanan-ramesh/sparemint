import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../app/app_services.dart';
import '../../../core/money.dart';
import '../../../shared/widgets/form_sheet.dart';
import '../../../shared/widgets/store_cubit.dart';
import '../../../shared/widgets/visuals.dart';
import '../../accounts/domain/bank_account.dart';
import '../../accounts/domain/credit_card.dart';
import '../../events/domain/financial_event_type.dart';
import '../../goals/application/goal_service.dart';
import '../../investments/domain/investment_holding.dart';
import '../application/review_rules.dart';
import '../application/review_service.dart';
import '../data/statement_import_source.dart';
import '../domain/financial_message_parser.dart';
import '../domain/review_models.dart';
import 'category_picker.dart';

class ReviewData {
  const ReviewData({
    required this.inbox,
    required this.accounts,
    required this.cards,
    required this.goals,
    required this.savings,
    required this.holdings,
  });

  final ReviewInbox inbox;
  final List<BankAccount> accounts;
  final List<CreditCard> cards;
  final List<GoalSnapshot> goals;
  final List<SavingsSnapshot> savings;
  final List<InvestmentHolding> holdings;
}

class ReviewCubit extends StoreCubit<ReviewData> {
  ReviewCubit(super.services);

  @override
  Future<ReviewData> load() async {
    final overview = await services.goals.overview();
    return ReviewData(
      inbox: await services.review.inbox(),
      accounts: await services.accounts.accounts(),
      cards: await services.accounts.cards(),
      goals: overview.goals.where((goal) => goal.status.isOpen).toList(),
      savings: overview.savings,
      holdings: await services.investmentRepository.holdings(),
    );
  }
}

/// A one-tap answer offered on a pending item.
class QuickAction {
  const QuickAction(this.label, this.decision);

  final String label;
  final ReviewDecision decision;
}

/// Forms and shortcuts of the review inbox.
class ReviewActions {
  const ReviewActions._();

  static String typeLabel(FinancialEventType type) => switch (type) {
    FinancialEventType.bankDebit => 'Spending',
    FinancialEventType.internalTransfer => 'Transfer between my accounts',
    FinancialEventType.goalContribution => 'Savings or goal contribution',
    _ => type.label,
  };

  /// The answers that need no further input, most likely first.
  static List<QuickAction> quickActions(
    PendingReviewItem item,
    ReviewData data,
  ) {
    final remember = item.merchantKey != null;
    switch (item.reason) {
      case ReviewReason.needsCategory:
        return const [];
      case ReviewReason.possibleCardPayment:
        final cardId =
            item.suggestedCreditCardId ??
            (data.cards.length == 1 ? data.cards.single.id : null);
        final card = data.cards.where((card) => card.id == cardId).firstOrNull;
        return [
          if (card != null)
            QuickAction(
              'Payment to ${card.name}',
              ReviewDecision(
                eventType: FinancialEventType.creditCardBillPayment,
                creditCardId: card.id,
              ),
            ),
        ];
      case ReviewReason.ambiguousTransfer:
        return [
          QuickAction(
            'My own transfer',
            ReviewDecision(
              eventType: FinancialEventType.internalTransfer,
              counterAccountId: item.suggestedCounterAccountId,
              rememberRule: remember && item.counterpartFingerprint == null,
            ),
          ),
          if (!item.outflow)
            const QuickAction(
              'Income',
              ReviewDecision(eventType: FinancialEventType.otherIncome),
            ),
        ];
      case ReviewReason.newEvent:
        if (item.suggestedType == FinancialEventType.investmentContribution) {
          final holdings = data.holdings
              .where((holding) => holding.currency == item.currency)
              .toList();
          return [
            if (holdings.length == 1)
              QuickAction(
                'Add to ${holdings.single.name}',
                ReviewDecision(
                  eventType: FinancialEventType.investmentContribution,
                  investmentId: holdings.single.id,
                ),
              ),
          ];
        }
        if (item.suggestedType == FinancialEventType.otherIncome) {
          return const [
            QuickAction(
              'Income',
              ReviewDecision(eventType: FinancialEventType.otherIncome),
            ),
            QuickAction(
              'Salary',
              ReviewDecision(eventType: FinancialEventType.salary),
            ),
          ];
        }
        if (item.suggestedType.usesCategory &&
            item.suggestedCategoryId == null) {
          return const [];
        }
        return [
          QuickAction(
            'Confirm ${typeLabel(item.suggestedType).toLowerCase()}',
            ReviewDecision(
              eventType: item.suggestedType,
              categoryId: item.suggestedCategoryId,
            ),
          ),
        ];
    }
  }

  static Future<void> resolve(
    BuildContext context,
    PendingReviewItem item,
    ReviewDecision decision,
  ) => runAction(
    context,
    () => context.read<AppServices>().review.resolve(item.id, decision),
  );

  /// The full form for cases the quick answers do not cover.
  static Future<void> classify(
    BuildContext context,
    PendingReviewItem item,
    ReviewData data,
  ) async {
    final allowed = ReviewRules.allowedTypes(
      outflow: item.outflow,
      cardSide: item.cardSide,
    );
    FinancialEventType? typeOf(Map<String, Object?> values) =>
        values['type'] as FinancialEventType?;
    final goals = {
      for (final goal in data.goals)
        if (goal.goal.currency == item.currency) goal.goal.id: goal.goal.name,
    };
    final values = await showFormSheet(
      context,
      title: item.merchantName ?? typeLabel(item.suggestedType),
      description:
          '${Money.format(item.amountMinor, item.currency)} · '
          '${item.paymentSource}',
      submitLabel: 'Apply',
      fields: [
        ChoiceSpec<FinancialEventType>(
          'type',
          'What was this?',
          required: true,
          initial: allowed.contains(item.suggestedType)
              ? item.suggestedType
              : allowed.first,
          options: {for (final type in allowed) type: typeLabel(type)},
        ),
        categoryField(
          context,
          initial: CategoryChoice(categoryId: item.suggestedCategoryId),
          totalMinor: item.amountMinor,
          currency: item.currency,
          title: item.merchantName,
          visibleWhen: (values) => typeOf(values)?.usesCategory ?? false,
        ),
        if (goals.isNotEmpty)
          ChoiceSpec<String>(
            'goal',
            'For a goal',
            options: goals,
            noneLabel: 'No goal',
            visibleWhen: (values) {
              final type = typeOf(values);
              return type != null &&
                  (type.isSpending ||
                      type == FinancialEventType.goalContribution);
            },
          ),
        if (data.savings.isNotEmpty)
          ChoiceSpec<String>(
            'savings',
            'Or a savings pot',
            options: {
              for (final pot in data.savings)
                if (pot.allocation.currency == item.currency)
                  pot.allocation.id: pot.allocation.name,
            },
            visibleWhen: (values) =>
                typeOf(values) == FinancialEventType.goalContribution &&
                values['goal'] == null,
          ),
        if (!item.cardSide)
          ChoiceSpec<String>(
            'card',
            'Which card was paid',
            initial: item.suggestedCreditCardId,
            options: {for (final card in data.cards) card.id: card.label},
            visibleWhen: (values) =>
                typeOf(values) == FinancialEventType.creditCardBillPayment,
          ),
        ChoiceSpec<String>(
          'counter',
          item.outflow ? 'Received by' : 'Sent from',
          initial: item.suggestedCounterAccountId,
          options: {
            for (final account in data.accounts)
              if (account.id != item.accountId) account.id: account.label,
          },
          noneLabel: 'An account that is not tracked',
          visibleWhen: (values) =>
              typeOf(values) == FinancialEventType.internalTransfer &&
              item.counterpartFingerprint == null,
        ),
        ChoiceSpec<String>(
          'holding',
          'Investment',
          options: {
            for (final holding in data.holdings)
              if (holding.currency == item.currency) holding.id: holding.name,
          },
          noneLabel: 'Not tracked as a holding',
          visibleWhen: (values) => typeOf(values)?.isInvestment ?? false,
        ),
        SwitchSpec(
          'reinvested',
          'Reinvested',
          visibleWhen: (values) =>
              typeOf(values) == FinancialEventType.dividend,
        ),
        if (item.merchantKey != null)
          SwitchSpec(
            'remember',
            'Remember for ${item.merchantName ?? 'this payee'}',
            subtitle: 'Applies the same answer automatically next time',
            initial: true,
            visibleWhen: (values) =>
                (values['category'] as CategoryChoice?)?.isSplit != true,
          ),
      ],
    );
    if (values == null || !context.mounted) return;
    final choice = values['category'] as CategoryChoice?;
    await resolve(
      context,
      item,
      ReviewDecision(
        eventType: values['type']! as FinancialEventType,
        categoryId: choice?.isSplit == true ? null : choice?.categoryId,
        categorySplits: choice?.splits ?? const {},
        goalId: values['goal'] as String?,
        savingsAllocationId: values['savings'] as String?,
        creditCardId: values['card'] as String?,
        counterAccountId: values['counter'] as String?,
        investmentId: values['holding'] as String?,
        dividendReinvested: values['reinvested'] as bool? ?? false,
        rememberRule: values['remember'] as bool? ?? false,
      ),
    );
  }

  static Future<void> recategorize(
    BuildContext context,
    RecentActivity activity,
  ) async {
    final services = context.read<AppServices>();
    final values = await showFormSheet(
      context,
      title: activity.title,
      description:
          'Changing the category moves '
          '${Money.format(activity.amountMinor, activity.currency)} from the '
          'old category to the new one.',
      fields: [
        categoryField(
          context,
          initial: CategoryChoice(
            categoryId: activity.categoryId,
            splits: activity.splits,
          ),
          totalMinor: activity.amountMinor,
          currency: activity.currency,
          title: activity.title,
          required: true,
        ),
        if (activity.merchantKey != null)
          SwitchSpec(
            'remember',
            'Remember for ${activity.title}',
            initial: true,
            visibleWhen: (values) =>
                (values['category'] as CategoryChoice?)?.isSplit != true,
          ),
      ],
    );
    if (values == null || !context.mounted) return;
    final choice = values['category']! as CategoryChoice;
    await runAction(
      context,
      () => choice.isSplit
          ? services.review.splitCategories(activity.id, choice.splits)
          : services.review.recategorize(
              activity.id,
              choice.categoryId!,
              rememberRule: values['remember'] as bool? ?? false,
            ),
      success: 'Category updated',
    );
  }

  static Future<void> pasteMessages(BuildContext context) async {
    final services = context.read<AppServices>();
    final values = await showFormSheet(
      context,
      title: 'Paste messages',
      description:
          'Paste bank, card or UPI alerts. Leave an empty line between '
          'messages. The text is read in memory and never stored; OTP '
          'messages are discarded.',
      submitLabel: 'Import',
      fields: const [TextSpec('text', 'Messages', required: true, maxLines: 8)],
    );
    if (values == null || !context.mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    services.pasteSource.addText(values['text']! as String);
    final report = await services.sync.sync(services.pasteSource);
    // A second pass acknowledges the queue once the checkpoint has moved.
    await services.sync.sync(services.pasteSource);
    messenger.showSnackBar(SnackBar(content: Text(report.summary)));
  }

  static Future<void> importStatement(
    BuildContext context,
    ReviewData data,
  ) async {
    final services = context.read<AppServices>();
    final targets = {
      for (final account in data.accounts)
        if (account.kind != AccountKind.cashWallet)
          'a:${account.id}': account.label,
      for (final card in data.cards) 'c:${card.id}': card.label,
    };
    if (targets.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Add the account or card under Accounts first.'),
        ),
      );
      return;
    }
    final values = await showFormSheet(
      context,
      title: 'Import a statement',
      description:
          'Paste the CSV export of a bank or card statement. It needs a '
          'header row with a date and an amount (or debit and credit) '
          'column. Rows that were already imported are skipped.',
      submitLabel: 'Import',
      fields: [
        ChoiceSpec<String>(
          'target',
          'Statement of',
          required: true,
          options: targets,
          initial: targets.keys.first,
        ),
        const TextSpec('csv', 'CSV content', required: true, maxLines: 8),
      ],
    );
    if (values == null || !context.mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    final target = values['target']! as String;
    final isCard = target.startsWith('c:');
    final id = target.substring(2);
    final card = data.cards.where((card) => card.id == id).firstOrNull;
    final account = data.accounts.where((item) => item.id == id).firstOrNull;
    final report = await services.sync.sync(
      StatementImportSource(
        providerAccountId: id,
        last4: (isCard ? card?.last4 : account?.last4) ?? '',
        isCreditCard: isCard,
        currency:
            (isCard ? card?.currency : account?.currency) ??
            Money.defaultCurrency,
        csv: values['csv']! as String,
        importedAtUtc: services.clock.nowUtc(),
        parser: FinancialMessageParser(localOffset: services.localOffset),
      ),
    );
    messenger.showSnackBar(SnackBar(content: Text(report.summary)));
  }

  static Future<void> addManually(BuildContext context, ReviewData data) async {
    final services = context.read<AppServices>();
    const currency = Money.defaultCurrency;
    FinancialEventType? typeOf(Map<String, Object?> values) =>
        values['type'] as FinancialEventType?;
    final values = await showFormSheet(
      context,
      title: 'Add manually',
      description: 'For cash spending and anything no message reported.',
      submitLabel: 'Add',
      fields: [
        const ChoiceSpec<FinancialEventType>(
          'type',
          'What was this?',
          required: true,
          initial: FinancialEventType.bankDebit,
          options: {
            FinancialEventType.bankDebit: 'Spending (cash or bank)',
            FinancialEventType.creditCardPurchase: 'Card purchase',
            FinancialEventType.otherIncome: 'Income',
            FinancialEventType.salary: 'Salary',
            FinancialEventType.cashWithdrawal: 'Cash withdrawal',
          },
        ),
        const AmountSpec('amount', 'Amount', currency: currency),
        TextSpec(
          'merchant',
          'Where',
          visibleWhen: (values) => typeOf(values)?.usesCategory ?? false,
        ),
        CustomSpec<String?>(
          'category',
          'Category',
          initial: null,
          builder: (context, value, onChanged) => CategorySearchField(
            value: value,
            onChanged: onChanged,
            onCreate: services.categories.add,
            emptyHint: 'Search, or leave unclassified',
          ),
          visibleWhen: (values) => typeOf(values)?.usesCategory ?? false,
        ),
        ChoiceSpec<String>(
          'account',
          'Account',
          options: {
            for (final account in data.accounts)
              if (account.currency == currency) account.id: account.label,
          },
          noneLabel: 'Not tracked',
          visibleWhen: (values) =>
              typeOf(values) != FinancialEventType.creditCardPurchase,
        ),
        ChoiceSpec<String>(
          'card',
          'Card',
          options: {
            for (final card in data.cards)
              if (card.currency == currency) card.id: card.label,
          },
          noneLabel: 'Not tracked',
          visibleWhen: (values) =>
              typeOf(values) == FinancialEventType.creditCardPurchase,
        ),
        DateSpec('date', 'Date', initial: services.localNow),
      ],
    );
    if (values == null || !context.mounted) return;
    await runAction(
      context,
      () => services.review.recordManual(
        type: values['type']! as FinancialEventType,
        amountMinor: values['amount']! as int,
        currency: currency,
        merchantName: values['merchant'] as String?,
        categoryId: values['category'] as String?,
        accountId: values['account'] as String?,
        creditCardId: values['card'] as String?,
        at: services.instantFor(values['date'] as DateTime?),
      ),
      success: 'Added',
    );
  }

  /// The category field of a review form: a searchable drop-down that can
  /// also split the amount across categories.
  static CustomSpec<CategoryChoice> categoryField(
    BuildContext context, {
    required CategoryChoice initial,
    required int totalMinor,
    required String currency,
    String? title,
    bool required = false,
    bool Function(Map<String, Object?> values)? visibleWhen,
  }) {
    final categories = context.read<AppServices>().categories;
    return CustomSpec<CategoryChoice>(
      'category',
      'Category',
      initial: initial,
      visibleWhen: visibleWhen,
      validator: required
          ? (choice) => choice.isSplit || choice.categoryId != null
                ? null
                : 'Choose a category.'
          : null,
      builder: (context, value, onChanged) => CategoryChoiceField(
        value: value,
        onChanged: onChanged,
        totalMinor: totalMinor,
        currency: currency,
        title: title,
        required: required,
        onCreate: categories.add,
      ),
    );
  }
}
