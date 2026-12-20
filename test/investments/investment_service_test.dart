import 'package:flutter_test/flutter_test.dart';
import 'package:sparemint/features/events/domain/financial_aggregate.dart';
import 'package:sparemint/features/events/domain/financial_event_type.dart';
import 'package:sparemint/features/goals/application/goal_service.dart';
import 'package:sparemint/features/goals/domain/allocation_rules.dart';
import 'package:sparemint/features/goals/domain/financial_goal.dart';
import 'package:sparemint/features/goals/domain/goal_funding_records.dart';
import 'package:sparemint/features/ingestion/application/ingestion_pipeline.dart';
import 'package:sparemint/features/ingestion/application/review_service.dart';
import 'package:sparemint/features/ingestion/domain/message_source.dart';
import 'package:sparemint/features/investments/application/investment_service.dart';
import 'package:sparemint/features/investments/domain/investment_holding.dart';

import '../support/test_store.dart';
import '../support/accounting_harness.dart';

void main() {
  late AccountingHarness h;
  late InvestmentHolding fund;

  Future<InvestmentHolding> holding([String? id]) async =>
      (await h.investmentRepository.holding(id ?? fund.id))!;

  Future<GoalSnapshot> goalSnapshot(String goalId) async =>
      (await h.goals.overview()).goals.firstWhere(
        (item) => item.goal.id == goalId,
      );

  setUp(() async {
    h = AccountingHarness(await openTestStore());
    await h.seedInstruments();
    // 100 units bought for 1,000 each, now worth 1,200 each.
    fund = await h.investments.createHolding(
      name: 'Index fund',
      type: InvestmentType.mutualFund,
      currency: 'INR',
      units: 100,
      investedMinor: 10000000,
      currentValueMinor: 12000000,
      dividendAccountId: 'bank',
    );
  });

  test('an opening position is not a contribution of this period', () async {
    expect((await h.month()).metrics, isEmpty);
    expect(fund.unrealizedGainMinor, 2000000);
  });

  test('a contribution is an asset movement, not spending', () async {
    await h.investments.contribute(
      fund.id,
      1200000,
      units: 10,
      fromAccountId: 'bank',
    );

    final month = await h.month();
    expect(month.expense, 0);
    expect(month.metric(Metrics.investmentContributionTotal), 1200000);
    expect(month.dimension(Metrics.investmentContributionTypePrefix), {
      'mutualFund': 1200000,
    });
    expect(await h.balance('bank'), 10000000 - 1200000);
    final updated = await holding();
    expect(updated.units, 110);
    expect(updated.costBasisMinor, 11200000);
    expect(updated.currentValueMinor, 13200000);
  });

  test('a redemption realises the gain at average cost', () async {
    final gain = await h.investments.withdraw(
      fund.id,
      3000000,
      units: 25,
      toAccountId: 'bank',
    );
    expect(gain, 500000, reason: '30,000 proceeds - 25,000 cost');

    final updated = await holding();
    expect(updated.units, 75);
    expect(updated.costBasisMinor, 7500000);
    expect(updated.realizedGainMinor, 500000);
    expect(updated.currentValueMinor, 9000000);
    expect(updated.unrealizedGainMinor, 1500000);

    final month = await h.month();
    expect(month.income, 0, reason: 'a redemption is not income');
    expect(month.expense, 0);
    expect(month.metric(Metrics.investmentWithdrawalTotal), 3000000);
    expect(month.metric(Metrics.investmentReturnRealized), 500000);
    expect(await h.balance('bank'), 10000000 + 3000000);
  });

  test('appreciation changes the value but is never income', () async {
    await h.investments.recordValuation(
      fund.id,
      13500000,
      at: DateTime.utc(2026, 12, 21),
    );
    final updated = await holding();
    expect(updated.unrealizedGainMinor, 3500000);
    expect(updated.totalReturnMinor, 3500000);
    expect((await h.month()).metrics, isEmpty);
    expect(await h.balance('bank'), 10000000);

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
    test(
      'paid to the bank: income once, balance up, date and account kept',
      () async {
        await h.investments.recordDividend(
          fund.id,
          250000,
          at: DateTime.utc(2026, 12, 15),
        );

        final month = await h.month();
        expect(month.income, 250000);
        expect(month.dimension(Metrics.incomeTypePrefix), {'dividend': 250000});
        expect(month.metric(Metrics.investmentDividendCash), 250000);
        expect(await h.balance('bank'), 10000000 + 250000);

        final updated = await holding();
        expect(updated.dividendsCashMinor, 250000);
        expect(updated.currentValueMinor, 12000000);
        expect(updated.totalReturnMinor, 2250000);
        final dividend = (await h.investmentRepository.dividends()).single;
        expect(dividend.date, DateTime.utc(2026, 12, 15));
        expect(dividend.accountId, 'bank');
        expect(dividend.reinvested, isFalse);
      },
    );

    test('reinvested: holding grows, no cash and no income', () async {
      await h.investments.recordDividend(
        fund.id,
        240000,
        reinvested: true,
        unitsAdded: 2,
      );
      final month = await h.month();
      expect(month.income, 0);
      expect(month.metric(Metrics.investmentDividendReinvested), 240000);
      expect(await h.balance('bank'), 10000000);

      final updated = await holding();
      expect(updated.units, 102);
      expect(updated.currentValueMinor, 12240000);
      expect(updated.costBasisMinor, 10000000);
      expect(updated.dividendsCashMinor, 0);
      expect(updated.totalReturnMinor, 2240000, reason: 'counted once');
    });

    test('reported by the bank and recorded by hand is one dividend', () async {
      final sms = FakeSource('sms');
      final outcome = await h.pipeline.process(
        sms,
        SourceMessage(
          nativeId: 'd1',
          receivedAtUtc: h.clock.nowUtc(),
          body: 'Rs.2,500.00 credited to A/c XX1234 - DIVIDEND INDEX FUND.',
        ),
      );
      expect(outcome, IngestionOutcome.applied);

      await h.investments.recordDividend(
        fund.id,
        250000,
        at: h.clock.nowUtc().add(const Duration(days: 1)),
      );
      final month = await h.month();
      expect(month.income, 250000);
      expect(await h.balance('bank'), 10000000 + 250000);
      expect((await holding()).dividendsCashMinor, 250000);
      expect(
        (await h.indexEntries())
            .where((entry) => entry.eventType == FinancialEventType.dividend)
            .single
            .investmentId,
        fund.id,
      );
    });

    test(
      'recorded by hand and then reported by the bank is one dividend',
      () async {
        await h.investments.recordDividend(fund.id, 250000);
        final outcome = await h.pipeline.process(
          FakeSource('sms'),
          SourceMessage(
            nativeId: 'd1',
            receivedAtUtc: h.clock.nowUtc().add(const Duration(days: 2)),
            body: 'Rs.2,500.00 credited to A/c XX1234 - DIVIDEND INDEX FUND.',
          ),
        );
        expect(outcome, IngestionOutcome.mergedAcrossSources);
        expect((await h.month()).income, 250000);
        expect(await h.balance('bank'), 10000000 + 250000);
      },
    );
  });

  group('goal-linked investments', () {
    late FinancialGoal car;
    late FinancialGoal home;

    setUp(() async {
      car = await h.goals.createGoal(
        name: 'Car',
        category: GoalCategory.vehicle,
        targetMinor: 50000000,
        currency: 'INR',
      );
      home = await h.goals.createGoal(
        name: 'Home',
        category: GoalCategory.homeImprovement,
        targetMinor: 80000000,
        currency: 'INR',
      );
    });

    test('the linked part counts towards the goal at market value', () async {
      await h.goals.linkInvestment(
        FundingOwner.goal(car.id),
        fund.id,
        basis: AllocationBasis.units,
        value: 40,
      );
      var goal = await goalSnapshot(car.id);
      expect(goal.funding.investmentValueMinor, 4800000);
      expect(goal.funding.investmentContributionsMinor, 4000000);
      expect(goal.funding.investmentReturnsMinor, 800000);

      await h.investments.recordValuation(fund.id, 15000000);
      goal = await goalSnapshot(car.id);
      expect(goal.funding.investmentValueMinor, 6000000);
      expect(goal.funding.progressPercent, 12);
    });

    test('a holding is never counted for two goals', () async {
      await h.goals.linkInvestment(
        FundingOwner.goal(car.id),
        fund.id,
        basis: AllocationBasis.units,
        value: 70,
      );
      await expectLater(
        h.goals.linkInvestment(
          FundingOwner.goal(home.id),
          fund.id,
          basis: AllocationBasis.percentage,
          value: 40,
        ),
        throwsA(isA<GoalValidationException>()),
      );
      await h.goals.linkInvestment(
        FundingOwner.goal(home.id),
        fund.id,
        basis: AllocationBasis.percentage,
        value: 30,
      );
      final overview = await h.goals.overview();
      expect(
        overview.goals.fold(
          0,
          (sum, goal) => sum + goal.funding.investmentValueMinor,
        ),
        12000000,
      );
    });

    test(
      'withdrawing from a goal allocation reduces the goal funding',
      () async {
        final link = await h.goals.linkInvestment(
          FundingOwner.goal(car.id),
          fund.id,
          basis: AllocationBasis.units,
          value: 40,
        );
        final gain = await h.investments.withdraw(
          fund.id,
          1200000,
          units: 10,
          toAccountId: 'bank',
          fromAllocationId: link.id,
        );
        expect(gain, 200000);

        final goal = await goalSnapshot(car.id);
        expect(goal.funding.investmentValueMinor, 3600000, reason: '30 units');
        expect(
          goal.contributions.single.kind,
          GoalContributionKind.investmentWithdrawal,
        );
        expect(goal.contributions.single.amountMinor, 1200000);
        final month = await h.month();
        expect(month.metric(Metrics.goalWithdrawalTotal), 1200000);
        expect(month.expense, 0);
        expect(await h.balance('bank'), 10000000 + 1200000);
      },
    );

    test('units owned by a goal cannot be sold as unallocated', () async {
      await h.goals.linkInvestment(
        FundingOwner.goal(car.id),
        fund.id,
        basis: AllocationBasis.units,
        value: 40,
      );
      await expectLater(
        h.investments.withdraw(fund.id, 8400000, units: 70),
        throwsA(isA<GoalValidationException>()),
      );
      expect((await holding()).units, 100, reason: 'nothing was applied');
      expect((await h.month()).metrics, isEmpty);

      await h.investments.withdraw(fund.id, 7200000, units: 60);
      expect(
        (await goalSnapshot(car.id)).funding.investmentValueMinor,
        4800000,
      );
    });

    test('a percentage link takes its share of contributions', () async {
      await h.goals.linkInvestment(
        FundingOwner.goal(car.id),
        fund.id,
        basis: AllocationBasis.percentage,
        value: 50,
      );
      await h.investments.contribute(fund.id, 1200000, units: 10);

      final goal = await goalSnapshot(car.id);
      expect(goal.funding.investmentValueMinor, 6600000);
      expect(goal.contributions.single.amountMinor, 600000);
      final month = await h.month();
      expect(month.metric(Metrics.goalContributionTotal), 600000);
      expect(month.expense, 0);
    });

    test('new units can be bought directly for a goal', () async {
      final link = await h.goals.linkInvestment(
        FundingOwner.goal(car.id),
        fund.id,
        basis: AllocationBasis.units,
        value: 40,
      );
      await h.investments.contribute(
        fund.id,
        1200000,
        units: 10,
        allocationId: link.id,
      );
      final goal = await goalSnapshot(car.id);
      expect(goal.funding.investmentValueMinor, 6000000, reason: '50 units');
      expect(goal.contributions.single.amountMinor, 1200000);
    });

    test('a linked holding cannot be deleted', () async {
      final link = await h.goals.linkInvestment(
        FundingOwner.goal(car.id),
        fund.id,
        basis: AllocationBasis.percentage,
        value: 10,
      );
      await expectLater(
        h.investments.deleteHolding(fund.id),
        throwsA(isA<InvestmentException>()),
      );
      await h.goals.unlinkInvestment(link.id);
      await h.investments.deleteHolding(fund.id);
      expect(await h.investmentRepository.holdings(), isEmpty);
      expect(await h.investmentRepository.valuations(), isEmpty);
    });
  });

  test('a reviewed SIP debit is applied to the chosen holding', () async {
    final sms = FakeSource('sms');
    await h.pipeline.process(
      sms,
      SourceMessage(
        nativeId: 'sip',
        receivedAtUtc: h.clock.nowUtc(),
        body:
            'Rs.5,000.00 debited from A/c XX1234 towards SIP - INDEX FUND '
            'MF via NACH.',
      ),
    );
    final item = (await h.review.inbox()).pending.single;
    expect(item.suggestedType, FinancialEventType.investmentContribution);

    await h.review.resolve(
      item.id,
      ReviewDecision(
        eventType: FinancialEventType.investmentContribution,
        investmentId: fund.id,
      ),
    );
    final updated = await holding();
    expect(updated.costBasisMinor, 10500000);
    expect(updated.currentValueMinor, 12500000);
    final month = await h.month();
    expect(month.expense, 0);
    expect(month.metric(Metrics.investmentContributionTotal), 500000);
    expect(await h.balance('bank'), 10000000 - 500000);
    expect((await h.review.inbox()).pending, isEmpty);
  });

  test('the portfolio keeps currencies apart', () async {
    await h.investments.createHolding(
      name: 'US ETF',
      type: InvestmentType.stock,
      currency: 'USD',
      investedMinor: 100000,
      currentValueMinor: 110000,
    );
    final portfolio = await h.investments.portfolio();
    expect(portfolio.byCurrency['INR']!.valueMinor, 12000000);
    expect(portfolio.byCurrency['INR']!.unrealizedGainMinor, 2000000);
    expect(portfolio.byCurrency['USD']!.totalReturnMinor, 10000);
  });
}
