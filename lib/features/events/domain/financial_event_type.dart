enum FinancialEventType {
  bankDebit('Spending'),
  creditCardPurchase('Card purchase'),
  creditCardRefund('Card refund'),
  creditCardFee('Card fee'),
  creditCardInterest('Card interest'),
  bankRefund('Refund'),
  investmentContribution('Investment contribution'),
  investmentWithdrawal('Investment withdrawal'),
  dividend('Dividend'),

  /// Also stands in for types of earlier versions that are no longer
  /// tracked, such as transfers, income, card bill payments and savings.
  unknown('Unknown');

  const FinancialEventType(this.label);

  final String label;

  /// Purchases, fees and interest. The only types that count as spending.
  bool get isSpending =>
      this == bankDebit ||
      this == creditCardPurchase ||
      this == creditCardFee ||
      this == creditCardInterest;

  /// Refunds offset spending in their category.
  bool get isRefund => this == creditCardRefund || this == bankRefund;

  bool get usesCategory => isSpending || isRefund;

  bool get isOnCard =>
      this == creditCardPurchase ||
      this == creditCardRefund ||
      this == creditCardFee ||
      this == creditCardInterest;

  /// The type a negative amount turns this one into: a negative purchase is
  /// a refund and a negative refund is spending. Null for types that have
  /// no opposite.
  FinancialEventType? get opposite => switch (this) {
    creditCardPurchase => creditCardRefund,
    creditCardRefund => creditCardPurchase,
    bankDebit => bankRefund,
    bankRefund => bankDebit,
    _ => null,
  };

  EventDirection get defaultDirection => switch (this) {
    creditCardRefund ||
    bankRefund ||
    investmentWithdrawal ||
    dividend => EventDirection.inflow,
    _ => EventDirection.outflow,
  };
}

enum EventDirection { outflow, inflow }

enum ProcessingStatus {
  /// Known to the index for dedupe, waiting for the user to categorise it.
  pendingReview,

  /// Counted: its effects are part of the aggregates.
  applied,

  /// Effects were applied and later taken back.
  reversed,

  /// Skipped or merged into another event; kept only for dedupe.
  ignored,
}
