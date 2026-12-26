import '../../../core/money.dart';
import '../../accounts/domain/bank_account.dart';
import '../../accounts/domain/credit_card.dart';
import '../../events/domain/financial_event_type.dart';
import '../domain/categories.dart';
import '../domain/categorizer.dart';
import '../domain/classification/classification_result.dart';
import '../domain/classification/instrument_resolver.dart';
import '../domain/merchant_rules.dart';
import '../domain/parsed_event.dart';

/// The user's instruments and rules a message is read against.
class ClassificationContext {
  const ClassificationContext({
    required this.accounts,
    required this.cards,
    required this.book,
  });

  final List<BankAccount> accounts;
  final List<CreditCard> cards;
  final RuleBook book;

  InstrumentResolver get resolver => InstrumentResolver(
    RegisteredInstruments(accounts: accounts, cards: cards),
  );

  /// The active account a message means. The digits must fit, the
  /// institution must not contradict and the match must be unique.
  BankAccount? account(String? digits, {String? institution}) =>
      resolver.account(digits, institution: institution);

  /// See [account].
  CreditCard? card(String? digits, {String? institution}) =>
      resolver.card(digits, institution: institution);
}

/// What becomes of a message.
enum Disposition {
  /// Spending or a refund whose category every rule was certain about.
  count,

  /// Spending or a refund that waits for the user to categorise or skip.
  ask,

  /// Not spending. Nothing is recorded.
  skip,
}

class ClassifiedEvent {
  const ClassifiedEvent({
    required this.disposition,
    required this.type,
    required this.explanation,
    required this.paymentSource,
    this.accountId,
    this.creditCardId,
    this.categoryId,
    this.merchantId,
    this.merchantName,
    this.merchantKey,
    this.settlementCurrency,
    this.unclear = false,
    this.eitherSide = false,
    this.alternativeType,
    this.alternativeIsNotSpending = false,
  });

  final Disposition disposition;
  final FinancialEventType type;

  /// The rule that decided, or what the user should know before deciding.
  final String explanation;
  final String paymentSource;
  final String? accountId;
  final String? creditCardId;

  /// The category of a counted event, or the suggestion for one that asks.
  final String? categoryId;
  final String? merchantId;
  final String? merchantName;
  final String? merchantKey;

  /// Set when the message states its amount in another currency than the
  /// account or card is kept in. The amount actually debited or credited
  /// is then unknown until the user enters it; nothing is converted.
  final String? settlementCurrency;

  /// The parser found missing or conflicting evidence.
  final bool unclear;

  /// The message may refer to a debit card/bank account or a credit card.
  final bool eitherSide;

  /// The other categorisable reading of the event.
  final FinancialEventType? alternativeType;

  /// The other reading is something that is not spending, such as a credit
  /// to a bank account or a payment received on a card.
  final bool alternativeIsNotSpending;
}

/// Decides with explicit rules whether a parsed message is spending and, if
/// so, in which category.
///
/// Only purchases, fees, interest and refunds are of interest. Transfers
/// between own accounts, card bill payments, investments and money received
/// are not spending and are left alone. Spending is counted by itself only
/// when its category, its instrument and the message are all certain;
/// otherwise it waits for the user, who may also skip it.
class EventClassifier {
  const EventClassifier({this.countBuiltInRules = true});

  /// Whether the built-in merchant catalogue and keywords may count an
  /// expense without asking. The app turns this off so that only the
  /// user's own choices categorise anything by themselves.
  final bool countBuiltInRules;

