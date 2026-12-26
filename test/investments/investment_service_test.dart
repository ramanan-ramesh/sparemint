import 'package:flutter_test/flutter_test.dart';
import 'package:sparemint/features/events/domain/financial_aggregate.dart';
import 'package:sparemint/features/investments/application/investment_service.dart';
import 'package:sparemint/features/investments/domain/investment_holding.dart';

import '../support/test_store.dart';
import '../support/accounting_harness.dart';

void main() {
  late AccountingHarness h;
  late InvestmentHolding fund;

  Future<InvestmentHolding> holding([String? id]) async =>
      (await h.investmentRepository.holding(id ?? fund.id))!;

  setUp(() async {
    h = AccountingHarness(await openTestStore());
    // 100 units bought for 1,000 each, now worth 1,200 each.
    fund = await h.investments.createHolding(
      name: 'Index fund',
      type: InvestmentType.mutualFund,
      currency: 'INR',
      units: 100,
      investedMinor: 10000000,
      currentValueMinor: 12000000,
    );
  });

  test('an opening position is not a contribution of this period', () async {
    expect((await h.month()).metrics, isEmpty);
    expect(fund.unrealizedGainMinor, 2000000);
  });

  test('a contribution is an asset movement, not spending', () async {
    await h.investments.contribute(fund.id, 1200000, units: 10);

    final month = await h.month();
    expect(month.expense, 0);
    expect(month.metric(Metrics.investmentContributionTotal), 1200000);
    expect(month.dimension(Metrics.investmentContributionTypePrefix), {
      'mutualFund': 1200000,
    });
    final updated = await holding();
    expect(updated.units, 110);
    expect(updated.costBasisMinor, 11200000);
    expect(updated.currentValueMinor, 13200000);
  });

  test('a redemption realises the gain at average cost', () async {
    final gain = await h.investments.withdraw(fund.id, 3000000, units: 25);
    expect(gain, 500000, reason: '30,000 proceeds - 25,000 cost');

    final updated = await holding();
    expect(updated.units, 75);
    expect(updated.costBasisMinor, 7500000);
    expect(updated.realizedGainMinor, 500000);
    expect(updated.currentValueMinor, 9000000);
    expect(updated.unrealizedGainMinor, 1500000);

    final month = await h.month();
    expect(month.expense, 0);
    expect(month.metric(Metrics.investmentWithdrawalTotal), 3000000);
    expect(month.metric(Metrics.investmentReturnRealized), 500000);
  });

  test('appreciation changes the value and no total', () async {
    await h.investments.recordValuation(
      fund.id,
      13500000,
      at: DateTime.utc(2026, 12, 21),
    );
    final updated = await holding();
    expect(updated.unrealizedGainMinor, 3500000);
    expect(updated.totalReturnMinor, 3500000);
    expect((await h.month()).metrics, isEmpty);

    final valuations = await h.investmentRepository.valuations(
      holdingId: fund.id,
    );
    expect(valuations.map((valuation) => valuation.valueMinor), [
      12000000,
      13500000,
    ]);
    expect(await h.investments.valueByMonth('INR', ['2026-11', '2026-12']), {
      '2026-11': 0,
      '2026-12': 13500000,
    });
  });

  group('dividends', () {
    test('paid out: part of the return once, with its date kept', () async {
      await h.investments.recordDividend(
        fund.id,
        250000,
        at: DateTime.utc(2026, 12, 15),
      );

      final month = await h.month();
      expect(month.expense, 0);
      expect(month.metric(Metrics.investmentDividendCash), 250000);
      expect(month.investmentReturns, 250000);

      final updated = await holding();
      expect(updated.dividendsCashMinor, 250000);
      expect(updated.currentValueMinor, 12000000);
      expect(updated.totalReturnMinor, 2250000);
      final dividend = (await h.investmentRepository.dividends()).single;
      expect(dividend.date, DateTime.utc(2026, 12, 15));
      expect(dividend.reinvested, isFalse);
    });

    test('reinvested: the holding grows and nothing is paid out', () async {
      await h.investments.recordDividend(
        fund.id,
        240000,
        reinvested: true,
        unitsAdded: 2,
      );
      final month = await h.month();
      expect(month.metric(Metrics.investmentDividendCash), 0);
      expect(month.metric(Metrics.investmentDividendReinvested), 240000);

      final updated = await holding();
      expect(updated.units, 102);
      expect(updated.currentValueMinor, 12240000);
      expect(updated.costBasisMinor, 10000000);
      expect(updated.dividendsCashMinor, 0);
      expect(updated.totalReturnMinor, 2240000, reason: 'counted once');
    });
  });

  test('amounts must be positive and the holding must exist', () async {
    await expectLater(
      h.investments.contribute(fund.id, 0),
      throwsA(isA<InvestmentException>()),
    );
    await expectLater(
      h.investments.withdraw('missing', 1000),
      throwsA(isA<InvestmentException>()),
    );
    expect((await holding()).units, 100, reason: 'nothing was applied');
  });

  test('a removed holding takes its history with it', () async {
    await h.investments.recordDividend(fund.id, 250000);
    await h.investments.deleteHolding(fund.id);

    expect(await h.investmentRepository.holdings(), isEmpty);
    expect(await h.investmentRepository.valuations(), isEmpty);
    expect(await h.investmentRepository.dividends(), isEmpty);
  });
}
