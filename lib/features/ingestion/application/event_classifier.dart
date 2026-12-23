import '../../accounts/domain/bank_account.dart';
import '../../accounts/domain/credit_card.dart';
import '../../events/domain/financial_event_index_entry.dart';
import '../../events/domain/financial_event_type.dart';
import '../domain/categories.dart';
import '../domain/categorizer.dart';
import '../domain/parsed_event.dart';
import '../domain/review_models.dart';

/// The user's instruments and rules a message is reconciled against.
class ClassificationContext {
  const ClassificationContext({
    required this.accounts,
    required this.cards,
    required this.statements,
    required this.book,
  });

  final List<BankAccount> accounts;
  final List<CreditCard> cards;
  final List<CreditCardStatement> statements;
  final RuleBook book;

  BankAccount? accountByLast4(String? last4) => last4 == null
      ? null
      : accounts
            .where(
              (account) =>
                  account.kind != AccountKind.cashWallet &&
                  account.isActive &&
                  account.last4.isNotEmpty &&
                  account.last4 == last4,
            )
            .firstOrNull;

  CreditCard? cardByLast4(String? last4) => last4 == null
      ? null
      : cards
            .where(
              (card) =>
                  card.isActive && card.last4.isNotEmpty && card.last4 == last4,
            )
            .firstOrNull;
}

class ClassifiedEvent {
  const ClassifiedEvent({
    required this.type,
    required this.confidence,
    required this.explanation,
    required this.paymentSource,
    this.reviewReason,
    this.accountId,
    this.counterAccountId,
    this.creditCardId,
    this.categoryId,
    this.merchantId,
    this.merchantName,
    this.merchantKey,
    this.counterpartFingerprint,
    this.suggestedCreditCardId,
    this.suggestedCounterAccountId,
  });

  final FinancialEventType type;
  final double confidence;

  /// The rule that decided, in words. Shown to the user.
  final String explanation;
  final String paymentSource;

  /// Null when every rule was certain and the event can be applied.
  final ReviewReason? reviewReason;
  final String? accountId;
  final String? counterAccountId;
  final String? creditCardId;
  final String? categoryId;
  final String? merchantId;
  final String? merchantName;
  final String? merchantKey;
  final String? counterpartFingerprint;
  final String? suggestedCreditCardId;
  final String? suggestedCounterAccountId;

  bool get needsReview => reviewReason != null;
}

/// Turns a parsed message into a classified financial event using explicit
/// rules only. Anything uncertain is sent to review; in particular an
/// ambiguous bank debit is never silently treated as a card payment.
class EventClassifier {
  const EventClassifier();

  /// Legs of an own-account transfer may be reported this far apart.
  static const Duration transferMatchWindow = Duration(days: 2);

  /// A payment counts towards a statement from one day before it was
  /// generated until this long after its due date.
  static const Duration statementGrace = Duration(days: 10);

  static const Map<CategorizationLevel, double> _levelConfidence = {
    CategorizationLevel.userRule: 1,
    CategorizationLevel.knownMerchant: 0.95,
    CategorizationLevel.merchantAlias: 0.9,
    CategorizationLevel.descriptionPattern: 0.85,
    CategorizationLevel.accountRule: 0.8,
    CategorizationLevel.unclassified: 0.5,
  };

  static const Set<FinancialEventType> _debitRuleTypes = {
    FinancialEventType.creditCardBillPayment,
    FinancialEventType.internalTransfer,
    FinancialEventType.investmentContribution,
    FinancialEventType.cashWithdrawal,
    FinancialEventType.bankDebit,
  };

  static const Set<FinancialEventType> _creditRuleTypes = {
    FinancialEventType.internalTransfer,
    FinancialEventType.salary,
    FinancialEventType.otherIncome,
    FinancialEventType.bankRefund,
    FinancialEventType.dividend,
    FinancialEventType.investmentWithdrawal,
  };

