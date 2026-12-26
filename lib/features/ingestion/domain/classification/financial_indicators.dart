import '../../../../core/money.dart';
import 'institution_matcher.dart';
import 'message_normalizer.dart';

/// What an amount in a message stands for. Only [transaction] amounts can be
/// the amount of the reported event.
enum AmountRole { transaction, balance, creditLimit, due, reward }

class MoneyMention {
  const MoneyMention({
    required this.minor,
    required this.currency,
    required this.role,
    required this.start,
    required this.end,
    this.statesCurrency = true,
  });

  final int minor;
  final String currency;
  final AmountRole role;
  final int start;
  final int end;

  /// False for a bare number such as `debited by 120.0`.
  final bool statesCurrency;
}

enum MentionKind { account, creditCard, debitCard, card }

class InstrumentMention {
  const InstrumentMention({
    required this.kind,
    required this.start,
    required this.end,
    required this.clause,
    this.digits,
    this.institution,
    this.bare = false,
  });

  final MentionKind kind;

  /// True when only a masked number such as `XX581` was shown, without the
  /// word account or card.
  final bool bare;

  /// The trailing digits the message shows, usually four.
  final String? digits;

  /// Bank code of the institution named right before the instrument.
  final String? institution;
  final int start;
  final int end;
  final int clause;

  /// `card` and `credit card` with the same digits are one instrument.
  bool sameInstrument(InstrumentMention other) =>
      digits == other.digits &&
      (kind == MentionKind.account) == (other.kind == MentionKind.account);
}

class ActionMention {
  const ActionMention({
    required this.word,
    required this.isDebit,
    required this.isStrong,
    required this.start,
    required this.end,
    required this.clause,
  });

  final String word;
  final bool isDebit;

  /// False for nouns such as `txn`, which only count when no verb is found.
  final bool isStrong;
  final int start;
  final int end;
  final int clause;
}

/// Everything the extractor found, before any conclusion is drawn.
class FinancialIndicators {
  const FinancialIndicators({
    required this.message,
    required this.amounts,
    required this.instruments,
    required this.actions,
    this.messageInstitution,
    this.reference,
    this.creditCardDigits = const {},
    this.mentionsCreditLimit = false,
    this.mentionsCardDues = false,
    this.mentionsBalance = false,
    this.addressesCardmember = false,
  });

  final NormalizedMessage message;
  final List<MoneyMention> amounts;
  final List<InstrumentMention> instruments;
  final List<ActionMention> actions;

  /// The institution that signs or opens the message, or sent it.
  final String? messageInstitution;
  final String? reference;

  /// Digits the message itself treats as a credit card (`BLOCK CC 6980`).
  final Set<String> creditCardDigits;
  final bool mentionsCreditLimit;
  final bool mentionsCardDues;
  final bool mentionsBalance;
  final bool addressesCardmember;

  FinancialIndicators withInstruments(List<InstrumentMention> replaced) =>
      FinancialIndicators(
        message: message,
        amounts: amounts,
        instruments: replaced,
        actions: actions,
        messageInstitution: messageInstitution,
        reference: reference,
        creditCardDigits: creditCardDigits,
        mentionsCreditLimit: mentionsCreditLimit,
        mentionsCardDues: mentionsCardDues,
        mentionsBalance: mentionsBalance,
        addressesCardmember: addressesCardmember,
      );
  String get text => message.masked;
}

/// Second stage: finds amounts, instruments, actions, the institution and
/// the transaction reference independently of one another.
class FinancialIndicatorExtractor {
  const FinancialIndicatorExtractor({
    this.institutions = const InstitutionMatcher(),
  });

  final InstitutionMatcher institutions;

  static RegExp _rx(String pattern) =>
      RegExp(pattern, caseSensitive: false, dotAll: true);

  static const String _number =
      r'((?:[0-9][0-9,]*)?\.[0-9]{1,2}|[0-9][0-9,]*)(?![0-9]|\.[0-9])';

  static const Map<String, String> _symbols = {
    '₹': 'INR',
    r'$': 'USD',
    '€': 'EUR',
    '£': 'GBP',
    '¥': 'JPY',
  };

