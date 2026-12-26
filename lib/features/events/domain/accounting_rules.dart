import '../../../core/period.dart';
import 'financial_aggregate.dart';
import 'financial_event_index_entry.dart';
import 'financial_event_type.dart';

/// Everything one event adds to the totals. All parts are linear, so
/// reversing an event is applying the same effects with the opposite sign.
class EventEffects {
  final Map<String, int> metrics = {};

  /// High-cardinality dimensions that are only kept per month.
  final Map<String, int> monthlyMetrics = {};
}

/// The accounting model: a pure mapping from a compact index entry to its
/// effects on the totals.
///
/// * Purchases, fees and interest are spending in their category. Refunds
///   offset spending.
/// * Investment movements are never spending.
/// * Nothing tracks what an account holds or what a card owes.
class AccountingRules {
  const AccountingRules({this.reportingOffset = Duration.zero});

  /// Offset from UTC of the calendar in which days and months are reported.
  final Duration reportingOffset;

  String aggregateDayFor(DateTime occurredAtUtc) =>
      Period.dayKey(occurredAtUtc.toUtc().add(reportingOffset));

  EventEffects effectsOf(FinancialEventIndexEntry entry) {
    final effects = EventEffects();
    final amount = entry.amountMinor;

    void metric(String key, int value) =>
        effects.metrics[key] = (effects.metrics[key] ?? 0) + value;
    void monthly(String key, int value) => effects.monthlyMetrics[key] =
        (effects.monthlyMetrics[key] ?? 0) + value;

    void spending(int signed) {
      metric(Metrics.expenseTotal, signed);
      if (entry.categorySplits.isEmpty) {
        final category = entry.categoryId ?? Metrics.unclassifiedCategory;
        metric('${Metrics.expenseCategoryPrefix}$category', signed);
      } else {
        for (final part in entry.categorySplits.entries) {
          metric(
            '${Metrics.expenseCategoryPrefix}${part.key}',
            signed < 0 ? -part.value : part.value,
          );
        }
      }
      if (entry.merchantId != null) {
        monthly('${Metrics.expenseMerchantPrefix}${entry.merchantId}', signed);
      }
    }

    switch (entry.eventType) {
      case FinancialEventType.bankDebit:
      case FinancialEventType.creditCardPurchase:
      case FinancialEventType.creditCardFee:
      case FinancialEventType.creditCardInterest:
        spending(amount);
      case FinancialEventType.creditCardRefund:
      case FinancialEventType.bankRefund:
        spending(-amount);
      case FinancialEventType.investmentContribution:
        metric(Metrics.investmentContributionTotal, amount);
        if (entry.investmentType != null) {
          metric(
            '${Metrics.investmentContributionTypePrefix}${entry.investmentType}',
            amount,
          );
        }
        if (entry.investmentId != null) {
          monthly(
            '${Metrics.investmentContributionHoldingPrefix}${entry.investmentId}',
            amount,
          );
        }
      case FinancialEventType.investmentWithdrawal:
        metric(Metrics.investmentWithdrawalTotal, amount);
        if (entry.investmentId != null) {
          monthly(
            '${Metrics.investmentWithdrawalHoldingPrefix}${entry.investmentId}',
            amount,
          );
        }
        if (entry.gainMinor != null) {
          metric(Metrics.investmentReturnRealized, entry.gainMinor!);
        }
      case FinancialEventType.dividend:
        metric(
          entry.dividendReinvested
              ? Metrics.investmentDividendReinvested
              : Metrics.investmentDividendCash,
          amount,
        );
      case FinancialEventType.unknown:
        break;
    }
    return effects;
  }
}
