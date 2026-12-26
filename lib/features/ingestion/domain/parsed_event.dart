import 'classification/classification_result.dart';

/// What a message says happened, before the user's accounts and rules decide
/// whether it is spending.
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
    this.accountInstitution,
    this.cardInstitution,
    this.confidence = ConfidenceLevel.high,
    this.issues = const [],
    this.instrumentUncertain = false,
    this.alternativeKind,
  });

  final ParsedKind kind;

  /// In [currency], which is the currency the message states and not
  /// necessarily the one the account or card is kept in.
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

  /// Bank codes of the institutions the message names for the account and
  /// the card. Null when it names none, as statement rows do.
  final String? accountInstitution;
  final String? cardInstitution;

  /// How well the message supports [kind].
  final ConfidenceLevel confidence;

  /// What is missing or contradictory, in words.
  final List<String> issues;

  /// The message names a card that may be a debit or a credit card.
  final bool instrumentUncertain;

  /// The other reading of the message when [kind] is not certain.
  final ParsedKind? alternativeKind;

  bool get isOutflow =>
      kind == ParsedKind.bankDebit ||
      kind == ParsedKind.cardPurchase ||
      kind == ParsedKind.cardFee ||
      kind == ParsedKind.cardInterest ||
      kind == ParsedKind.atmWithdrawal ||
      kind == ParsedKind.investmentDebit;
}

sealed class ParseOutcome {
  const ParseOutcome();
}

class ParsedEventOutcome extends ParseOutcome {
  const ParsedEventOutcome(this.event);

  final ParsedEvent event;
}

/// A message that reports no transaction of its own, such as a card
/// statement notice. Nothing is recorded for it.
class ParsedNotice extends ParseOutcome {
  const ParsedNotice();
}

/// The message looks financial but could not be understood. [reason] is a
/// short code, never message content.
class ParseFailure extends ParseOutcome {
  const ParseFailure(this.reason);

  final String reason;
}