  ClassifiedEvent classify(
    ParsedEvent event,
    ClassificationContext context, {
    List<FinancialEventIndexEntry> oppositeLegs = const [],
  }) {
    final account = context.accountByLast4(event.accountLast4);
    final card = context.cardByLast4(event.cardLast4);
    final usesCard = switch (event.kind) {
      ParsedKind.cardPurchase ||
      ParsedKind.cardRefund ||
      ParsedKind.cardPaymentReceived ||
      ParsedKind.cardFee ||
      ParsedKind.cardInterest => true,
      _ => false,
    };
    final instrumentKnown = usesCard ? card != null : account != null;
    final paymentSource = usesCard
        ? card?.label ??
              (event.cardLast4 == null
                  ? 'Unknown card'
                  : 'Card ••${event.cardLast4} (not linked)')
        : account?.label ??
              (event.accountLast4 == null
                  ? 'Unknown account'
                  : 'Account ••${event.accountLast4} (not linked)');
    final categorization = Categorizer(context.book).categorize(
      merchantRaw: event.merchantRaw,
      accountId: usesCard ? null : account?.id,
      creditCardId: usesCard ? card?.id : null,
    );
    final merchantKey = categorization.merchantId == null
        ? null
        : _merchantKey(event.merchantRaw);

    ClassifiedEvent build(
      FinancialEventType type, {
      required double confidence,
      required String explanation,
      ReviewReason? reason,
      String? categoryId,
      String? counterAccountId,
      String? creditCardId,
      String? counterpart,
      String? suggestedCard,
      String? suggestedCounterAccount,
    }) {
      final unknownInstrument = !instrumentKnown;
      return ClassifiedEvent(
        type: type,
        confidence: unknownInstrument
            ? (confidence - 0.3).clamp(0.1, 1.0).toDouble()
            : confidence,
        explanation: unknownInstrument
            ? '$explanation. The paying account or card is not linked yet'
            : explanation,
        paymentSource: paymentSource,
        reviewReason:
            reason ?? (unknownInstrument ? ReviewReason.newEvent : null),
        accountId: usesCard ? null : account?.id,
        counterAccountId: counterAccountId,
        creditCardId: usesCard ? card?.id : creditCardId,
        categoryId: type.usesCategory ? categoryId : null,
        merchantId: categorization.merchantId,
        merchantName: categorization.merchantName,
        merchantKey: merchantKey,
        counterpartFingerprint: counterpart,
        suggestedCreditCardId: suggestedCard,
        suggestedCounterAccountId: suggestedCounterAccount,
      );
    }

    ClassifiedEvent categorised(FinancialEventType type) =>
        categorization.level.isResolved && categorization.categoryId != null
        ? build(
            type,
            confidence: _levelConfidence[categorization.level]!,
            explanation: categorization.explanation,
            categoryId: categorization.categoryId,
          )
        : build(
            type,
            confidence: _levelConfidence[CategorizationLevel.unclassified]!,
            explanation: 'No categorisation rule matched this merchant',
            reason: ReviewReason.needsCategory,
          );

    switch (event.kind) {
      case ParsedKind.cardPurchase:
        return categorised(FinancialEventType.creditCardPurchase);
      case ParsedKind.cardRefund:
        return categorised(FinancialEventType.creditCardRefund);
      case ParsedKind.bankRefund:
        return categorised(FinancialEventType.bankRefund);
      case ParsedKind.cardFee:
      case ParsedKind.cardInterest:
        return build(
          event.kind == ParsedKind.cardFee
              ? FinancialEventType.creditCardFee
              : FinancialEventType.creditCardInterest,
          confidence: 0.95,
          explanation: 'Card fees and interest are always spending',
          categoryId: Categories.fees,
        );
      case ParsedKind.cardPaymentReceived:
        return build(
          FinancialEventType.creditCardBillPayment,
          confidence: 0.95,
          explanation: 'The card issuer confirmed a payment',
        );
      case ParsedKind.atmWithdrawal:
        return build(
          FinancialEventType.cashWithdrawal,
          confidence: 0.95,
          explanation: 'Cash withdrawals move money to cash, not spending',
        );
      case ParsedKind.salaryCredit:
        return build(
          FinancialEventType.salary,
          confidence: 0.95,
          explanation: 'The credit is described as salary',
        );
      case ParsedKind.dividendCredit:
        return build(
          FinancialEventType.dividend,
          confidence: 0.9,
          explanation: 'The credit is described as a dividend',
        );
      case ParsedKind.investmentDebit:
        return build(
          FinancialEventType.investmentContribution,
          confidence: 0.7,
          explanation:
              'Looks like an investment contribution. Choose the '
              'holding it belongs to',
          reason: ReviewReason.newEvent,
        );
      case ParsedKind.bankDebit:
        return _classifyDebit(
          event,
          context,
          categorization,
          oppositeLegs,
          account,
          build,
          categorised,
        );
      case ParsedKind.bankCredit:
        return _classifyCredit(
          event,
          context,
          categorization,
          oppositeLegs,
          account,
          build,
        );
    }
  }

