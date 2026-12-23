import '../../../core/period.dart';
import 'financial_aggregate.dart';
import 'financial_event_index_entry.dart';
import 'financial_event_type.dart';

enum CounterTarget {
  account,
  creditCard,
  statement,
  goal,
  goalBudgetItem,
  savingsAllocation,
}

class CounterDelta {
  const CounterDelta(this.target, this.documentId, this.field, this.delta);

  final CounterTarget target;
  final String documentId;
  final String field;
  final int delta;
}

/// Everything one event changes. All parts are linear, so reversing an event
/// is applying the same effects with the opposite sign.
class EventEffects {
  final Map<String, int> metrics = {};

  /// High-cardinality dimensions that are only kept per month.
  final Map<String, int> monthlyMetrics = {};
  final List<CounterDelta> counters = [];
}

/// The accounting model: a pure mapping from a compact index entry to its
/// financial effects.
///
/// * Purchases, fees and interest are spending. Refunds offset spending.
/// * Card bill payments, own-account transfers, cash withdrawals, investment
///   movements and savings contributions are never spending.
/// * A dividend is income only when it is paid out in cash.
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
    void counter(CounterTarget target, String? id, String field, int delta) {
      if (id == null) return;
      effects.counters.add(CounterDelta(target, id, field, delta));
    }

    void account(String? id, int delta) =>
        counter(CounterTarget.account, id, 'balanceMinor', delta);
    void cardLiability(int delta) => counter(
      CounterTarget.creditCard,
      entry.creditCardId,
      'outstandingMinor',
      delta,
    );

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
      if (entry.accountId != null) {
        metric('${Metrics.expenseAccountPrefix}${entry.accountId}', signed);
      }
      if (entry.creditCardId != null) {
        metric('${Metrics.expenseCardPrefix}${entry.creditCardId}', signed);
      }
      if (signed > 0) {
        metric('${Metrics.expenseTypePrefix}${entry.eventType.name}', signed);
      }
      if (entry.goalId != null) {
        metric(Metrics.goalExpenseTotal, signed);
        metric('${Metrics.goalExpensePrefix}${entry.goalId}', signed);
        counter(CounterTarget.goal, entry.goalId, 'spentMinor', signed);
        counter(
          CounterTarget.goalBudgetItem,
          entry.goalBudgetItemId,
          'spentMinor',
          signed,
        );
      }
    }

    void income(String type) {
      metric(Metrics.incomeTotal, amount);
      metric('${Metrics.incomeTypePrefix}$type', amount);
      if (entry.accountId != null) {
        metric('${Metrics.incomeAccountPrefix}${entry.accountId}', amount);
      }
    }

    void cashIn() {
      account(entry.accountId, amount);
      if (entry.accountId != null) metric(Metrics.cashflowIn, amount);
    }

    void cashOut() {
      account(entry.accountId, -amount);
      if (entry.accountId != null) metric(Metrics.cashflowOut, amount);
    }

    void savingsMovement({required bool contribution, required bool cash}) {
      final field = contribution
          ? 'cashContributedMinor'
          : 'cashWithdrawnMinor';
      if (entry.goalId != null) {
        metric(
          contribution
              ? Metrics.goalContributionTotal
              : Metrics.goalWithdrawalTotal,
          amount,
        );
        if (contribution) {
          metric('${Metrics.goalContributionPrefix}${entry.goalId}', amount);
        }
        if (cash) counter(CounterTarget.goal, entry.goalId, field, amount);
      } else if (entry.savingsAllocationId != null) {
        metric(
          contribution
              ? Metrics.savingsContributionTotal
              : Metrics.savingsWithdrawalTotal,
          amount,
        );
        if (cash) {
          counter(
            CounterTarget.savingsAllocation,
            entry.savingsAllocationId,
            field,
            amount,
          );
        }
      }
    }

    switch (entry.eventType) {
      case FinancialEventType.bankDebit:
        spending(amount);
        cashOut();
      case FinancialEventType.creditCardPurchase:
        spending(amount);
        metric(Metrics.cardPurchaseTotal, amount);
        if (entry.creditCardId != null) {
          metric('${Metrics.cardPurchasePrefix}${entry.creditCardId}', amount);
        }
        cardLiability(amount);
      case FinancialEventType.creditCardFee:
      case FinancialEventType.creditCardInterest:
        spending(amount);
        cardLiability(amount);
      case FinancialEventType.creditCardRefund:
        spending(-amount);
        metric(Metrics.refundTotal, amount);
        cardLiability(-amount);
      case FinancialEventType.bankRefund:
        spending(-amount);
        metric(Metrics.refundTotal, amount);
        cashIn();
      case FinancialEventType.creditCardBillPayment:
        if (entry.appliesToLiability) {
          metric(Metrics.cardPaymentTotal, amount);
          if (entry.creditCardId != null) {
            metric('${Metrics.cardPaymentPrefix}${entry.creditCardId}', amount);
          }
          cardLiability(-amount);
          counter(
            CounterTarget.statement,
            entry.statementId,
            'paidMinor',
            amount,
          );
        }
        cashOut();
      case FinancialEventType.internalTransfer:
        final outgoing = entry.direction == EventDirection.outflow;
        account(entry.accountId, outgoing ? -amount : amount);
        account(entry.counterAccountId, outgoing ? amount : -amount);
        if (outgoing) metric(Metrics.transferInternal, amount);
      case FinancialEventType.cashWithdrawal:
        metric(Metrics.cashWithdrawal, amount);
        account(entry.accountId, -amount);
        account(entry.counterAccountId, amount);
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
        savingsMovement(contribution: true, cash: false);
        cashOut();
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
        savingsMovement(contribution: false, cash: false);
        cashIn();
      case FinancialEventType.dividend:
        if (entry.dividendReinvested) {
          metric(Metrics.investmentDividendReinvested, amount);
        } else {
          metric(Metrics.investmentDividendCash, amount);
          income('dividend');
          cashIn();
        }
      case FinancialEventType.investmentReturn:
        metric(Metrics.investmentReturnRealized, amount);
        if (entry.accountId != null) {
          income('investmentReturn');
          cashIn();
        }
      case FinancialEventType.salary:
        income('salary');
        cashIn();
      case FinancialEventType.otherIncome:
        income('other');
        cashIn();
      case FinancialEventType.bankCredit:
        income('uncategorized');
        cashIn();
      case FinancialEventType.goalContribution:
        savingsMovement(contribution: true, cash: true);
        account(entry.accountId, -amount);
      case FinancialEventType.goalWithdrawal:
        savingsMovement(contribution: false, cash: true);
        account(entry.accountId, amount);
      case FinancialEventType.unknown:
        break;
    }
    return effects;
  }
}