  /// ISO codes read as a currency in front of a number. Codes that are also
  /// everyday words are left out.
  static const Set<String> _codes = {
    'USD', 'EUR', 'GBP', 'CHF', 'AED', 'SGD', 'JPY', 'AUD', 'CAD', 'NZD', //
    'HKD', 'CNY', 'THB', 'MYR', 'IDR', 'LKR', 'NPR', 'BDT', 'SAR', 'QAR', //
    'ZAR', 'SEK', 'NOK', 'DKK', 'KRW', 'VND', 'PHP', 'RUB', 'PLN', 'CZK', //
    'HUF', 'ILS', 'EGP', 'MXN', 'BRL', 'MUR', 'MVR', 'KES', 'TWD',
  };

  static final RegExp _amount = _rx(
    r'(?:(?<![A-Za-z])(INR|Rs\.?|[A-Za-z]{3})|([₹$€£¥]))\s*' + _number,
  );
  static final RegExp _bareAmount = _rx(
    r'(?:debited|credited)\s+(?:by|with|for)\s+' + _number,
  );

  static final RegExp _limitBefore = _rx(
    r'(?:lmt|limit)\s*(?:is|of|now)?\s*[:\-]?\s*$',
  );
  static final RegExp _balanceBefore = _rx(
    r'\bbal(?:ance)?\b\.?(?:\s+(?:in|of|for)\s+(?:your\s+)?'
    r'(?:a\/c|acct?|account)\s*\S*)?\s*(?:is|of|now)?\s*[:\-]?\s*$',
  );
  static final RegExp _dueBefore = _rx(
    r'(?:\b(?:due|dues|outstanding)\b|\bo\/s)\s*(?:amount|amt)?\s*'
    r'(?:is|of)?\s*[:\-]?\s*$',
  );
  static final RegExp _rewardBefore = _rx(
    r'\b(?:cashback|cash\s*back|rewards?(?:\s+points)?|discount|voucher|'
    r'bonus|up\s*to|above|min(?:imum)?\s+(?:spend|purchase|txn)\s+of)\s*'
    r'(?:of|worth)?\s*$',
  );
  static final RegExp _rewardAfter = _rx(
    r'^\s*(?:cashback|cash\s*back|rewards?|discount|voucher|off\b)',
  );

  static final RegExp _instrument = _rx(
    r'(?<![A-Za-z])(credit\s*card|debit\s*card|card|account|acct|acc|a\/c|'
    r'ac(?=\s*[x*]+\d))(?![A-Za-z])\.?'
    r'(?:\s*(?:no\.?|number|ending(?:\s+(?:with|in))?)?\s*[:\-]?\s*'
    r'(?:[x*]+[\s-]?)*(\d{3,})(?![0-9]))?',
  );
  static final RegExp _bareMask = _rx(
    r'(?<![A-Za-z0-9])[x*]{2,}[\s-]?(\d{3,4})(?![0-9])',
  );
  static final RegExp _addressedToUser = _rx(
    r'\b(?:your|ur)\s+(?:[\w.]+\s+){0,3}$',
  );

  static final RegExp _action = _rx(
    r'(?<![A-Za-z])(debited|deducted|spent|withdrawn|paid|sent|transferred|'
    r'purchased?|charged|levied|credited|deposited|received|refunded|'
    r'reversed|adjusted\s+against|txn|trxn|transaction|transfer)(?![A-Za-z])',
  );
  static final RegExp _creditWord = _rx(
    r'^(credited|deposited|received|refunded|reversed|adjusted)',
  );
  static final RegExp _weakWord = _rx(r'^(txn|trxn|transaction|transfer)$');

  /// Wording that makes an action something that did not happen (yet).
  static final RegExp _notDone = _rx(
    r"(?:\bnot|n't|\bwill be|\bto be|\bshall be|\bwould be|\bif|\bonce|"
    r'\bunless|\bcan be)\s+(?:\w+\s+)?$',
  );

