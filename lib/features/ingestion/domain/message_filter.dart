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
    r'levied|refund(ed)?|reversed|reversal|deducted|deposited|statement)\b',
    caseSensitive: false,
  );

  /// Reminders, future debits, failures and offers move no money.
  static final RegExp _notATransaction = RegExp(
    r'\b(will be (debited|deducted|charged|credited)|is due on|payment due|'
    r'due reminder|declined|failed|unsuccessful|could not be processed|'
    r'pre-?approved|apply now)\b',
    caseSensitive: false,
  );

  MessageRelevance classify(SourceMessage message) {
    if (message.preParsed != null) return MessageRelevance.financial;
    final body = message.body;
    if (_otp.hasMatch(body)) return MessageRelevance.otp;
    if (!_transactionVerb.hasMatch(body)) return MessageRelevance.nonFinancial;
    final isStatement = RegExp(
      r'\bstatement\b',
      caseSensitive: false,
    ).hasMatch(body);
    if (!isStatement && _notATransaction.hasMatch(body)) {
      return MessageRelevance.nonFinancial;
    }
    return MessageRelevance.financial;
  }
}
