import 'package:flutter_test/flutter_test.dart';
import 'package:sparemint/features/accounts/domain/credit_card.dart';
import 'package:sparemint/features/events/domain/financial_aggregate.dart';
import 'package:sparemint/features/events/domain/financial_event_type.dart';

import '../support/test_store.dart';
import '../support/accounting_harness.dart';

void main() {
  late AccountingHarness h;

  setUp(() async {
    h = AccountingHarness(await openTestStore());
    await h.seedInstruments();
  });

  group('credit cards', () {
    test('a purchase is spending once and a bill payment is not', () async {
      await h.apply(
        h.entry(
          FinancialEventType.creditCardPurchase,
          500000,
          creditCardId: 'card',
          categoryId: 'shopping',
        ),
      );
      await h.apply(
        h.entry(
          FinancialEventType.creditCardBillPayment,
          500000,
          accountId: 'bank',
          creditCardId: 'card',
        ),
      );

      final month = await h.month();
      expect(month.expense, 500000);
      expect(month.metric(Metrics.cardPaymentTotal), 500000);
      expect(month.dimension(Metrics.expenseCategoryPrefix), {
        'shopping': 500000,
      });
      expect(await h.outstanding(), 0);
      expect(await h.balance('bank'), 10000000 - 500000);
    });

    test('applying the same event twice changes nothing', () async {
      final purchase = h.entry(
        FinancialEventType.creditCardPurchase,
        120000,
        creditCardId: 'card',
        fingerprint: 'same',
      );
      await h.apply(purchase);
      await h.apply(purchase);

      expect((await h.month()).expense, 120000);
      expect(await h.outstanding(), 120000);
    });

    test('partial payments settle a statement step by step', () async {
      await h.accounts.saveStatement(
        CreditCardStatement(
          id: 'stmt',
          creditCardId: 'card',
          statementDate: DateTime.utc(2026, 12, 5),
          dueDate: DateTime.utc(2026, 12, 25),
          totalDueMinor: 500000,
          minimumDueMinor: 25000,
          currency: 'INR',
        ),
      );
      await h.apply(
        h.entry(
          FinancialEventType.creditCardPurchase,
          500000,
          creditCardId: 'card',
          at: DateTime.utc(2026, 12, 1),
        ),
      );
      Future<CreditCardStatement> statement() async =>
          (await h.accounts.statements()).single;

      await h.apply(
        h.entry(
          FinancialEventType.creditCardBillPayment,
          200000,
          accountId: 'bank',
          creditCardId: 'card',
        ),
      );
      expect(
        (await statement()).statusAt(h.clock.nowUtc()),
        StatementStatus.partiallyPaid,
      );
      expect((await statement()).remainingMinor, 300000);
      expect(await h.outstanding(), 300000);

      await h.apply(
        h.entry(
          FinancialEventType.creditCardBillPayment,
          300000,
          accountId: 'bank',
          creditCardId: 'card',
        ),
      );
      expect(
        (await statement()).statusAt(h.clock.nowUtc()),
        StatementStatus.paid,
      );
      expect(await h.outstanding(), 0);
      expect((await h.month()).expense, 500000);
    });

    test('bank debit and issuer confirmation settle the card once', () async {
      await h.apply(
        h.entry(
          FinancialEventType.creditCardPurchase,
          400000,
          creditCardId: 'card',
        ),
      );
      final bankLeg = await h.apply(
        h.entry(
          FinancialEventType.creditCardBillPayment,
          400000,
          accountId: 'bank',
          creditCardId: 'card',
          fingerprint: 'bank-leg',
        ),
      );
      final cardLeg = await h.apply(
        h.entry(
          FinancialEventType.creditCardBillPayment,
          400000,
          creditCardId: 'card',
          fingerprint: 'card-leg',
          at: h.clock.nowUtc().add(const Duration(hours: 20)),
        ),
      );

      expect(bankLeg.appliesToLiability, isTrue);
      expect(cardLeg.appliesToLiability, isFalse);
      expect(cardLeg.reconciliationGroupId, isNotNull);
      expect(await h.outstanding(), 0);
      expect(await h.balance('bank'), 10000000 - 400000);
      expect((await h.month()).metric(Metrics.cardPaymentTotal), 400000);

      await h.store.runTransaction((tx) => h.processor.reverse(tx, 'bank-leg'));
      expect(await h.outstanding(), 0, reason: 'issuer leg takes over');
      expect(await h.balance('bank'), 10000000);
    });

    test('a refund offsets spending and is not income', () async {
      await h.apply(
        h.entry(
          FinancialEventType.creditCardPurchase,
          300000,
          creditCardId: 'card',
          categoryId: 'shopping',
          merchantId: 'amazon',
        ),
      );
      await h.apply(
        h.entry(
          FinancialEventType.creditCardRefund,
          100000,
          creditCardId: 'card',
          categoryId: 'shopping',
          merchantId: 'amazon',
        ),
      );

      final month = await h.month();
      expect(month.expense, 200000);
      expect(month.income, 0);
      expect(month.metric(Metrics.refundTotal), 100000);
      expect(month.dimension(Metrics.expenseMerchantPrefix), {
        'amazon': 200000,
      });
      expect(await h.outstanding(), 200000);
    });

    test('fees and interest are spending', () async {
      await h.apply(
        h.entry(
          FinancialEventType.creditCardFee,
          50000,
          creditCardId: 'card',
          categoryId: 'fees',
        ),
      );
      await h.apply(
        h.entry(
          FinancialEventType.creditCardInterest,
          20000,
          creditCardId: 'card',
          categoryId: 'fees',
        ),
      );
      expect((await h.month()).expense, 70000);
      expect(await h.outstanding(), 70000);
    });
  });

  group('bank accounts', () {
    test('transfers between own accounts are not spending or income', () async {
      await h.apply(
        h.entry(
          FinancialEventType.internalTransfer,
          1500000,
          accountId: 'bank',
          counterAccountId: 'bank2',
        ),
      );
      final month = await h.month();
      expect(month.expense, 0);
      expect(month.income, 0);
      expect(month.metric(Metrics.transferInternal), 1500000);
      expect(await h.balance('bank'), 10000000 - 1500000);
      expect(await h.balance('bank2'), 5000000 + 1500000);
    });

    test('a cash withdrawal moves money to the cash wallet', () async {
      final wallet = await h.store.runTransaction(
        (tx) => h.accounts.ensureCashWallet(tx, 'INR', h.clock.nowUtc()),
      );
      await h.apply(
        h.entry(
          FinancialEventType.cashWithdrawal,
          200000,
          accountId: 'bank',
          counterAccountId: wallet,
        ),
      );
      expect((await h.month()).expense, 0);
      expect(await h.balance('bank'), 10000000 - 200000);
      expect(await h.balance(wallet), 200000);
    });

    test('salary is income and a debit is spending', () async {
      await h.apply(
        h.entry(FinancialEventType.salary, 9000000, accountId: 'bank'),
      );
      await h.apply(
        h.entry(
          FinancialEventType.bankDebit,
          45000,
          accountId: 'bank',
          categoryId: 'food',
        ),
      );
      final month = await h.month();
      expect(month.income, 9000000);
      expect(month.expense, 45000);
      expect(month.savingsRate, closeTo(0.995, 0.0001));
      expect(month.metric(Metrics.cashflowIn), 9000000);
      expect(month.metric(Metrics.cashflowOut), 45000);
    });
  });

  group('investments', () {
    test('a contribution is an asset movement, not spending', () async {
      await h.apply(
        h.entry(
          FinancialEventType.investmentContribution,
          1000000,
          accountId: 'bank',
        ),
      );
      final month = await h.month();
      expect(month.expense, 0);
      expect(month.metric(Metrics.investmentContributionTotal), 1000000);
      expect(await h.balance('bank'), 10000000 - 1000000);
    });

    test('a cash dividend is investment income counted once', () async {
      await h.apply(
        h.entry(FinancialEventType.dividend, 250000, accountId: 'bank'),
      );
      final month = await h.month();
      expect(month.income, 250000);
      expect(month.dimension(Metrics.incomeTypePrefix), {'dividend': 250000});
      expect(month.metric(Metrics.investmentDividendCash), 250000);
      expect(month.investmentReturns, 250000);
      expect(await h.balance('bank'), 10000000 + 250000);
    });

    test('a reinvested dividend is neither cash nor income', () async {
      await h.apply(
        h.entry(
          FinancialEventType.dividend,
          250000,
          accountId: 'bank',
          dividendReinvested: true,
        ),
      );
      final month = await h.month();
      expect(month.income, 0);
      expect(month.metric(Metrics.investmentDividendReinvested), 250000);
      expect(await h.balance('bank'), 10000000);
    });
  });

  group('corrections', () {
    test('recategorising moves the amount between categories', () async {
      await h.apply(
        h.entry(
          FinancialEventType.bankDebit,
          80000,
          accountId: 'bank',
          categoryId: 'shopping',
          fingerprint: 'fix-me',
        ),
      );
      await h.store.runTransaction(
        (tx) => h.processor.correct(
          tx,
          'fix-me',
          (current) => current.copyWith(categoryId: 'groceries'),
        ),
      );
      final month = await h.month();
      expect(month.expense, 80000);
      expect(month.dimension(Metrics.expenseCategoryPrefix), {
        'groceries': 80000,
      });
      expect(await h.balance('bank'), 10000000 - 80000);
    });

    test('reclassifying a debit as a transfer removes the spending', () async {
      await h.apply(
        h.entry(
          FinancialEventType.bankDebit,
          700000,
          accountId: 'bank',
          fingerprint: 'not-spend',
        ),
      );
      await h.store.runTransaction(
        (tx) => h.processor.correct(
          tx,
          'not-spend',
          (current) => current.copyWith(
            eventType: FinancialEventType.internalTransfer,
            counterAccountId: 'bank2',
          ),
        ),
      );
      final month = await h.month();
      expect(month.expense, 0);
      expect(
        month.metrics.keys.where((key) => key.startsWith('expense.')),
        isEmpty,
      );
      expect(await h.balance('bank2'), 5000000 + 700000);
    });
  });

  test('currencies are aggregated separately', () async {
    await h.apply(
      h.entry(FinancialEventType.bankDebit, 10000, categoryId: 'food'),
    );
    await h.apply(
      h.entry(
        FinancialEventType.bankDebit,
        2500,
        currency: 'USD',
        categoryId: 'food',
      ),
    );
    expect((await h.month()).expense, 10000);
    expect((await h.month('2026-12', 'USD')).expense, 2500);
    expect(await h.aggregates.currencies(), {'INR', 'USD'});
  });

  test('the reporting day follows the entry timestamp', () async {
    await h.apply(
      h.entry(
        FinancialEventType.bankDebit,
        10000,
        at: DateTime.utc(2026, 11, 30, 23, 59),
      ),
    );
    expect((await h.month('2026-11')).expense, 10000);
    expect(
      (await h.aggregates.days(['2026-11-30'], 'INR')).single.expense,
      10000,
    );
    expect((await h.aggregates.year('2026', 'INR')).expense, 10000);
  });
}