  static final RegExp _blockCreditCard = _rx(r'\bblock\s+cc\s+(\d{4})\b');
  static final RegExp _creditLimit = _rx(
    r'\b(?:avl|avail(?:able)?|credit)\.?\s*(?:cr(?:edit)?\.?\s*)?(?:lmt|limit)\b',
  );
  static final RegExp _cardDues = _rx(
    r'\b(?:total|min(?:imum)?)\.?\s+(?:amount\s+|amt\.?\s+)?due\b|'
    r'\boutstanding\b',
  );
  static final RegExp _balance = _rx(r'\bbal(?:ance)?\b');
  static final RegExp _cardmember = _rx(r'\bcard\s*(?:member|holder)\b');

  static final List<RegExp> _references = [
    _rx(
      r'(?:UPI\s*Ref(?:erence)?\.?(?:\s*No\.?)?|Ref(?:erence)?\s*(?:No\.?|Number|ID)?|'
      r'Refno|RRN|UTR|Txn\s*(?:ID|No\.?))\s*[:.#\-]*\s*([A-Za-z0-9]{6,22})\b',
    ),
    _rx(r'\bUPI\s*[:\-\/]?\s*(\d{9,14})(?![0-9])'),
    _rx(r'\b(?:NEFT|IMPS|RTGS)\s*[:\-\/]\s*([A-Za-z0-9]{8,22})\b'),
  ];

  FinancialIndicators extract(NormalizedMessage message) {
    final text = message.masked;
    final named = institutions.mentions(text);
    final amounts = _amounts(text);
    return FinancialIndicators(
      message: message,
      amounts: amounts,
      instruments: _instruments(message, named),
      actions: _actions(message),
      messageInstitution:
          _signature(text, named) ?? institutions.fromSender(message.sender),
      reference: _reference(text),
      creditCardDigits: {
        for (final match in _blockCreditCard.allMatches(text)) match.group(1)!,
      },
      mentionsCreditLimit:
          _creditLimit.hasMatch(text) ||
          amounts.any((amount) => amount.role == AmountRole.creditLimit),
      mentionsCardDues: _cardDues.hasMatch(text),
      mentionsBalance: _balance.hasMatch(text),
      addressesCardmember: _cardmember.hasMatch(text),
    );
  }

  /// The currency a token in front of a number stands for, if any.
  static String? currencyOf(String token) {
    final lower = token.toLowerCase();
    if (lower == 'rs' || lower == 'rs.' || lower == 'inr') return 'INR';
    final symbol = _symbols[token];
    if (symbol != null) return symbol;
    final code = token.toUpperCase();
    return _codes.contains(code) ? code : null;
  }

  List<MoneyMention> _amounts(String text) {
    final found = <MoneyMention>[];
    var previousEnd = 0;
    for (final match in _amount.allMatches(text)) {
      final currency = currencyOf(match.group(1) ?? match.group(2)!);
      if (currency == null) continue;
      final minor = Money.tryParseMinor(match.group(3)!, currency: currency);
      if (minor == null) continue;
      final from = match.start - 44 > previousEnd
          ? match.start - 44
          : previousEnd;
      final after = text.substring(
        match.end,
        match.end + 24 > text.length ? text.length : match.end + 24,
      );
      found.add(
        MoneyMention(
          minor: minor,
          currency: currency,
          role: _roleOf(text.substring(from, match.start), after),
          start: match.start,
          end: match.end,
        ),
      );
      previousEnd = match.end;
    }
    if (found.any((amount) => amount.role == AmountRole.transaction)) {
      return found;
    }
    final bare = _bareAmount.firstMatch(text);
    final minor = bare == null ? null : Money.tryParseMinor(bare.group(1)!);
    if (bare == null || minor == null) return found;
    final start = bare.end - bare.group(1)!.length;
    if (found.any((amount) => amount.start == start)) return found;
    return [
      ...found,
      MoneyMention(
        minor: minor,
        currency: Money.defaultCurrency,
        role: AmountRole.transaction,
        start: start,
        end: bare.end,
        statesCurrency: false,
      ),
    ]..sort((a, b) => a.start.compareTo(b.start));
  }

