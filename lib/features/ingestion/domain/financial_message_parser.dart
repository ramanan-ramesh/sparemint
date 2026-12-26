import 'classification/classification_result.dart';
import 'classification/financial_indicators.dart';
import 'classification/instrument_resolver.dart';
import 'classification/message_classifier.dart';
import 'classification/message_date_extractor.dart';
import 'message_source.dart';
import 'parsed_event.dart';

/// Rule-based parser for bank, card and UPI alerts. Messages are classified
/// by [MessageClassifier]; statement rows are read here. Every decision is a
/// regular expression or keyword test; nothing is learned or guessed.
class FinancialMessageParser {
  const FinancialMessageParser({
    this.localOffset = const Duration(hours: 5, minutes: 30),
  });

  /// Bump when rules change so checkpoints record which rules produced them.
  static const int version = 3;

  /// Offset from UTC of the dates and times printed in messages.
  final Duration localOffset;

  MessageClassifier get classifier =>
      MessageClassifier(localOffset: localOffset);

  MessageDateExtractor get _dates =>
      MessageDateExtractor(localOffset: localOffset);

  static RegExp _rx(String pattern, {bool caseSensitive = false}) =>
      RegExp(pattern, caseSensitive: caseSensitive);

  static final RegExp _card = _rx(
    r'card\s*(?:no\.?|number|ending(?:\s+(?:with|in))?)?\s*[:\-]?\s*'
    r'(?:[x*]+[\s-]?)*(\d{4})\b',
  );
  static final RegExp _account = _rx(
    r'(?:a\/c|acct?|account)\s*(?:no\.?|number|ending(?:\s+(?:with|in))?)?'
    r'\s*[:\-]?\s*(?:[x*]+[\s-]?)*(\d{3,})\b',
  );
  static final RegExp _reference = _rx(
    r'(?:UPI\s*Ref(?:erence)?(?:\s*No\.?)?|Ref(?:erence)?\s*(?:No\.?|Number|ID)?|'
    r'Refno|RRN|UTR|Txn\s*(?:ID|No\.?))\s*[:.\-]?\s*([A-Za-z0-9]{6,22})\b',
  );

  static final RegExp _refund = _rx(r'\b(refund(ed)?|reversal|reversed)\b');
  static final RegExp _interest = _rx(r'\binterest\b|finance charge');
  static final RegExp _fee = _rx(
    r'\bfees?\b|charges?\s+(of|levied)|\blevied\b|surcharge',
  );
  static final RegExp _atm = _rx(r'\batm\b|cash withdrawal|\bwithdrawn\b');
  static final RegExp _salary = _rx(r'\bsalary\b|\bsal\b');
  static final RegExp _dividend = _rx(r'\bdividend\b|\bdiv\b');
  static final RegExp _investment = _rx(
    r'\bsip\b|mutual\s*fund|\bmf\b|\bamc\b|zerodha|groww|kuvera|\bnps\b|\bppf\b',
  );
  static final RegExp _cardBill = _rx(
    r'credit\s*card|\bcc\s*(bill|pay(ment)?|pymt)|card\s*(bill|payment|dues)|'
    r'\bcred\b|billdesk',
  );
  static final RegExp _statement = _rx(r'\bstatement\b');
  static final RegExp _totalDue = _rx(r'total\s+(?:amount\s+)?due');

  /// Reads one message. [instruments] are the user's accounts and cards;
  /// they tell a credit card from a debit card and the user's account from
  /// the other party's, but never override what the message says.
  ParseOutcome parse(
    SourceMessage message, {
    RegisteredInstruments instruments = RegisteredInstruments.none,
  }) {
    final text = message.body.replaceAll(RegExp(r'\s+'), ' ').trim();
    // A statement notice states what is due. Its amounts are not a
    // transaction.
    if (_statement.hasMatch(text) && _totalDue.hasMatch(text)) {
      return const ParsedNotice();
    }
    final result = classifier.classify(message, instruments: instruments);
    return result.isTransaction
        ? ParsedEventOutcome(eventOf(result))
        : ParseFailure(result.rejection!.code);
  }

