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
import '../application/review_service.dart';
import '../data/statement_import_source.dart';
import '../domain/financial_message_parser.dart';
import '../domain/review_models.dart';
import 'category_picker.dart';
import 'refund_link_sheet.dart';
import 'tags_field.dart';

class ReviewData {
  const ReviewData({
    required this.inbox,
    required this.accounts,
    required this.cards,
    this.knownTags = const [],
  });

  final ReviewInbox inbox;
  final List<BankAccount> accounts;
  final List<CreditCard> cards;

  /// Tags used before, offered as suggestions.
  final List<String> knownTags;
}

class ReviewCubit extends StoreCubit<ReviewData> {
  ReviewCubit(super.services);

  @override
  Future<ReviewData> load() async => ReviewData(
    inbox: await services.review.inbox(),
    accounts: await services.accounts.accounts(),
    cards: await services.accounts.cards(),
    knownTags: await services.review.knownTags(),
  );
}

/// Forms and shortcuts of the inbox.
class ReviewActions {
  const ReviewActions._();

  static String titleOf(PendingReviewItem item) =>
      item.merchantName ?? item.suggestedType.label;

  static String typeLabel(FinancialEventType type) => switch (type) {
    FinancialEventType.bankDebit => 'Spending from a bank account',
    FinancialEventType.creditCardPurchase => 'Credit-card purchase',
    FinancialEventType.bankRefund => 'Refund to a bank account',
    FinancialEventType.creditCardRefund => 'Refund to a credit card',
    _ => type.label,
  };

  /// Counts [item] as [decision] says.
  static Future<void> resolve(
    BuildContext context,
    PendingReviewItem item,
    ReviewDecision decision,
  ) => runAction(
    context,
    () => context.read<AppServices>().review.resolve(item.id, decision),
  );