  ClassifiedEvent _classifyDebit(
    ParsedEvent event,
    ClassificationContext context,
    CategorizationResult categorization,
    List<FinancialEventIndexEntry> oppositeLegs,
    BankAccount? account,
    _Builder build,
    ClassifiedEvent Function(FinancialEventType type) categorised,
  ) {
    // User-defined classification rule.
    final ruleType = categorization.eventType;
    if (ruleType != null &&
        ruleType != FinancialEventType.bankDebit &&
        _debitRuleTypes.contains(ruleType)) {
      return build(
        ruleType,
        confidence: 1,
        explanation: categorization.explanation,
        creditCardId: categorization.creditCardId,
      );
    }

    // The beneficiary is another own account.
    final beneficiary = context.accountByLast4(event.counterpartyLast4);
    if (beneficiary != null && beneficiary.id != account?.id) {
      return build(
        FinancialEventType.internalTransfer,
        confidence: 0.95,
        explanation: 'The beneficiary is your own account ${beneficiary.label}',
        counterAccountId: beneficiary.id,
      );
    }

    // Card bill payment.
    final namedCard =
        context.cardByLast4(event.cardLast4) ??
        context.cardByLast4(event.counterpartyLast4);
    final statementMatches = [
      for (final card in context.cards)
        if (card.currency == event.currency &&
            _matchesStatement(card, event, context.statements))
          card,
    ];
    if (namedCard != null) {
      return build(
        FinancialEventType.creditCardBillPayment,
        confidence: 0.95,
        explanation: 'The debit names your card ${namedCard.label}',
        creditCardId: namedCard.id,
      );
    }
    if (event.hints.contains(ParsedHint.mentionsCardBill)) {
      final text = (event.merchantRaw ?? '').toUpperCase();
      final issuerMatches = [
        for (final card in context.cards)
          if (card.issuer.isNotEmpty &&
              text.contains(card.issuer.toUpperCase()))
            card,
      ];
      if (issuerMatches.length == 1 &&
          statementMatches.contains(issuerMatches.single)) {
        return build(
          FinancialEventType.creditCardBillPayment,
          confidence: 0.9,
          explanation:
              'Card payment wording, the issuer and the statement '
              'amount all match ${issuerMatches.single.label}',
          creditCardId: issuerMatches.single.id,
        );
      }
      final suggestion = statementMatches.length == 1
          ? statementMatches.single
          : issuerMatches.length == 1
          ? issuerMatches.single
          : null;
      return build(
        FinancialEventType.creditCardBillPayment,
        confidence: suggestion == null ? 0.5 : 0.7,
        explanation: suggestion == null
            ? 'Looks like a card payment, but the card could not be identified'
            : 'Looks like a payment to ${suggestion.label}. Please confirm',
        reason: ReviewReason.possibleCardPayment,
        suggestedCard: suggestion?.id,
      );
    }
    if (statementMatches.isNotEmpty && !categorization.level.isResolved) {
      final suggestion = statementMatches.length == 1
          ? statementMatches.single
          : null;
      return build(
        FinancialEventType.bankDebit,
        confidence: 0.5,
        explanation:
            'The amount equals an unpaid card statement. Confirm '
            'whether this was a card payment',
        reason: ReviewReason.possibleCardPayment,
        suggestedCard: suggestion?.id,
      );
    }

    // Possible own-account transfer.
    if (!categorization.level.isResolved) {
      if (oppositeLegs.isNotEmpty) {
        final leg = oppositeLegs.first;
        return build(
          FinancialEventType.bankDebit,
          confidence: 0.6,
          explanation:
              'A credit of the same amount reached another of your '
              'accounts',
          reason: ReviewReason.ambiguousTransfer,
          counterpart: leg.eventFingerprint,
          suggestedCounterAccount: leg.accountId,
        );
      }
      if (event.hints.contains(ParsedHint.transferLike)) {
        return build(
          FinancialEventType.bankDebit,
          confidence: 0.5,
          explanation: 'Transfer wording without a known beneficiary',
          reason: ReviewReason.ambiguousTransfer,
        );
      }
    }
    return categorised(FinancialEventType.bankDebit);
  }

