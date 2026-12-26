import '../../../core/json.dart';

/// Metric keys of [FinancialAggregate]. Dimension keys end with the id of the
/// category, merchant or holding they break the total by.
class Metrics {
  const Metrics._();

  static const String unclassifiedCategory = 'unclassified';

  static const String expenseTotal = 'expense.total';
  static const String expenseCategoryPrefix = 'expense.category.';
  static const String expenseMerchantPrefix = 'expense.merchant.';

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

  /// Prefixes of metrics that earlier versions kept for income, cash flow,
  /// card liabilities, transfers, goals, savings and breakdowns that nothing
  /// reads. They may still be stored and are no longer read or written.
  static const List<String> retiredPrefixes = [
    'income.',
    'cashflow.',
    'card.',
    'transfer.',
    'cash.',
    'expense.type.',
    'expense.account.',
    'expense.card.',
    'refund.',
    'goal.',
    'savings.',
  ];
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

  /// Realised gains plus dividends.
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
