import '../../../core/money.dart';
import 'message_source.dart';
import 'parsed_event.dart';

/// Rule-based parser for bank, card and UPI alerts. Every decision is a
/// regular expression or keyword test; nothing is learned or guessed.
class FinancialMessageParser {
  const FinancialMessageParser({
    this.localOffset = const Duration(hours: 5, minutes: 30),
  });

  /// Bump when rules change so checkpoints record which rules produced them.
  static const int version = 1;

  /// Offset from UTC of the dates and times printed in messages.
  final Duration localOffset;

  static const Map<String, String> _currencyCodes = {
    'rs': 'INR',
    'rs.': 'INR',
    'inr': 'INR',
    '₹': 'INR',
    'usd': 'USD',
    r'$': 'USD',
    'eur': 'EUR',
    '€': 'EUR',
    'gbp': 'GBP',
    '£': 'GBP',
    'aed': 'AED',
    'sgd': 'SGD',
  };

  static const List<String> _months = [
    'jan',
    'feb',
    'mar',
    'apr',
    'may',
    'jun',
    'jul',
    'aug',
    'sep',
    'oct',
    'nov',
    'dec',
  ];

  static RegExp _rx(String pattern, {bool caseSensitive = false}) =>
      RegExp(pattern, caseSensitive: caseSensitive);

  static final RegExp _amount = _rx(
    r'(INR|Rs\.?|₹|USD|EUR|GBP|AED|SGD|\$|€|£)\s*([0-9][0-9,]*(?:\.[0-9]{1,2})?)',
  );
  static final RegExp _bareAmount = _rx(
    r'(?:debited|credited)\s+(?:by|with|for)\s+([0-9][0-9,]*(?:\.[0-9]{1,2})?)',
  );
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

  static final RegExp _debitVerb = _rx(
    r'\b(debited|deducted|paid|sent|transferred|spent|purchase|withdrawn|'
    r'charged|levied)\b',
  );
  static final RegExp _creditVerb = _rx(r'\b(credited|deposited|received)\b');
  static final RegExp _refund = _rx(r'\b(refund(ed)?|reversal|reversed)\b');
  static final RegExp _paymentReceived = _rx(
    r'payment.{0,40}received|received.{0,40}payment|payment.{0,30}credited',
  );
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
  static final RegExp _transfer = _rx(
    r'\b(neft|imps|rtgs|transfer(red)?|trf|self)\b',
  );
  static final RegExp _debitCard = _rx(r'debit\s+card');

  static final RegExp _statement = _rx(r'\bstatement\b');
  static final RegExp _totalDue = _rx(
    r'total\s+(?:amount\s+)?due\D{0,12}?([0-9][0-9,]*(?:\.[0-9]{1,2})?)',
  );
  static final RegExp _minimumDue = _rx(
    r'min(?:imum)?\.?\s+(?:amount\s+)?due\D{0,12}?([0-9][0-9,]*(?:\.[0-9]{1,2})?)',
  );
  static final RegExp _dueDate = _rx(r'due\s*(?:date|by|on)');

  static final List<RegExp> _merchantPatterns = [
    _rx(r'\bVPA\s+([\w.\-]+)@\w+'),
    _rx(
      r"\bat\s+([A-Za-z0-9][\w &*.'\-\/]{1,40}?)"
      r'(?=\s+on\b|\s+dated\b|\s*[.,;(]|\s+avl\b|\s+ref\b|\s+txn\b|$)',
    ),
    _rx(
      r"\bon\s+\d{1,2}-[A-Za-z]{3}-\d{2,4}\s+on\s+([A-Za-z0-9][\w &*'\-]{1,40}?)"
      r'(?=\s*[.,;(]|$)',
    ),
    _rx(r"\bIST\s+([A-Za-z0-9][\w &*.'\-]{1,40}?)\s+Avl\b"),
    _rx(r'\btrf to\s+([A-Za-z][A-Za-z .]{1,40}?)(?=\s+Ref|\s*[.,;(]|$)'),
    _rx(
      r"\btowards\s+([A-Za-z0-9][\w &*'\-\/]{1,60}?)"
      r'(?=\s+via\b|\s+ref\b|\s+from\b|\s*[.,;(]|$)',
    ),
    _rx(
      r"\bfrom\s+([A-Z][A-Z0-9 &.']{1,40}?)\s+(?:has been|is|was)\s+credited",
    ),
    _rx(r"\s-\s+([A-Za-z][\w &*'\-]{2,50}?)(?=\s*[.,;(]|$)"),
    _rx(r"\bInfo[:\s]+([A-Za-z0-9][\w &*'\-\/]{1,40}?)(?=\s*[.,;(]|$)"),
    _rx(
      r"\bto\s+([A-Z][A-Z0-9 &.']{2,40}?)(?=\s+on\b|\s+ref\b|\s*[.,;(]|$)",
      caseSensitive: true,
    ),
  ];