  ClassifiedEvent _classifyCredit(
    ParsedEvent event,
    ClassificationContext context,
    CategorizationResult categorization,
    List<FinancialEventIndexEntry> oppositeLegs,
    BankAccount? account,
    _Builder build,
  ) {
    final ruleType = categorization.eventType;
    if (ruleType != null && _creditRuleTypes.contains(ruleType)) {
      return build(
        ruleType,
        confidence: 1,
        explanation: categorization.explanation,
        categoryId: categorization.categoryId,
      );
    }
    final sender = context.accountByLast4(event.counterpartyLast4);
    if (sender != null && sender.id != account?.id) {
      return build(
        FinancialEventType.internalTransfer,
        confidence: 0.95,
        explanation: 'The money came from your own account ${sender.label}',
        counterAccountId: sender.id,
      );
    }
    if (oppositeLegs.isNotEmpty) {
      final leg = oppositeLegs.first;
      return build(
        FinancialEventType.otherIncome,
        confidence: 0.6,
        explanation: 'A debit of the same amount left another of your accounts',
        reason: ReviewReason.ambiguousTransfer,
        counterpart: leg.eventFingerprint,
        suggestedCounterAccount: leg.accountId,
      );
    }
    return build(
      FinancialEventType.otherIncome,
      confidence: 0.5,
      explanation: event.hints.contains(ParsedHint.transferLike)
          ? 'Transfer wording without a known sender'
          : 'Credits are not classified automatically',
      reason: event.hints.contains(ParsedHint.transferLike)
          ? ReviewReason.ambiguousTransfer
          : ReviewReason.newEvent,
    );
  }

  /// True when the amount equals what is still due, the total due or the
  /// minimum due of an unpaid statement of [card] and the payment falls into
  /// the statement's payment window.
  bool _matchesStatement(
    CreditCard card,
    ParsedEvent event,
    List<CreditCardStatement> statements,
  ) => statements.any(
    (statement) =>
        statement.creditCardId == card.id &&
        !statement.isSettled &&
        (event.amountMinor == statement.remainingMinor ||
            event.amountMinor == statement.totalDueMinor ||
            (statement.minimumDueMinor > 0 &&
                event.amountMinor == statement.minimumDueMinor)) &&
        !event.occurredAtUtc.isBefore(
          statement.statementDate.subtract(const Duration(days: 1)),
        ) &&
        !event.occurredAtUtc.isAfter(statement.dueDate.add(statementGrace)),
  );

  String? _merchantKey(String? raw) {
    if (raw == null) return null;
    final key = raw.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');
    return key.isEmpty ? null : key;
  }
}

typedef _Builder =
    ClassifiedEvent Function(
      FinancialEventType type, {
      required double confidence,
      required String explanation,
      ReviewReason? reason,
      String? categoryId,
      String? counterAccountId,
      String? creditCardId,
      String? counterpart,
      String? suggestedCard,
      String? suggestedCounterAccount,
    });
