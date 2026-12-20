enum FinancialEventType {
  bankDebit('Bank debit'),
  bankCredit('Bank credit'),
  creditCardPurchase('Card purchase'),
  creditCardRefund('Card refund'),
  creditCardBillPayment('Card bill payment'),
  creditCardFee('Card fee'),
  creditCardInterest('Card interest'),
  internalTransfer('Own-account transfer'),
  investmentContribution('Investment contribution'),
  investmentWithdrawal('Investment withdrawal'),
  dividend('Dividend'),
  investmentReturn('Investment return'),
  cashWithdrawal('Cash withdrawal'),
  salary('Salary'),
  otherIncome('Other income'),
  bankRefund('Refund to bank'),
  goalContribution('Savings contribution'),
  goalWithdrawal('Savings withdrawal'),
  unknown('Unknown');

  const FinancialEventType(this.label);

  final String label;

  /// Purchases, fees and interest. The only types that count as spending.
  bool get isSpending =>
      this == bankDebit ||
      this == creditCardPurchase ||
      this == creditCardFee ||
      this == creditCardInterest;

  /// Refunds offset spending; they are never income.
  bool get isRefund => this == creditCardRefund || this == bankRefund;

  bool get usesCategory => isSpending || isRefund;

  bool get isIncome =>
      this == salary || this == otherIncome || this == bankCredit;

  bool get isInvestment =>
      this == investmentContribution ||
      this == investmentWithdrawal ||
      this == dividend ||
      this == investmentReturn;

  EventDirection get defaultDirection => switch (this) {
    bankCredit ||
    creditCardRefund ||
    investmentWithdrawal ||
    dividend ||
    investmentReturn ||
    salary ||
    otherIncome ||
    bankRefund ||
    goalWithdrawal => EventDirection.inflow,
    _ => EventDirection.outflow,
  };
}

enum EventDirection { outflow, inflow }

enum ProcessingStatus {
  /// Known to the index for dedupe, waiting for the user in the review queue.
  pendingReview,

  /// Financial effects are part of balances and aggregates.
  applied,

  /// Effects were applied and later taken back.
  reversed,

  /// Dismissed or merged into another event; kept only for dedupe.
  ignored,
}
