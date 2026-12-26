import 'financial_indicators.dart';

/// The kind of instrument a message is about.
enum FinancialInstrument { bankAccount, creditCard, unknown }

/// What the affected account or card reports. A card debit raises what is
/// owed; a card credit lowers it.
enum MoneyDirection { debit, credit, unknown }

enum TransactionNature {
  purchase,
  refund,
  billPayment,
  transfer,
  salary,
  dividend,
  investment,
  interest,
  fee,
  cashWithdrawal,
  unknown,
}

/// The supported message types. Everything else is [unknown].
enum MessageClass {
  bankAccountCredit('Bank account credit'),
  bankAccountDebit('Bank account debit'),
  creditCardRefund('Credit-card refund'),
  creditCardBillPayment('Credit-card bill payment'),
  creditCardPurchase('Credit-card purchase'),
  unknown('Unknown');

  const MessageClass(this.label);

  final String label;
}

/// How well the evidence supports a classification. Only [high] may be
/// applied without the user confirming it.
enum ConfidenceLevel { high, medium, low }

/// Why a message is not a completed transaction.
enum Rejection {
  /// No amount belongs to the reported action.
  amountNotFound('amount_not_found'),

  /// Neither a debit nor a credit of the user's instrument was found.
  unrecognised('unrecognised_format');

  const Rejection(this.code);

  final String code;
}

/// A date read from a message.
class MessageDate {
  const MessageDate({
    required this.utc,
    this.dateOnly = false,
    this.fromMessage = false,
    this.yearInferred = false,
    this.implausible = false,
  });

  final DateTime utc;

  /// True when the message gave a day without a time.
  final bool dateOnly;

  /// False when the received time stands in for a missing date.
  final bool fromMessage;

  /// The message gave no year; it was taken from the received time.
  final bool yearInferred;

  /// The message gave a date that cannot be right, or no usable year.
  final bool implausible;
}

/// The outcome of every stage for one message, so that a suggestion can be
/// explained and each stage tested on its own.
class ClassificationResult {
  const ClassificationResult({
    required this.instrument,
    required this.direction,
    required this.nature,
    required this.confidence,
    required this.date,
    this.evidence = const [],
    this.issues = const [],
    this.alternative,
    this.amount,
    this.amounts = const [],
    this.primary,
    this.institution,
    this.counterpartAccount,
    this.namedCard,
    this.merchant,
    this.reference,
    this.accountId,
    this.creditCardId,
    this.instrumentUncertain = false,
    this.transferLike = false,
    this.rejection,
  });

  final FinancialInstrument instrument;
  final MoneyDirection direction;
  final TransactionNature nature;
  final ConfidenceLevel confidence;

  /// The rules that matched, in words.
  final List<String> evidence;

  /// What is missing or contradictory.
  final List<String> issues;

  /// The second most likely type when the evidence does not settle it.
  final MessageClass? alternative;

  /// The amount of the reported action, in the currency the message states.
  final MoneyMention? amount;

  /// Every amount in the message with its role.
  final List<MoneyMention> amounts;

  /// The account or card the action applies to.
  final InstrumentMention? primary;

  /// Bank code of the institution [primary] belongs to.
  final String? institution;

  /// A second account named by the message, such as the beneficiary.
  final InstrumentMention? counterpartAccount;

  /// A credit card named by a bank debit, as a bill payment does.
  final InstrumentMention? namedCard;
  final MessageDate date;
  final String? merchant;
  final String? reference;

  /// The registered instrument the message was matched to, if any.
  final String? accountId;
  final String? creditCardId;

  /// A card that could be a debit or a credit card.
  final bool instrumentUncertain;

  /// NEFT, IMPS, RTGS or explicit transfer wording.
  final bool transferLike;
  final Rejection? rejection;

  bool get isTransaction => rejection == null;

  MessageClass get classification {
    if (!isTransaction || instrumentUncertain) return MessageClass.unknown;
    return switch ((instrument, direction)) {
      (FinancialInstrument.bankAccount, MoneyDirection.credit) =>
        MessageClass.bankAccountCredit,
      (FinancialInstrument.bankAccount, MoneyDirection.debit) =>
        MessageClass.bankAccountDebit,
      (FinancialInstrument.creditCard, MoneyDirection.debit) =>
        MessageClass.creditCardPurchase,
      (FinancialInstrument.creditCard, MoneyDirection.credit) =>
        nature == TransactionNature.billPayment
            ? MessageClass.creditCardBillPayment
            : nature == TransactionNature.refund
            ? MessageClass.creditCardRefund
            : MessageClass.unknown,
      _ => MessageClass.unknown,
    };
  }
}
