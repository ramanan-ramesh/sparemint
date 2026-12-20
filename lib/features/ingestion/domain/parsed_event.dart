/// What a message says happened, before reconciliation with the user's
/// accounts decides the final event type.
enum ParsedKind {
  bankDebit,
  bankCredit,
  bankRefund,
  cardPurchase,
  cardRefund,
  cardPaymentReceived,
  cardFee,
  cardInterest,
  atmWithdrawal,
  salaryCredit,
  dividendCredit,
  investmentDebit,
}

enum ParsedHint {
  /// A debit that names a credit card or a known card-payment descriptor.
  mentionsCardBill,

  /// NEFT, IMPS, RTGS or explicit transfer wording.
  transferLike,
}

/// The minimal facts extracted from one message. Transient: it carries the
/// merchant text and reference only until the event is normalised.
class ParsedEvent {
  const ParsedEvent({
    required this.kind,
    required this.amountMinor,
    required this.currency,
    required this.occurredAtUtc,
    this.dateOnly = false,
    this.accountLast4,
    this.cardLast4,
    this.counterpartyLast4,
    this.merchantRaw,
    this.reference,
    this.hints = const {},
  });

  final ParsedKind kind;
  final int amountMinor;
  final String currency;
  final DateTime occurredAtUtc;

  /// True when the source only knows the day, as statements do.
  final bool dateOnly;
  final String? accountLast4;
  final String? cardLast4;

  /// A second account named by the message, for example the beneficiary.
  final String? counterpartyLast4;
  final String? merchantRaw;

  /// Bank or network transaction reference such as a UPI reference.
  final String? reference;
  final Set<ParsedHint> hints;

  bool get isOutflow =>
      kind == ParsedKind.bankDebit ||
      kind == ParsedKind.cardPurchase ||
      kind == ParsedKind.cardFee ||
      kind == ParsedKind.cardInterest ||
      kind == ParsedKind.atmWithdrawal ||
      kind == ParsedKind.investmentDebit;
}

/// A statement notice. It creates a statement and moves no money.
class ParsedStatement {
  const ParsedStatement({
    required this.cardLast4,
    required this.totalDueMinor,
    required this.currency,
    required this.statementDateUtc,
    required this.dueDateUtc,
    this.minimumDueMinor = 0,
  });

  final String cardLast4;
  final int totalDueMinor;
  final int minimumDueMinor;
  final String currency;
  final DateTime statementDateUtc;
  final DateTime dueDateUtc;
}

sealed class ParseOutcome {
  const ParseOutcome();
}

class ParsedEventOutcome extends ParseOutcome {
  const ParsedEventOutcome(this.event);

  final ParsedEvent event;
}

class ParsedStatementOutcome extends ParseOutcome {
  const ParsedStatementOutcome(this.statement);

  final ParsedStatement statement;
}

/// The message looks financial but could not be understood. [reason] is a
/// short code, never message content.
class ParseFailure extends ParseOutcome {
  const ParseFailure(this.reason);

  final String reason;
}
