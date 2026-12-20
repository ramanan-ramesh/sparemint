import '../../../core/json.dart';

/// Metric keys of [FinancialAggregate]. Dimension keys end with the id of the
/// category, merchant, account, card, goal or type they break the total by.
class Metrics {
  const Metrics._();

  static const String unclassifiedCategory = 'unclassified';

  static const String expenseTotal = 'expense.total';
  static const String expenseCategoryPrefix = 'expense.category.';
  static const String expenseMerchantPrefix = 'expense.merchant.';
  static const String expenseAccountPrefix = 'expense.account.';
  static const String expenseCardPrefix = 'expense.card.';
  static const String expenseTypePrefix = 'expense.type.';

  static const String incomeTotal = 'income.total';
  static const String incomeTypePrefix = 'income.type.';
  static const String incomeAccountPrefix = 'income.account.';

  static const String refundTotal = 'refund.total';

  static const String cardPurchaseTotal = 'card.purchase.total';
  static const String cardPurchasePrefix = 'card.purchase.card.';
  static const String cardPaymentTotal = 'card.payment.total';
  static const String cardPaymentPrefix = 'card.payment.card.';

  static const String transferInternal = 'transfer.internal';
  static const String cashWithdrawal = 'cash.withdrawal';

  static const String investmentContributionTotal =
      'investment.contribution.total';
  static const String investmentContributionTypePrefix =
      'investment.contribution.type.';
  static const String investmentContributionHoldingPrefix =
      'investment.contribution.holding.';
  static const String investmentWithdrawalTotal = 'investment.withdrawal.total';
  static const String investmentWithdrawalHoldingPrefix =
      'investment.withdrawal.holding.';
  static const String investmentDividendCash = 'investment.dividend.cash';
  static const String investmentDividendReinvested =
      'investment.dividend.reinvested';
  static const String investmentReturnRealized = 'investment.return.realized';

  static const String goalContributionTotal = 'goal.contribution.total';
  static const String goalContributionPrefix = 'goal.contribution.goal.';
  static const String goalWithdrawalTotal = 'goal.withdrawal.total';
  static const String goalExpenseTotal = 'goal.expense.total';
  static const String goalExpensePrefix = 'goal.expense.goal.';
  static const String savingsContributionTotal = 'savings.contribution.total';
  static const String savingsWithdrawalTotal = 'savings.withdrawal.total';

  static const String cashflowIn = 'cashflow.in';
  static const String cashflowOut = 'cashflow.out';
}

enum AggregateGranularity { day, month, year }

/// Period-based financial metrics for one currency. Aggregates, not events,
/// are the source of every analytic and insight.
class FinancialAggregate {
  const FinancialAggregate({
    required this.granularity,
    required this.period,
    required this.currency,
    this.metrics = const {},
  });

  factory FinancialAggregate.fromJson(Json json) => FinancialAggregate(
    granularity: enumFromJson(
      AggregateGranularity.values,
      json['granularity'],
      AggregateGranularity.month,
    ),
    period: json['period'] as String,
    currency: json['currency'] as String,
    metrics: Map<String, int>.from(json['metrics'] as Map? ?? const {}),
  );

  /// Sums [parts] of one currency into a longer period such as a year.
  factory FinancialAggregate.combine(
    Iterable<FinancialAggregate> parts, {
    required AggregateGranularity granularity,
    required String period,
    required String currency,
  }) {
    final metrics = <String, int>{};
    for (final part in parts) {
      assert(part.currency == currency);
      part.metrics.forEach((key, value) {
        metrics[key] = (metrics[key] ?? 0) + value;
      });
    }
    return FinancialAggregate(
      granularity: granularity,
      period: period,
      currency: currency,
      metrics: metrics,
    );
  }

  static String idFor(
    AggregateGranularity granularity,
    String period,
    String currency,
  ) => '${granularity.name}_${period}_$currency';

  final AggregateGranularity granularity;
  final String period;
  final String currency;
  final Map<String, int> metrics;

  String get id => idFor(granularity, period, currency);

  int metric(String key) => metrics[key] ?? 0;

  /// Non-zero values of one dimension, keyed by the dimension id.
  Map<String, int> dimension(String prefix) => {
    for (final entry in metrics.entries)
      if (entry.key.startsWith(prefix) && entry.value != 0)
        entry.key.substring(prefix.length): entry.value,
  };

  int get expense => metric(Metrics.expenseTotal);
  int get income => metric(Metrics.incomeTotal);
  int get netSavings => income - expense;

  /// Share of income that was not spent, or null without income.
  double? get savingsRate => income <= 0 ? null : netSavings / income;

  int get savingsContributions =>
      metric(Metrics.goalContributionTotal) +
      metric(Metrics.savingsContributionTotal);

  /// Realised gains plus dividends. Kept apart from [income] so that a cash
  /// dividend is never added twice.
  int get investmentReturns =>
      metric(Metrics.investmentReturnRealized) +
      metric(Metrics.investmentDividendCash) +
      metric(Metrics.investmentDividendReinvested);

  Json toJson() => {
    'id': id,
    'granularity': granularity.name,
    'period': period,
    'currency': currency,
    'metrics': metrics,
  };
}