  /// The event a classified transaction stands for.
  ParsedEvent eventOf(ClassificationResult result) {
    final amount = result.amount!;
    final kind = _kindOf(result.instrument, result.direction, result.nature);
    final primary = result.primary;
    final cardSide = result.instrument == FinancialInstrument.creditCard;
    final ownAccount = !cardSide && primary?.kind == MentionKind.account;
    return ParsedEvent(
      kind: kind,
      amountMinor: amount.minor,
      currency: amount.currency,
      occurredAtUtc: result.date.utc,
      dateOnly: result.date.dateOnly,
      accountLast4: ownAccount
          ? primary!.digits
          : cardSide
          ? result.counterpartAccount?.digits
          : null,
      accountInstitution: ownAccount ? result.institution : null,
      counterpartyLast4: ownAccount ? result.counterpartAccount?.digits : null,
      cardLast4: cardSide ? primary?.digits : result.namedCard?.digits,
      cardInstitution: cardSide
          ? result.institution
          : result.namedCard?.institution,
      merchantRaw: result.merchant,
      reference: result.reference,
      hints: {
        if (kind == ParsedKind.bankDebit &&
            (result.nature == TransactionNature.billPayment ||
                result.namedCard?.kind == MentionKind.creditCard))
          ParsedHint.mentionsCardBill,
        if ((kind == ParsedKind.bankDebit || kind == ParsedKind.bankCredit) &&
            result.transferLike)
          ParsedHint.transferLike,
      },
      confidence: result.confidence,
      issues: result.issues,
      instrumentUncertain: result.instrumentUncertain,
      alternativeKind: switch (result.alternative) {
        MessageClass.creditCardBillPayment => ParsedKind.cardPaymentReceived,
        MessageClass.bankAccountDebit => ParsedKind.bankDebit,
        MessageClass.bankAccountCredit => ParsedKind.bankCredit,
        _ => null,
      },
    );
  }

  static ParsedKind _kindOf(
    FinancialInstrument instrument,
    MoneyDirection direction,
    TransactionNature nature,
  ) {
    final debit = direction == MoneyDirection.debit;
    if (instrument == FinancialInstrument.creditCard) {
      if (!debit) {
        return nature == TransactionNature.billPayment
            ? ParsedKind.cardPaymentReceived
            : ParsedKind.cardRefund;
      }
      return switch (nature) {
        TransactionNature.interest => ParsedKind.cardInterest,
        TransactionNature.fee => ParsedKind.cardFee,
        _ => ParsedKind.cardPurchase,
      };
    }
    if (!debit) {
      return switch (nature) {
        TransactionNature.refund => ParsedKind.bankRefund,
        TransactionNature.salary => ParsedKind.salaryCredit,
        TransactionNature.dividend => ParsedKind.dividendCredit,
        _ => ParsedKind.bankCredit,
      };
    }
    return switch (nature) {
      TransactionNature.cashWithdrawal => ParsedKind.atmWithdrawal,
      TransactionNature.investment => ParsedKind.investmentDebit,
      _ => ParsedKind.bankDebit,
    };
  }