  ClassifiedEvent classify(ParsedEvent event, ClassificationContext context) {
    final account = context.account(
      event.accountLast4,
      institution: event.accountInstitution,
    );
    final usesCard = switch (event.kind) {
      ParsedKind.cardPurchase ||
      ParsedKind.cardRefund ||
      ParsedKind.cardPaymentReceived ||
      ParsedKind.cardFee ||
      ParsedKind.cardInterest => true,
      _ => false,
    };
    final card = usesCard
        ? context.card(event.cardLast4, institution: event.cardInstitution)
        : null;
    final instrumentKnown = usesCard ? card != null : account != null;
    final settlementCurrency =
        (usesCard ? card?.currency : account?.currency) ??
        Money.defaultCurrency;
    final foreign = event.currency != settlementCurrency;
    final paymentSource = usesCard
        ? card?.label ??
              (event.cardLast4 == null ? 'Card' : 'Card ••${event.cardLast4}')
        : account?.label ??
              (event.accountLast4 == null
                  ? 'Bank account'
                  : 'Account ••${event.accountLast4}');
    final categorization = Categorizer(context.book).categorize(
      merchantRaw: event.merchantRaw,
      accountId: usesCard ? null : account?.id,
      creditCardId: usesCard ? card?.id : null,
    );

    ClassifiedEvent skip(String why) => ClassifiedEvent(
      disposition: Disposition.skip,
      type: FinancialEventType.unknown,
      explanation: why,
      paymentSource: paymentSource,
    );

    /// [certain] is false when the user has to say whether this was spent
    /// at all. [title] replaces the payee for events that have none.
    ClassifiedEvent spending(
      FinancialEventType type, {
      String? categoryId,
      bool certain = true,
      String? note,
      String? title,
    }) {
      // Only a payee the user already decided about counts by itself when
      // [countBuiltInRules] is off; built-in merchants and keywords then
      // stay suggestions that wait for a tap.
      final counts =
          certain &&
          categoryId != null &&
          (countBuiltInRules ||
              categorization.level == CategorizationLevel.userRule) &&
          instrumentKnown &&
          !foreign &&
          event.confidence == ConfidenceLevel.high;
      return ClassifiedEvent(
        disposition: counts ? Disposition.count : Disposition.ask,
        type: type,
        explanation: counts
            ? categorization.explanation
            : [
                if (foreign)
                  'The message states '
                      '${Money.format(event.amountMinor, event.currency)}. '
                      'Enter what was actually '
                      '${event.isOutflow ? 'debited' : 'credited'} in '
                      '$settlementCurrency; nothing is converted',
                ?note,
                ...event.issues,
              ].join('. '),
        paymentSource: paymentSource,
        accountId: usesCard ? null : account?.id,
        creditCardId: usesCard ? card?.id : null,
        categoryId: categoryId,
        merchantId: title == null ? categorization.merchantId : null,
        merchantName: title ?? categorization.merchantName,
        merchantKey: title != null || categorization.merchantId == null
            ? null
            : Merchant.keyOf(event.merchantRaw ?? ''),
        settlementCurrency: foreign ? settlementCurrency : null,
        unclear: event.confidence != ConfidenceLevel.high,
        eitherSide: event.instrumentUncertain,
        alternativeType: switch (event.alternativeKind) {
          ParsedKind.bankDebit => FinancialEventType.bankDebit,
          ParsedKind.bankRefund => FinancialEventType.bankRefund,
          ParsedKind.cardRefund => FinancialEventType.creditCardRefund,
          _ => null,
        },
        alternativeIsNotSpending:
            event.alternativeKind == ParsedKind.cardPaymentReceived ||
            event.alternativeKind == ParsedKind.bankCredit,
      );
    }

    if (categorization.skip) return skip(categorization.explanation);
    // What the user decided about a payee outranks every built-in rule.
    final userCategory = categorization.level == CategorizationLevel.userRule
        ? categorization.categoryId
        : null;

    switch (event.kind) {
      case ParsedKind.cardPurchase:
        return spending(
          FinancialEventType.creditCardPurchase,
          categoryId: categorization.categoryId,
        );
      case ParsedKind.cardRefund:
        return spending(
          FinancialEventType.creditCardRefund,
          categoryId: categorization.categoryId,
        );
      case ParsedKind.bankRefund:
        return spending(
          FinancialEventType.bankRefund,
          categoryId: categorization.categoryId,
        );
      case ParsedKind.cardFee:
        return spending(
          FinancialEventType.creditCardFee,
          categoryId: Categories.fees,
        );
      case ParsedKind.cardInterest:
        return spending(
          FinancialEventType.creditCardInterest,
          categoryId: Categories.fees,
        );
      case ParsedKind.cardPaymentReceived:
        return skip('A payment received on a card is not spending');
      case ParsedKind.salaryCredit:
      case ParsedKind.dividendCredit:
      case ParsedKind.bankCredit:
        return skip('Money received is not spending');
      case ParsedKind.investmentDebit:
        return userCategory == null
            ? skip('Investing is not spending')
            : spending(FinancialEventType.bankDebit, categoryId: userCategory);
      case ParsedKind.atmWithdrawal:
        return userCategory == null
            ? spending(
                FinancialEventType.bankDebit,
                categoryId: Categories.cash,
                certain: false,
                note: 'Cash was withdrawn. Count it only if it was spent',
                title: 'Cash withdrawal',
              )
            : spending(FinancialEventType.bankDebit, categoryId: userCategory);
      case ParsedKind.bankDebit:
        if (userCategory != null) {
          return spending(
            FinancialEventType.bankDebit,
            categoryId: userCategory,
          );
        }
        final beneficiary = context.account(event.counterpartyLast4);
        if (beneficiary != null && beneficiary.id != account?.id) {
          return skip(
            'The money went to your own account ${beneficiary.label}',
          );
        }
        // Card purchases were counted when they were made; paying the bill
        // must not count them again.
        final paidCard = event.cardLast4 == null
            ? context.card(event.counterpartyLast4)
            : context.card(
                    event.cardLast4,
                    institution: event.cardInstitution,
                  ) ??
                  context.card(event.counterpartyLast4);
        if (paidCard != null) {
          return skip('The debit pays your card ${paidCard.label}');
        }
        if (event.hints.contains(ParsedHint.mentionsCardBill)) {
          return skip('The debit pays a credit card bill');
        }
        return spending(
          FinancialEventType.bankDebit,
          categoryId: categorization.categoryId,
        );
    }
  }
}
