import 'message_source.dart';

enum MessageRelevance { financial, otp, nonFinancial }

/// Decides whether a message may enter the financial pipeline. OTP and
/// authentication messages are rejected first and nothing about them is
/// kept, even when they mention an amount.
class MessageFilter {
  const MessageFilter();

  static final RegExp _otp = RegExp(
    r'\b(otp|one[\s-]?time\s*(password|pin|passcode)|verification\s+code|'
    r'security\s+code|login\s+code)\b',
    caseSensitive: false,
  );

  static final RegExp _transactionVerb = RegExp(
    r'\b(debited|credited|spent|withdrawn|paid|received|purchase|charged|'
    r'levied|refund(ed)?|reversed|reversal|deducted|deposited|sent|'
    r'transferred|statement)\b',
    caseSensitive: false,
  );

  /// `Txn Rs.111.51 On HDFC Bank Card 6980` reports a transaction without a
  /// verb. Such nouns only count next to an amount.
  static final RegExp _transactionNoun = RegExp(
    r'\b(txn|trxn|transaction|transfer)\b',
    caseSensitive: false,
  );
  static final RegExp _amount = RegExp(
    r'(?:₹|\$|€|£|\b(?:Rs\.?|INR|[A-Z]{3}))\s*[0-9.]',
    caseSensitive: false,
  );

  /// Reminders, future debits, failures and offers move no money.
  static final RegExp _notATransaction = RegExp(
    r'\b(will be (debited|deducted|charged|credited|refunded|reversed)|'
    r'is due on|payment due|due reminder|declined|failed|unsuccessful|'
    r'not successful|could not be (processed|completed)|pre-?approved|'
    r"unable to (confirm|process|complete)|couldn'?t be (processed|completed)|"
    r'apply now|is overdue|please pay|kindly pay|pay now|'
    r'ignore if (already )?paid)\b',
    caseSensitive: false,
  );

  /// A cancelled transaction or a refund that was only started moves no
  /// money, unless the same message confirms the money came back.
  static final RegExp _notCompleted = RegExp(
    r'\b(cancelled|canceled|refund.{0,60}\b(initiated|requested|'
    r'under process|being processed)|(initiated|requested).{0,20}\brefund)\b',
    caseSensitive: false,
  );
  static final RegExp _moneyBack = RegExp(
    r'\b(credited|refunded|reversed)\b',
    caseSensitive: false,
  );

  /// Offers quote amounts and verbs without reporting a transaction.
  static final RegExp _promotion = RegExp(
    r'\b(use code|coupon|shop now|hurry|offer valid|valid till|'
    r'limited period|get (up ?to|flat)|t&c|tnc apply)\b',
    caseSensitive: false,
  );
  static final RegExp _numberedInstrument = RegExp(
    r'\b(a\/c|acct?|account|card)\b[^0-9\n]{0,20}\d{3,}',
    caseSensitive: false,
  );

  MessageRelevance classify(SourceMessage message) {
    if (message.preParsed != null) return MessageRelevance.financial;
    final body = message.body;
    if (_otp.hasMatch(body)) return MessageRelevance.otp;
    final reportsTransaction =
        _transactionVerb.hasMatch(body) ||
        (_transactionNoun.hasMatch(body) && _amount.hasMatch(body));
    if (!reportsTransaction) return MessageRelevance.nonFinancial;
    final isStatement = RegExp(
      r'\bstatement\b',
      caseSensitive: false,
    ).hasMatch(body);
    if (isStatement) return MessageRelevance.financial;
    if (_notATransaction.hasMatch(body) ||
        (_notCompleted.hasMatch(body) && !_moneyBack.hasMatch(body)) ||
        (_promotion.hasMatch(body) && !_numberedInstrument.hasMatch(body))) {
      return MessageRelevance.nonFinancial;
    }
    return MessageRelevance.financial;
  }
}