  /// Builds the event for one row of a bank or card statement.
  ParsedEvent fromStatementRow({
    required String description,
    required int amountMinor,
    required bool isDebit,
    required DateTime localDate,
    required String currency,
    String? accountLast4,
    String? cardLast4,
    String? reference,
  }) {
    final ParsedKind kind;
    if (cardLast4 != null) {
      if (isDebit) {
        kind = _interest.hasMatch(description)
            ? ParsedKind.cardInterest
            : _fee.hasMatch(description)
            ? ParsedKind.cardFee
            : ParsedKind.cardPurchase;
      } else {
        kind = _refund.hasMatch(description)
            ? ParsedKind.cardRefund
            : _rx(
                r'payment|thank you|\bbbps\b|\bneft\b|\bimps\b',
              ).hasMatch(description)
            ? ParsedKind.cardPaymentReceived
            : ParsedKind.cardRefund;
      }
    } else if (isDebit) {
      kind = _atm.hasMatch(description)
          ? ParsedKind.atmWithdrawal
          : _investment.hasMatch(description)
          ? ParsedKind.investmentDebit
          : ParsedKind.bankDebit;
    } else {
      kind = _refund.hasMatch(description)
          ? ParsedKind.bankRefund
          : _salary.hasMatch(description)
          ? ParsedKind.salaryCredit
          : _dividend.hasMatch(description)
          ? ParsedKind.dividendCredit
          : ParsedKind.bankCredit;
    }
    final mentioned = _accountLast4s(
      description,
    ).where((last4) => last4 != accountLast4).toList();
    return ParsedEvent(
      kind: kind,
      amountMinor: amountMinor,
      currency: currency,
      occurredAtUtc: DateTime.utc(
        localDate.year,
        localDate.month,
        localDate.day,
        12,
      ).subtract(localOffset),
      dateOnly: true,
      accountLast4: accountLast4,
      cardLast4: cardLast4,
      counterpartyLast4:
          mentioned.firstOrNull ??
          (cardLast4 == null ? _card.firstMatch(description)?.group(1) : null),
      merchantRaw: _merchantFromDescription(description),
      reference: reference ?? _findReference(description),
      hints: _hintsOf(description, kind),
    );
  }

  /// Parses `dd-MM-yy`, `dd/MM/yyyy`, `yyyy-MM-dd`, `dd-MMM-yy`, `ddMMMyy`
  /// and `dd MMM yyyy` into a local calendar date.
  DateTime? parseLocalDate(String text) => _dates.parseLocalDate(text);

  Set<ParsedHint> _hintsOf(String text, ParsedKind kind) => {
    if (kind == ParsedKind.bankDebit && _cardBill.hasMatch(text))
      ParsedHint.mentionsCardBill,
  };

  List<String> _accountLast4s(String text) {
    final found = <String>[];
    for (final match in _account.allMatches(text)) {
      final digits = match.group(1)!;
      final last4 = digits.length > 4
          ? digits.substring(digits.length - 4)
          : digits;
      if (!found.contains(last4)) found.add(last4);
    }
    return found;
  }

  String? _findReference(String text) {
    for (final match in _reference.allMatches(text)) {
      final value = match.group(1)!;
      if (value.contains(RegExp(r'\d'))) return value;
    }
    return null;
  }

  static final RegExp _railToken = _rx(
    r'^(upi|neft|imps|rtgs|pos|ecom|ach|nach|dr|cr|p2m|p2a|mob|inb|by|to|'
    r'transfer|payment|[a-z]{4}0\w{6})$',
  );

  /// Picks the payee out of a statement narration such as
  /// `UPI/634512345678/SWIGGY/swiggy@icici`.
  String? _merchantFromDescription(String description) {
    final segments = description
        .split(RegExp(r'[\/|]|\s-\s'))
        .map((segment) => segment.trim())
        .where((segment) => segment.isNotEmpty);
    for (final segment in segments) {
      if (_railToken.hasMatch(segment)) continue;
      final handle = segment.contains('@') ? segment.split('@').first : segment;
      if (RegExp(r'[A-Za-z]{3}').hasMatch(handle) &&
          !RegExp(r'^\w*\d{6,}\w*$').hasMatch(handle)) {
        return handle.length > 40 ? handle.substring(0, 40) : handle;
      }
    }
    final trimmed = description.trim();
    if (trimmed.isEmpty) return null;
    return trimmed.length > 40 ? trimmed.substring(0, 40) : trimmed;
  }
}