  AmountRole _roleOf(String before, String after) {
    if (_limitBefore.hasMatch(before)) return AmountRole.creditLimit;
    if (_balanceBefore.hasMatch(before)) return AmountRole.balance;
    if (_dueBefore.hasMatch(before)) return AmountRole.due;
    if (_rewardBefore.hasMatch(before) || _rewardAfter.hasMatch(after)) {
      return AmountRole.reward;
    }
    return AmountRole.transaction;
  }

  List<InstrumentMention> _instruments(
    NormalizedMessage message,
    List<InstitutionMention> named,
  ) {
    final text = message.masked;
    final found = <InstrumentMention>[];
    for (final match in _instrument.allMatches(text)) {
      final word = match.group(1)!.toLowerCase();
      final kind = word.startsWith('credit')
          ? MentionKind.creditCard
          : word.startsWith('debit')
          ? MentionKind.debitCard
          : word == 'card'
          ? MentionKind.card
          : MentionKind.account;
      final shown = match.group(2);
      final digits = shown == null
          ? null
          : shown.length > 4
          ? shown.substring(shown.length - 4)
          : shown;
      final explicit =
          kind == MentionKind.creditCard || kind == MentionKind.debitCard;
      if (digits == null &&
          !explicit &&
          !_addressedToUser.hasMatch(
            text.substring(
              match.start < 40 ? 0 : match.start - 40,
              match.start,
            ),
          )) {
        continue;
      }
      found.add(
        InstrumentMention(
          kind: kind,
          digits: digits,
          institution: _institutionBefore(message, named, match.start),
          start: match.start,
          end: match.end,
          clause: message.clauseOf(match.start),
        ),
      );
    }
    for (final match in _bareMask.allMatches(text)) {
      if (found.any((m) => match.start < m.end && match.end > m.start)) {
        continue;
      }
      final institution = _institutionBefore(message, named, match.start);
      if (institution == null) continue;
      found.add(
        InstrumentMention(
          kind: MentionKind.card,
          bare: true,
          digits: match.group(1),
          institution: institution,
          start: match.start,
          end: match.end,
          clause: message.clauseOf(match.start),
        ),
      );
    }
    return found;
  }
  /// The institution named right in front of an instrument, as in
  /// `ICICI Bank Savings Account XX581`.
  String? _institutionBefore(
    NormalizedMessage message,
    List<InstitutionMention> named,
    int start,
  ) {
    for (final mention in named.reversed) {
      if (mention.end > start) continue;
      final between = message.masked.substring(mention.end, start);
      final words = between.trim().split(RegExp(r'\s+'));
      return between.length <= 28 &&
              words.length <= 3 &&
              !between.contains(RegExp(r'[;!?,]')) &&
              message.clauseOf(mention.start) == message.clauseOf(start)
          ? mention.code
          : null;
    }
    return null;
  }

  /// The institution that opens the message or signs it at the end.
  String? _signature(String text, List<InstitutionMention> named) {
    if (named.isEmpty) return null;
    final last = named.last;
    final signed =
        text.substring(last.end).replaceAll(RegExp(r'[\s.]'), '').isEmpty &&
        text.substring(0, last.start).trimRight().endsWith('-');
    if (signed) return last.code;
    return named.first.start <= 2 ? named.first.code : null;
  }

  List<ActionMention> _actions(NormalizedMessage message) {
    final text = message.masked;
    final found = <ActionMention>[];
    for (final match in _action.allMatches(text)) {
      final before = text.substring(
        match.start < 24 ? 0 : match.start - 24,
        match.start,
      );
      if (_notDone.hasMatch(before)) continue;
      final word = match.group(1)!.toLowerCase();
      found.add(
        ActionMention(
          word: word,
          isDebit: !_creditWord.hasMatch(word),
          isStrong: !_weakWord.hasMatch(word),
          start: match.start,
          end: match.end,
          clause: message.clauseOf(match.start),
        ),
      );
    }
    return found;
  }

  String? _reference(String text) {
    for (final pattern in _references) {
      for (final match in pattern.allMatches(text)) {
        final value = match.group(1)!;
        if (value.contains(RegExp(r'\d'))) return value;
      }
    }
    return null;
  }
}
