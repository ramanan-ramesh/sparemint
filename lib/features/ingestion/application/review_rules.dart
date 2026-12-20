import '../../events/domain/financial_event_index_entry.dart';
import '../../events/domain/financial_event_type.dart';

/// Which classifications are possible for an event. The direction of the
/// money and the instrument are facts from the source; the user can only
/// choose a type that agrees with them.
class ReviewRules {
  const ReviewRules._();

  /// True for events seen from the card's side: purchases, refunds, fees,
  /// interest and the issuer's confirmation of a received payment.
  static bool isCardSide(FinancialEventIndexEntry entry) =>
      switch (entry.eventType) {
        FinancialEventType.creditCardPurchase ||
        FinancialEventType.creditCardRefund ||
        FinancialEventType.creditCardFee ||
        FinancialEventType.creditCardInterest => true,
        FinancialEventType.creditCardBillPayment =>
          entry.direction == EventDirection.inflow,
        _ => false,
      };

  /// Event types the user may choose, spending or income first.
  static List<FinancialEventType> allowedTypes({
    required bool outflow,
    required bool cardSide,
  }) => switch ((outflow, cardSide)) {
    (true, true) => const [
      FinancialEventType.creditCardPurchase,
      FinancialEventType.creditCardFee,
      FinancialEventType.creditCardInterest,
    ],
    (false, true) => const [
      FinancialEventType.creditCardRefund,
      FinancialEventType.creditCardBillPayment,
    ],
    (true, false) => const [
      FinancialEventType.bankDebit,
      FinancialEventType.creditCardBillPayment,
      FinancialEventType.internalTransfer,
      FinancialEventType.investmentContribution,
      FinancialEventType.goalContribution,
      FinancialEventType.cashWithdrawal,
    ],
    (false, false) => const [
      FinancialEventType.otherIncome,
      FinancialEventType.salary,
      FinancialEventType.bankRefund,
      FinancialEventType.internalTransfer,
      FinancialEventType.investmentWithdrawal,
      FinancialEventType.dividend,
    ],
  };
}
