import 'package:flutter_test/flutter_test.dart';
import 'package:sparemint/features/events/domain/financial_aggregate.dart';
import 'package:sparemint/features/events/domain/financial_event_index_entry.dart';
import 'package:sparemint/features/events/domain/financial_event_type.dart';

import '../support/test_store.dart';
import '../support/accounting_harness.dart';

void main() {
  late AccountingHarness h;

  setUp(() async {
    h = AccountingHarness(await openTestStore());
    await h.seedInstruments();
  });

  group('spending', () {
    test(
      'a purchase counts once, in its category and for its merchant',
      () async {
        final purchase = h.entry(
          FinancialEventType.creditCardPurchase,
          120000,
          creditCardId: 'card',
          categoryId: 'shopping',
          merchantId: 'amazon',
          fingerprint: 'same',
        );
        await h.apply(purchase);
        await h.apply(purchase);

        final month = await h.month();
        expect(month.expense, 120000);
        expect(month.dimension(Metrics.expenseCategoryPrefix), {
          'shopping': 120000,
        });
        expect(month.dimension(Metrics.expenseMerchantPrefix), {
          'amazon': 120000,
        });
      },
    );

    test('a refund offsets spending in its category', () async {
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
      expect(month.dimension(Metrics.expenseCategoryPrefix), {
        'shopping': 200000,
      });
      expect(month.dimension(Metrics.expenseMerchantPrefix), {
        'amazon': 200000,
      });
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
    });

    test('a split counts each part in its own category', () async {
      await h.apply(
        h
            .entry(FinancialEventType.bankDebit, 80000, accountId: 'bank')
            .copyWith(categorySplits: {'groceries': 50000, 'health': 30000}),
      );
      final month = await h.month();
      expect(month.expense, 80000);
      expect(month.dimension(Metrics.expenseCategoryPrefix), {
        'groceries': 50000,
        'health': 30000,
      });
    });

    test('nothing is kept on the account or card it was paid with', () async {
      final account = await h.store.get(h.collections.accounts, 'bank');
      final card = await h.store.get(h.collections.creditCards, 'card');
      await h.apply(
        h.entry(
          FinancialEventType.bankDebit,
          45000,
          accountId: 'bank',
          categoryId: 'food',
        ),
      );
      await h.apply(
        h.entry(
          FinancialEventType.creditCardPurchase,
          90000,
          creditCardId: 'card',
          categoryId: 'food',
        ),
      );

      expect(await h.store.get(h.collections.accounts, 'bank'), account);
      expect(await h.store.get(h.collections.creditCards, 'card'), card);
      expect(account!.keys, isNot(contains('balanceMinor')));
      expect(card!.keys, isNot(contains('outstandingMinor')));
    });
  });

  group('investments', () {
    test('a contribution is an asset movement, not spending', () async {
      await h.apply(
        h.entry(FinancialEventType.investmentContribution, 1000000),
      );
      final month = await h.month();
      expect(month.expense, 0);
      expect(month.metric(Metrics.investmentContributionTotal), 1000000);
    });

    test('a dividend is part of the return, paid out or reinvested', () async {
      await h.apply(h.entry(FinancialEventType.dividend, 250000));
      await h.apply(
        h.entry(FinancialEventType.dividend, 100000, dividendReinvested: true),
      );
      final month = await h.month();
      expect(month.expense, 0);
      expect(month.metric(Metrics.investmentDividendCash), 250000);
      expect(month.metric(Metrics.investmentDividendReinvested), 100000);
      expect(month.investmentReturns, 350000);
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
    });

    test('reversing an expense takes it out of every total', () async {
      await h.apply(
        h.entry(
          FinancialEventType.bankDebit,
          700000,
          accountId: 'bank',
          categoryId: 'rent',
          merchantId: 'landlord',
          fingerprint: 'not-spend',
        ),
      );
      await h.store.runTransaction(
        (tx) => h.processor.reverse(tx, 'not-spend'),
      );
      expect((await h.month()).metrics, isEmpty);
      expect((await h.indexEntries()).single.isApplied, isFalse);
    });
  });

  test('events of types that are no longer tracked change nothing', () async {
    for (final type in [
      'salary',
      'internalTransfer',
      'creditCardBillPayment',
    ]) {
      final entry = FinancialEventIndexEntry.fromJson({
        'id': 'old-$type',
        'occurredAt': '2026-12-10T10:00:00.000Z',
        'amountMinor': 500000,
        'currency': 'INR',
        'eventType': type,
        'accountId': 'bank',
        'goalId': 'a-goal',
      });
      expect(entry.eventType, FinancialEventType.unknown);
      await h.apply(entry);
    }
    expect((await h.month()).metrics, isEmpty);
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
