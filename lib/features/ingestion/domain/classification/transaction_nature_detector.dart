import 'classification_result.dart';
import 'financial_indicators.dart';

class NatureFinding {
  const NatureFinding(this.nature, {this.transferLike = false});

  final TransactionNature nature;

  /// NEFT, IMPS, RTGS or explicit transfer wording.
  final bool transferLike;
}

/// Decides what kind of transaction a debit or credit is. The more specific
/// rule wins: a refund credited to a card is a refund, not a bill payment,
/// and a bank debit towards a credit card is a bill payment, not a purchase.
class TransactionNatureDetector {
  const TransactionNatureDetector();

  static RegExp _rx(String pattern) =>
      RegExp(pattern, caseSensitive: false, dotAll: true);

  static final RegExp _refund = _rx(r'\b(refund(ed)?|reversal|reversed)\b');
  static final RegExp _payment = _rx(
    r'\bpayment\b|\bbbps\b|bharat\s+bill\s+pay|\bbill\s*pay',
  );
  static final RegExp _interest = _rx(r'\binterest\b|finance\s+charge');
  static final RegExp _fee = _rx(
    r'\bfees?\b|charges?\s+(of|levied)|\blevied\b|surcharge',
  );
  static final RegExp _cash = _rx(r'\batm\b|cash\s+withdrawal|\bwithdrawn\b');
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
  static final RegExp _purchase = _rx(
    r'\b(spent|purchased?|towards|pos|mandate|autopay|txn|trxn|transaction)\b|'
    r'\bat\s+\S',
  );

  /// True when the wording settles a card's outstanding balance.
  bool isCardPayment(String text) =>
      _payment.hasMatch(text) && !_refund.hasMatch(text);

  bool isRefund(String text) => _refund.hasMatch(text);

  bool isInterestOrFee(String text) =>
      _interest.hasMatch(text) || _fee.hasMatch(text);

  NatureFinding detect(
    FinancialIndicators indicators, {
    required FinancialInstrument instrument,
    required MoneyDirection direction,
  }) {
    final text = indicators.text;
    // NEFT, IMPS, RTGS or explicit transfer wording.
    final transferLike = _transfer.hasMatch(text);

    NatureFinding of(TransactionNature nature) =>
        NatureFinding(nature, transferLike: transferLike);

    if (_refund.hasMatch(text) && direction != MoneyDirection.debit) {
      return of(TransactionNature.refund);
    }
    if (instrument == FinancialInstrument.creditCard) {
      if (direction == MoneyDirection.credit) {
        return of(
          _payment.hasMatch(text)
              ? TransactionNature.billPayment
              : TransactionNature.unknown,
        );
      }
      if (_interest.hasMatch(text)) return of(TransactionNature.interest);
      if (_fee.hasMatch(text)) return of(TransactionNature.fee);
      return of(TransactionNature.purchase);
    }
    if (direction == MoneyDirection.credit) {
      if (_salary.hasMatch(text)) return of(TransactionNature.salary);
      if (_dividend.hasMatch(text)) return of(TransactionNature.dividend);
      return of(
        transferLike ? TransactionNature.transfer : TransactionNature.unknown,
      );
    }
    if (_cash.hasMatch(text)) return of(TransactionNature.cashWithdrawal);
    if (_investment.hasMatch(text)) return of(TransactionNature.investment);
    if (_cardBill.hasMatch(text)) return of(TransactionNature.billPayment);
    if (transferLike) return of(TransactionNature.transfer);
    return of(
      _purchase.hasMatch(text)
          ? TransactionNature.purchase
          : TransactionNature.unknown,
    );
  }
}