  ParseOutcome parse(SourceMessage message) {
    final text = message.body.replaceAll(RegExp(r'\s+'), ' ').trim();
    final isDebitCard = _debitCard.hasMatch(text);
    final cardLast4 = isDebitCard ? null : _card.firstMatch(text)?.group(1);
    final accounts = _accountLast4s(text);

    if (_statement.hasMatch(text) && _totalDue.hasMatch(text)) {
      return _parseStatement(text, cardLast4, message.receivedAtUtc);
    }

    final amount = _findAmount(text);
    if (amount == null || amount.minor <= 0) {
      return const ParseFailure('amount_not_found');
    }
    final kind = _kindOf(
      text,
      hasCard: cardLast4 != null,
      hasAccount: accounts.isNotEmpty,
    );
    if (kind == null) return const ParseFailure('unrecognised_format');

    final date = _findDate(text, message.receivedAtUtc);
    final reference = _findReference(text);
    return ParsedEventOutcome(
      ParsedEvent(
        kind: kind,
        amountMinor: amount.minor,
        currency: amount.currency,
        occurredAtUtc: date.utc,
        dateOnly: date.dateOnly,
        accountLast4: accounts.isEmpty ? null : accounts.first,
        counterpartyLast4: accounts.length > 1 ? accounts[1] : null,
        cardLast4: cardLast4,
        merchantRaw: _findMerchant(text),
        reference: reference,
        hints: _hintsOf(text, kind),
      ),
    );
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
  DateTime? parseLocalDate(String text) => _matchDate(text)?.local;

  ParsedKind? _kindOf(
    String text, {
    required bool hasCard,
    required bool hasAccount,
  }) {
    final debitAt = _debitVerb.firstMatch(text)?.start ?? -1;
    final creditAt = _creditVerb.firstMatch(text)?.start ?? -1;
    if (_refund.hasMatch(text)) {
      return hasCard ? ParsedKind.cardRefund : ParsedKind.bankRefund;
    }
    if (hasCard && _paymentReceived.hasMatch(text)) {
      return ParsedKind.cardPaymentReceived;
    }
    final debitsAccount =
        hasAccount && _rx(r'\b(debited|deducted)\b').hasMatch(text);
    if (hasCard && !debitsAccount) {
      if (_interest.hasMatch(text)) return ParsedKind.cardInterest;
      if (_fee.hasMatch(text)) return ParsedKind.cardFee;
      if (debitAt >= 0) return ParsedKind.cardPurchase;
    }
    if (_atm.hasMatch(text)) return ParsedKind.atmWithdrawal;
    if (creditAt >= 0 && (debitAt < 0 || creditAt < debitAt)) {
      if (_salary.hasMatch(text)) return ParsedKind.salaryCredit;
      if (_dividend.hasMatch(text)) return ParsedKind.dividendCredit;
      return ParsedKind.bankCredit;
    }
    if (debitAt >= 0) {
      return _investment.hasMatch(text)
          ? ParsedKind.investmentDebit
          : ParsedKind.bankDebit;
    }
    return null;
  }

  Set<ParsedHint> _hintsOf(String text, ParsedKind kind) => {
    if (kind == ParsedKind.bankDebit && _cardBill.hasMatch(text))
      ParsedHint.mentionsCardBill,
    if ((kind == ParsedKind.bankDebit || kind == ParsedKind.bankCredit) &&
        _transfer.hasMatch(text))
      ParsedHint.transferLike,
  };

  ({int minor, String currency})? _findAmount(String text) {
    final match = _amount.firstMatch(text);
    if (match != null) {
      final currency =
          _currencyCodes[match.group(1)!.toLowerCase()] ??
          Money.defaultCurrency;
      final minor = Money.tryParseMinor(match.group(2)!, currency: currency);
      return minor == null ? null : (minor: minor, currency: currency);
    }
    final bare = _bareAmount.firstMatch(text);
    if (bare == null) return null;
    final minor = Money.tryParseMinor(bare.group(1)!);
    return minor == null
        ? null
        : (minor: minor, currency: Money.defaultCurrency);
  }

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

  String? _findMerchant(String text) {
    for (final pattern in _merchantPatterns) {
      final value = pattern.firstMatch(text)?.group(1)?.trim();
      if (value != null && value.contains(RegExp(r'[A-Za-z]{2}'))) return value;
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

  ParseOutcome _parseStatement(
    String text,
    String? cardLast4,
    DateTime receivedAtUtc,
  ) {
    if (cardLast4 == null) {
      return const ParseFailure('statement_card_not_found');
    }
    final total = Money.tryParseMinor(_totalDue.firstMatch(text)!.group(1)!);
    final dueAt = _dueDate.firstMatch(text);
    final due = dueAt == null ? null : _matchDate(text.substring(dueAt.end));
    if (total == null || due == null) {
      return const ParseFailure('statement_incomplete');
    }
    final minimum = _minimumDue.firstMatch(text)?.group(1);
    final currencyToken = _amount.firstMatch(text)?.group(1)?.toLowerCase();
    return ParsedStatementOutcome(
      ParsedStatement(
        cardLast4: cardLast4,
        totalDueMinor: total,
        minimumDueMinor: minimum == null
            ? 0
            : Money.tryParseMinor(minimum) ?? 0,
        currency: _currencyCodes[currencyToken] ?? Money.defaultCurrency,
        statementDateUtc: receivedAtUtc,
        dueDateUtc: DateTime.utc(
          due.local.year,
          due.local.month,
          due.local.day,
          23,
          59,
        ).subtract(localOffset),
      ),
    );
  }

  ({DateTime utc, bool dateOnly}) _findDate(String text, DateTime receivedUtc) {
    final match = _matchDate(text);
    if (match == null) return (utc: receivedUtc, dateOnly: false);
    final local = match.local;
    final receivedLocal = receivedUtc.add(localOffset);
    final sameDay =
        local.year == receivedLocal.year &&
        local.month == receivedLocal.month &&
        local.day == receivedLocal.day;
    if (!match.hasTime && sameDay) return (utc: receivedUtc, dateOnly: false);
    final utc =
        (match.hasTime
                ? local
                : DateTime.utc(local.year, local.month, local.day, 12))
            .subtract(localOffset);
    final tooLate = utc.isAfter(receivedUtc.add(const Duration(days: 1)));
    final tooEarly = utc.isBefore(
      receivedUtc.subtract(const Duration(days: 400)),
    );
    if (tooLate || tooEarly) return (utc: receivedUtc, dateOnly: false);
    return (utc: utc, dateOnly: !match.hasTime);
  }

  static final RegExp _isoDate = _rx(
    r'\b(\d{4})-(\d{2})-(\d{2})(?:[:T\s](\d{2}):(\d{2})(?::(\d{2}))?)?',
  );
  static final RegExp _numericDate = _rx(
    r'\b(\d{1,2})[-\/](\d{1,2})[-\/](\d{4}|\d{2})\b'
    r'(?:\s+(\d{2}):(\d{2})(?::(\d{2}))?)?',
  );
  static final RegExp _namedDate = _rx(
    r'\b(\d{1,2})[-\s]?([A-Za-z]{3})[A-Za-z]*[-\s,]*(\d{4}|\d{2})\b'
    r'(?:\s+(\d{2}):(\d{2})(?::(\d{2}))?)?',
  );

  /// Returns the date as written, as a UTC-flagged value in local time.
  ({DateTime local, bool hasTime})? _matchDate(String text) {
    ({DateTime local, bool hasTime})? build(
      int year,
      int month,
      int day,
      RegExpMatch match,
      int timeGroup,
    ) {
      if (month < 1 || month > 12 || day < 1 || day > 31) return null;
      final hour = int.tryParse(match.group(timeGroup) ?? '');
      final minute = int.tryParse(match.group(timeGroup + 1) ?? '');
      final second = int.tryParse(match.group(timeGroup + 2) ?? '') ?? 0;
      final hasTime =
          hour != null && minute != null && hour < 24 && minute < 60;
      return (
        local: DateTime.utc(
          year < 100 ? 2000 + year : year,
          month,
          day,
          hasTime ? hour : 0,
          hasTime ? minute : 0,
          hasTime ? second : 0,
        ),
        hasTime: hasTime,
      );
    }

    final candidates = <({int start, ({DateTime local, bool hasTime}) date})>[];
    final iso = _isoDate.firstMatch(text);
    if (iso != null) {
      final date = build(
        int.parse(iso.group(1)!),
        int.parse(iso.group(2)!),
        int.parse(iso.group(3)!),
        iso,
        4,
      );
      if (date != null) candidates.add((start: iso.start, date: date));
    }
    for (final match in _numericDate.allMatches(text)) {
      final date = build(
        int.parse(match.group(3)!),
        int.parse(match.group(2)!),
        int.parse(match.group(1)!),
        match,
        4,
      );
      if (date != null) {
        candidates.add((start: match.start, date: date));
        break;
      }
    }
    for (final match in _namedDate.allMatches(text)) {
      final month = _months.indexOf(match.group(2)!.toLowerCase()) + 1;
      final date = build(
        int.parse(match.group(3)!),
        month,
        int.parse(match.group(1)!),
        match,
        4,
      );
      if (date != null) {
        candidates.add((start: match.start, date: date));
        break;
      }
    }
    if (candidates.isEmpty) return null;
    candidates.sort((a, b) => a.start.compareTo(b.start));
    return candidates.first.date;
  }
}