  /// Skips [item], and offers to never ask about its payee again.
  static Future<void> skip(BuildContext context, PendingReviewItem item) async {
    final services = context.read<AppServices>();
    final messenger = ScaffoldMessenger.maybeOf(context);
    final skipped = await runAction(
      context,
      () => services.review.dismiss(item.id),
    );
    final key = item.merchantKey;
    if (!skipped || key == null) return;
    messenger
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 4),
          persist: false,
          content: Text('Skipped ${titleOf(item)}'),
          action: SnackBarAction(
            label: 'Always skip',
            onPressed: () => services.review.alwaysSkip(key),
          ),
        ),
      );
  }

  static Future<void> skipAll(BuildContext context, int count) async {
    final services = context.read<AppServices>();
    final confirmed = await confirm(
      context,
      title: 'Skip all $count?',
      message:
          'None of them is counted, and they are not imported again. What '
          'you already categorised stays as it is.',
      action: 'Skip all',
    );
    if (!confirmed || !context.mounted) return;
    await runAction(context, services.review.dismissAll);
  }

  /// The form for an item whose amount, date or payee needs correcting, or
  /// whose amount has to be entered first.
  static Future<void> edit(
    BuildContext context,
    PendingReviewItem item,
    ReviewData data,
  ) async {
    final services = context.read<AppServices>();
    final foreign = item.needsSettledAmount;
    final currency = item.settlementCurrency ?? item.currency;
    final local = item.occurredAt.toUtc().add(services.localOffset);
    final day = DateTime.utc(local.year, local.month, local.day);
    const reverses =
        'A negative amount records the opposite, such as a refund instead '
        'of a purchase.';

    FinancialEventType selectedType(Map<String, Object?> values) {
      final interpretation = values['interpretation'] as String?;
      if (interpretation == null || interpretation == 'skip') {
        return item.suggestedType;
      }
      final name = interpretation.substring('count:'.length);
      return FinancialEventType.values.firstWhere((type) => type.name == name);
    }

    final interpretations = <String, String>{
      'count:${item.suggestedType.name}': typeLabel(item.suggestedType),
      if (item.alternativeType != null &&
          item.alternativeType!.usesCategory &&
          item.alternativeType != item.suggestedType)
        'count:${item.alternativeType!.name}': typeLabel(item.alternativeType!),
      if (item.alternativeIsNotSpending) 'skip': 'Not spending - skip it',
    };
    final knownTags = await services.review.knownTags();
    if (!context.mounted) return;
    final values = await showFormSheet(
      context,
      title: titleOf(item),
      description:
          '${Money.format(item.amountMinor, item.currency)} · '
          '${item.paymentSource}',
      fields: [
        if (item.needsInterpretation)
          ChoiceSpec<String>(
            'interpretation',
            'What was this?',
            required: true,
            initial: 'count:${item.suggestedType.name}',
            options: interpretations,
          ),
        AmountSpec(
          'amount',
          foreign
              ? 'Amount actually ${item.outflow ? 'debited' : 'credited'}'
              : 'Amount',
          currency: currency,
          initialMinor: foreign ? null : item.amountMinor,
          required: foreign,
          allowNegative: true,
          helper: foreign
              ? 'The message states '
                    '${Money.format(item.amountMinor, item.currency)}. Enter '
                    'the $currency amount on your statement; nothing is '
                    'converted. $reverses'
              : reverses,
          visibleWhen: (values) => values['interpretation'] != 'skip',
        ),
        if (foreign)
          // The amount is not known yet, so it cannot be split.
          CustomSpec<CategoryChoice>(
            'category',
            'Category',
            initial: CategoryChoice(categoryId: item.suggestedCategoryId),
            visibleWhen: (values) => values['interpretation'] != 'skip',
            builder: (context, value, onChanged) => CategorySearchField(
              value: value.categoryId,
              required: true,
              onChanged: (id) => onChanged(CategoryChoice(categoryId: id)),
              onCreate: services.categories.add,
            ),
          )
        else
          categoryField(
            context,
            initial: CategoryChoice(categoryId: item.suggestedCategoryId),
            totalMinor: item.amountMinor,
            currency: item.currency,
            title: item.merchantName,
            visibleWhen: (values) => values['interpretation'] != 'skip',
          ),
        TextSpec(
          'merchant',
          item.outflow ? 'Paid to' : 'Received from',
          initial: item.merchantName ?? '',
          visibleWhen: (values) => values['interpretation'] != 'skip',
        ),
        tagsField(
          initial: const [],
          suggestions: knownTags,
          visibleWhen: (values) => values['interpretation'] != 'skip',
        ),
        DateSpec(
          'date',
          'Date',
          initial: day,
          required: true,
          visibleWhen: (values) => values['interpretation'] != 'skip',
        ),
        if (item.accountId == null)
          ChoiceSpec<String>(
            'account',
            'Bank account',
            options: {
              for (final account in data.accounts)
                if (account.isActive &&
                    account.currency == currency &&
                    account.kind != AccountKind.cashWallet)
                  account.id: account.label,
            },
            noneLabel: 'An account that is not tracked',
            visibleWhen: (values) =>
                values['interpretation'] != 'skip' &&
                !selectedType(values).isOnCard,
          ),
        if (item.creditCardId == null)
          ChoiceSpec<String>(
            'creditCard',
            'Credit card',
            options: {
              for (final card in data.cards)
                if (card.isActive && card.currency == currency)
                  card.id: card.label,
            },
            noneLabel: 'A card that is not tracked',
            visibleWhen: (values) =>
                values['interpretation'] != 'skip' &&
                selectedType(values).isOnCard,
          ),
        if (item.merchantKey != null)
          SwitchSpec(
            'remember',
            'Remember for ${item.merchantName ?? 'this payee'}',
            subtitle: 'Uses this category automatically next time',
            initial: false,
            visibleWhen: (values) =>
                values['interpretation'] != 'skip' &&
                (values['category'] as CategoryChoice?)?.isSplit != true,
          ),
      ],
    );
    if (values == null || !context.mounted) return;
    if (values['interpretation'] == 'skip') {
      await skip(context, item);
      return;
    }
    final entered = values['amount'] as int?;
    final chosenDay = values['date'] as DateTime?;
    final choice = values['category']! as CategoryChoice;
    await resolve(
      context,
      item,
      ReviewDecision(
        eventType: selectedType(values),
        amountMinor: foreign || entered != item.amountMinor ? entered : null,
        occurredAt: chosenDay == null || chosenDay == day
            ? null
            : services.instantFor(chosenDay),
        merchantName: values['merchant'] as String?,
        accountId: values['account'] as String?,
        creditCardId: values['creditCard'] as String?,
        categoryId: choice.isSplit ? null : choice.categoryId,
        categorySplits: choice.splits,
        tags: (values['tags'] as List<String>?) ?? const [],
        rememberRule: values['remember'] as bool? ?? false,
      ),
    );
  }

  /// Changes the category of something counted recently, or takes it out
  /// of the totals again.
  static Future<void> recategorize(
    BuildContext context,
    RecentActivity activity,
  ) async {
    final services = context.read<AppServices>();
    final knownTags = await services.review.knownTags();
    final key = activity.merchantKey;
    final remembered = key != null && await services.review.isRemembered(key);
    if (!context.mounted) return;
    final values = await showFormSheet(
      context,
      title: activity.title,
      description:
          'Changing the category moves '
          '${Money.format(activity.amountMinor, activity.currency)} from the '
          'old category to the new one.',
      alternativeLabel: 'Do not count this',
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
        ),
        tagsField(initial: activity.tags, suggestions: knownTags),
        if (activity.merchantKey != null)
          SwitchSpec(
            'remember',
            'Remember for ${activity.title}',
            initial: remembered,
            visibleWhen: (values) =>
                (values['category'] as CategoryChoice?)?.isSplit != true,
          ),
      ],
    );
    if (values == null || !context.mounted) return;
    if (values[formSheetAlternative] == true) {
      await runAction(
        context,
        () => services.review.remove(activity.id),
        success: 'No longer counted',
      );
      return;
    }
    final choice = values['category']! as CategoryChoice;
    final tags = (values['tags'] as List<String>?) ?? const <String>[];
    await runAction(
      context,
      () => choice.isSplit
          ? services.review.splitCategories(
              activity.id,
              choice.splits,
              tags: tags,
            )
          : services.review.recategorize(
              activity.id,
              choice.categoryId!,
              rememberRule: values['remember'] as bool? ?? false,
              tags: tags,
            ),
      success: 'Category updated',
    );
  }

  /// Opens the sheet that links a refund to the purchases it gives back.
  static Future<void> linkRefund(
    BuildContext context,
    RecentActivity refund,
    List<RecentActivity> recent,
  ) async {
    final services = context.read<AppServices>();
    final purchaseIds = await showRefundLinkSheet(
      context,
      refund: refund,
      candidates: [
        for (final activity in recent)
          if (activity.eventType.isSpending &&
              activity.currency == refund.currency)
            activity,
      ],
    );
    if (purchaseIds == null || !context.mounted) return;
    await runAction(
      context,
      () => services.review.linkRefund(refund.id, purchaseIds),
      success: 'Refund linked',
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

  static Future<void> recheck(BuildContext context) async {
    final result = await context.read<AppServices>().recheckReview();
    if (!context.mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(result.summary)));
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

  /// For cash spending and anything no message reported.
  static Future<void> addExpense(BuildContext context, ReviewData data) async {
    final services = context.read<AppServices>();
    const currency = Money.defaultCurrency;
    final paidWith = {
      for (final account in data.accounts)
        if (account.currency == currency && account.isActive)
          'a:${account.id}': account.label,
      for (final card in data.cards)
        if (card.currency == currency && card.isActive)
          'c:${card.id}': card.label,
    };
    final values = await showFormSheet(
      context,
      title: 'Add an expense',
      description: 'For cash spending and anything no message reported.',
      submitLabel: 'Add',
      fields: [
        const AmountSpec('amount', 'Amount', currency: currency),
        const TextSpec('merchant', 'Where'),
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
        ),
        if (paidWith.isNotEmpty)
          ChoiceSpec<String>(
            'paidWith',
            'Paid with',
            options: paidWith,
            noneLabel: 'Not specified',
          ),
        DateSpec('date', 'Date', initial: services.localNow),
      ],
    );
    if (values == null || !context.mounted) return;
    final source = values['paidWith'] as String?;
    await runAction(
      context,
      () => services.review.recordManual(
        amountMinor: values['amount']! as int,
        currency: currency,
        merchantName: values['merchant'] as String?,
        categoryId: values['category'] as String?,
        accountId: source != null && source.startsWith('a:')
            ? source.substring(2)
            : null,
        creditCardId: source != null && source.startsWith('c:')
            ? source.substring(2)
            : null,
        at: services.instantFor(values['date'] as DateTime?),
      ),
      success: 'Added',
    );
  }

  /// Optional tags next to the category, with earlier tags as suggestions.
  static CustomSpec<List<String>> tagsField({
    required List<String> initial,
    required List<String> suggestions,
    bool Function(Map<String, Object?> values)? visibleWhen,
  }) => CustomSpec<List<String>>(
    'tags',
    'Tags',
    initial: initial,
    visibleWhen: visibleWhen,
    builder: (context, value, onChanged) =>
        TagsField(value: value, onChanged: onChanged, suggestions: suggestions),
  );

  /// The category field of a form: a searchable drop-down that can also
  /// split the amount across categories. A category is always needed, since
  /// choosing it is what counts the expense; the field itself insists on it.
  static CustomSpec<CategoryChoice> categoryField(
    BuildContext context, {
    required CategoryChoice initial,
    required int totalMinor,
    required String currency,
    String? title,
    bool Function(Map<String, Object?> values)? visibleWhen,
  }) {
    final categories = context.read<AppServices>().categories;
    return CustomSpec<CategoryChoice>(
      'category',
      'Category',
      initial: initial,
      visibleWhen: visibleWhen,
      builder: (context, value, onChanged) => CategoryChoiceField(
        value: value,
        onChanged: onChanged,
        totalMinor: totalMinor,
        currency: currency,
        title: title,
        required: true,
        onCreate: categories.add,
      ),
    );
  }
}
