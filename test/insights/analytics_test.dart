import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sparemint/features/events/application/aggregate_auditor.dart';
import 'package:sparemint/features/events/domain/financial_event_type.dart';
import 'package:sparemint/features/ingestion/application/ingestion_pipeline.dart';
import 'package:sparemint/features/ingestion/domain/categories.dart';
import 'package:sparemint/features/ingestion/domain/message_source.dart';
import 'package:sparemint/features/ingestion/domain/source_checkpoint.dart';
import 'package:sparemint/features/insights/application/analytics_service.dart';
import 'package:sparemint/features/insights/application/insights_service.dart';
import 'package:sparemint/features/insights/application/saved_views_service.dart';
import 'package:sparemint/features/insights/data/analytics_repository.dart';
import 'package:sparemint/features/insights/data/saved_view_repository.dart';
import 'package:sparemint/features/insights/domain/analytics_filter.dart';
import 'package:sparemint/features/insights/domain/analytics_models.dart';
import 'package:sparemint/features/insights/domain/analytics_periods.dart';
import 'package:sparemint/features/insights/domain/insight_rules.dart';
import 'package:sparemint/features/insights/domain/insight_view.dart';
import 'package:sparemint/features/insights/domain/salary.dart';

import '../support/accounting_harness.dart';
import '../support/test_store.dart';

DateTime day(int year, int month, int day) => DateTime.utc(year, month, day);

void main() {
  group('AnalyticsPeriods', () {
    test('rolling ranges follow today, a custom range stays put', () {
      const rolling = AnalyticsFilter(
        dateRangeType: DateRangeType.last12Months,
      );
      final fixed = const AnalyticsFilter().withRange(
        DateRangeType.custom,
        start: day(2026, 1, 1),
        end: day(2026, 12, 31),
      );
      expect(
        rolling.resolveRange(day(2026, 12, 20)),
        DateRange(day(2026, 1, 1), day(2026, 12, 20)),
      );
      expect(
        rolling.resolveRange(day(2027, 2, 3)),
        DateRange(day(2026, 3, 1), day(2027, 2, 3)),
      );
      for (final today in [day(2026, 12, 20), day(2027, 2, 3)]) {
        expect(
          fixed.resolveRange(today),
          DateRange(day(2026, 1, 1), day(2026, 12, 31)),
        );
      }
      expect(DateRangeType.last12Months.isRolling, isTrue);
      expect(DateRangeType.custom.isRolling, isFalse);
    });

    test('every preset resolves to the expected days', () {
      final today = day(2026, 12, 20);
      DateRange of(DateRangeType type) => AnalyticsFilter(
        dateRangeType: type,
      ).resolveRange(today, earliest: day(2024, 3, 9));
      expect(of(DateRangeType.thisMonth), DateRange(day(2026, 12, 1), today));
      expect(
        of(DateRangeType.lastMonth),
        DateRange(day(2026, 11, 1), day(2026, 11, 30)),
      );
      expect(of(DateRangeType.last3Months), DateRange(day(2026, 10, 1), today));
      expect(of(DateRangeType.last6Months), DateRange(day(2026, 7, 1), today));
      expect(of(DateRangeType.thisYear), DateRange(day(2026, 1, 1), today));
      expect(
        of(DateRangeType.previousYear),
        DateRange(day(2025, 1, 1), day(2025, 12, 31)),
      );
      expect(of(DateRangeType.allTime), DateRange(day(2024, 3, 9), today));
    });

    test('intervals cut a range on calendar boundaries', () {
      final range = DateRange(day(2026, 11, 26), day(2026, 12, 9));
      expect(
        AnalyticsPeriods.buckets(range, AggregationInterval.weekly),
        [
          DateRange(day(2026, 11, 26), day(2026, 11, 29)),
          DateRange(day(2026, 11, 30), day(2026, 12, 6)),
          DateRange(day(2026, 12, 7), day(2026, 12, 9)),
        ],
        reason: 'weeks start on Monday and are cut off at the ends',
      );
      expect(AnalyticsPeriods.buckets(range, AggregationInterval.monthly), [
        DateRange(day(2026, 11, 26), day(2026, 11, 30)),
        DateRange(day(2026, 12, 1), day(2026, 12, 9)),
      ]);
      expect(
        AnalyticsPeriods.buckets(
          DateRange(day(2026, 1, 1), day(2026, 12, 31)),
          AggregationInterval.quarterly,
        ).map((quarter) => quarter.end),
        [
          day(2026, 3, 31),
          day(2026, 6, 30),
          day(2026, 9, 30),
          day(2026, 12, 31),
        ],
      );
      expect(
        AnalyticsPeriods.buckets(range, AggregationInterval.daily),
        hasLength(14),
      );
    });

    test('the interval offered depends on the length of the range', () {
      final month = DateRange(day(2026, 12, 1), day(2026, 12, 20));
      final halfYear = DateRange(day(2026, 7, 1), day(2026, 12, 20));
      expect(
        AnalyticsPeriods.defaultInterval(month),
        AggregationInterval.daily,
      );
      expect(
        AnalyticsPeriods.defaultInterval(halfYear),
        AggregationInterval.monthly,
      );
      expect(AnalyticsPeriods.allowedIntervals(halfYear), [
        AggregationInterval.weekly,
        AggregationInterval.monthly,
        AggregationInterval.quarterly,
      ]);
      expect(
        AnalyticsPeriods.effectiveInterval(halfYear, AggregationInterval.daily),
        AggregationInterval.monthly,
        reason: '173 daily points are too many for a chart',
      );
    });

    test('comparison periods', () {
      expect(
        AnalyticsPeriods.previousEquivalent(
          DateRange(day(2026, 12, 1), day(2026, 12, 20)),
        ),
        DateRange(day(2026, 11, 1), day(2026, 11, 20)),
      );
      expect(
        AnalyticsPeriods.previousEquivalent(
          DateRange(day(2026, 3, 1), day(2026, 3, 31)),
        ),
        DateRange(day(2026, 2, 1), day(2026, 2, 28)),
        reason: 'a whole month is compared with the whole month before',
      );
      expect(
        AnalyticsPeriods.previousEquivalent(
          DateRange(day(2026, 7, 1), day(2026, 12, 20)),
        ),
        DateRange(day(2026, 1, 1), day(2026, 6, 20)),
      );
      expect(
        AnalyticsPeriods.previousEquivalent(
          DateRange(day(2026, 12, 11), day(2026, 12, 20)),
        ),
        DateRange(day(2026, 12, 1), day(2026, 12, 10)),
      );
      expect(
        AnalyticsPeriods.samePeriodLastYear(
          DateRange(day(2024, 2, 1), day(2024, 2, 29)),
        ),
        DateRange(day(2023, 2, 1), day(2023, 2, 28)),
      );
      expect(
        AnalyticsPeriods.monthsIn(
          DateRange(day(2026, 7, 1), day(2026, 12, 20)),
        ),
        closeTo(5 + 20 / 31, 1e-9),
      );
    });
  });

  group('AnalyticsService', () {
    late AccountingHarness h;
    late AnalyticsService analytics;
    late FakeSource sms;
    var sequence = 0;

    const food = 'food';
    const travel = 'travel';
    const stay = 'c-stay';
    const alcohol = 'c-alcohol';
    const europe = 'europe 2027';
    const all = AnalyticsFilter(transactionScope: TransactionScope.all);

    Future<String> spend(
      int amount,
      DateTime at,
      String? category, {
      List<String> tags = const [],
      FinancialEventType type = FinancialEventType.bankDebit,
      String currency = 'INR',
      String? accountId = 'bank',
      String? creditCardId,
      Map<String, int> splits = const {},
      String? merchant,
      String? fingerprint,
    }) async {
      final entry = await h.apply(
        h
            .entry(
              type,
              amount,
              at: at,
              currency: currency,
              accountId: creditCardId == null ? accountId : null,
              creditCardId: creditCardId,
              categoryId: category,
              merchantId: merchant,
              fingerprint: fingerprint,
            )
            .copyWith(tags: tags, categorySplits: splits),
      );
      return entry.eventFingerprint;
    }

    /// The example of the plan: a tagged trip next to everyday spending.
    Future<void> seedTrip() async {
      await spend(3500000, day(2026, 10, 3), travel, tags: ['Europe 2027']);
      await spend(2000000, day(2026, 10, 5), stay, tags: ['Europe 2027']);
      await spend(300000, day(2026, 11, 2), food, tags: ['Europe 2027']);
      await spend(80000, day(2026, 11, 12), food);
      await spend(200000, day(2026, 12, 6), alcohol);
    }

    Map<String, int> amounts(List<CategoryBreakdown> breakdown) => {
      for (final entry in breakdown) entry.categoryId: entry.amount,
    };

    Future<IngestionOutcome> ingest(String body, {String? nativeId}) {
      final message = SourceMessage(
        nativeId: nativeId ?? 'sms-${sequence++}',
        receivedAtUtc: h.clock.nowUtc(),
        body: body,
      );
      return h.pipeline.process(sms, message);
    }

    setUp(() async {
      Categories.useCustom(const [
        SpendingCategory(stay, 'Accommodation', custom: true),
        SpendingCategory(alcohol, 'Alcohol', custom: true),
      ]);
      h = AccountingHarness(await openTestStore());
      await h.seedInstruments();
      analytics = AnalyticsService(
        repository: AnalyticsRepository(h.store, h.collections),
        ingestion: h.ingestion,
        clock: h.clock,
      );
      sms = FakeSource(
        'sms',
        cursorType: CursorType.timestampNativeId,
        sourceType: SourceType.sms,
      );
      h.sync.register(sms);
    });

    tearDown(() => Categories.useCustom(const []));

    group('scopes', () {
      test('category analysis leaves tagged spending out by default', () async {
        await seedTrip();
        const filter = AnalyticsFilter();
        expect(filter.transactionScope, TransactionScope.untaggedOnly);

        final overview = await analytics.overview(filter);
        expect(amounts(overview.categoryBreakdown), {
          alcohol: 200000,
          food: 80000,
        });
        expect(overview.summary.netExpense, 280000);
        expect(overview.summary.transactionCount, 2);
        expect(overview.categoryBreakdown.first.categoryName, 'Alcohol');
        expect(
          overview.categoryBreakdown.first.percentage,
          closeTo(200000 / 280000 * 100, 1e-9),
        );
      });

      test('a tag has its own category composition', () async {
        await seedTrip();
        final tag = await analytics.tagAnalytics(
          const AnalyticsFilter(),
          europe,
        );
        expect(tag.tagName, 'Europe 2027');
        expect(amounts(tag.categoryBreakdown), {
          travel: 3500000,
          stay: 2000000,
          food: 300000,
        });
        expect(tag.totalExpense, 5800000);
        expect(tag.transactionCount, 3);
        expect(tag.averageTransactionAmount, 1933333);
        expect(tag.startDate, day(2026, 10, 3));
        expect(tag.endDate, day(2026, 11, 2));
      });

      test('tagged only and all are explicit choices', () async {
        await seedTrip();
        final tagged = await analytics.overview(
          const AnalyticsFilter(transactionScope: TransactionScope.taggedOnly),
        );
        expect(tagged.summary.netExpense, 5800000);
        final everything = await analytics.overview(all);
        expect(everything.summary.netExpense, 6080000);
        expect(amounts(everything.categoryBreakdown)[food], 380000);
        expect(everything.summary.transactionCount, 5);
      });

      test(
        'selecting a tag limits the analysis to it, whatever the scope',
        () async {
          await seedTrip();
          await spend(50000, day(2026, 11, 20), food, tags: ['Work']);
          final overview = await analytics.overview(
            const AnalyticsFilter(tagIds: {europe}),
          );
          expect(overview.summary.netExpense, 5800000);
          final category = await analytics.categoryAnalytics(
            const AnalyticsFilter(tagIds: {europe}),
            food,
          );
          expect(
            category.summary.netExpense,
            300000,
            reason: 'the tag stays the context inside a category',
          );
        },
      );

      test('an expense with several tags counts once overall', () async {
        await spend(
          100000,
          day(2026, 12, 1),
          food,
          tags: ['Europe 2027', 'Work'],
        );
        await spend(40000, day(2026, 12, 2), food, tags: ['Work']);

        final tags = await analytics.tagSummaries(const AnalyticsFilter());
        expect(
          {for (final tag in tags) tag.tagName: tag.totalExpense},
          {'Work': 140000, 'Europe 2027': 100000},
        );
        final overview = await analytics.overview(all);
        expect(
          overview.summary.netExpense,
          140000,
          reason: 'not the sum of the tag totals, which is 240000',
        );
        expect(overview.summary.transactionCount, 2);
      });
    });

    group('what counts', () {
      test('spending without a category is kept as Unclassified', () async {
        await spend(70000, day(2026, 12, 3), null);
        await spend(30000, day(2026, 12, 4), food);
        final overview = await analytics.overview(const AnalyticsFilter());
        expect(overview.summary.netExpense, 100000);
        expect(overview.unclassified!.amount, 70000);
        expect(overview.unclassified!.categoryName, 'Unclassified');
        expect(
          overview.summary.highestSpendingCategory!.isUnclassified,
          isTrue,
        );

        final unclassified = await analytics.categoryAnalytics(
          const AnalyticsFilter(),
          Categories.unclassified,
        );
        expect(unclassified.contributions, hasLength(1));
      });

      test('a refund offsets spending in its category', () async {
        await spend(120000, day(2026, 12, 3), food);
        await spend(
          20000,
          day(2026, 12, 5),
          food,
          type: FinancialEventType.bankRefund,
        );
        final overview = await analytics.overview(const AnalyticsFilter());
        expect(overview.summary.totalExpense, 120000);
        expect(overview.summary.totalRefund, 20000);
        expect(overview.summary.netExpense, 100000);
        expect(
          overview.summary.transactionCount,
          1,
          reason: 'a refund is not a transaction of its own',
        );
        expect(amounts(overview.categoryBreakdown), {food: 100000});
        expect(overview.summary.averageTransaction, 120000);
      });

      test('transfers and card bill payments never become spending', () async {
        expect(
          await ingest(
            'Rs.649.00 spent on Axis Bank Card XX4321 at NETFLIX. Avl Lmt '
            'Rs.150000',
          ),
          IngestionOutcome.applied,
        );
        for (final notSpending in [
          'Rs.20000.00 debited from A/c XX1234 and credited to A/c XX5678 '
              '(IMPS Ref 634511112222).',
          'Rs.9400.00 debited from A/c XX1234 towards AXIS BANK CREDIT CARD '
              'XX4321 bill payment. Ref 800001.',
          'INR 95000.00 credited to your A/c XX1234 towards SALARY from '
              'ACME CORP.',
        ]) {
          expect(
            await ingest(notSpending),
            IngestionOutcome.notSpending,
            reason: notSpending,
          );
        }
        final overview = await analytics.overview(all);
        expect(overview.summary.netExpense, 64900);
        expect(overview.summary.transactionCount, 1);
        expect(amounts(overview.categoryBreakdown), {'subscriptions': 64900});
      });

      test('investment movements are not spending', () async {
        await spend(30000, day(2026, 12, 4), food);
        await h.apply(
          h.entry(
            FinancialEventType.investmentContribution,
            1000000,
            at: day(2026, 12, 5),
          ),
        );
        await h.apply(
          h.entry(FinancialEventType.dividend, 50000, at: day(2026, 12, 6)),
        );
        final overview = await analytics.overview(all);
        expect(overview.summary.netExpense, 30000);
        expect(overview.investing.invested, 1000000);
        expect(overview.investing.realisedReturns, 50000);
      });

      test('the same message never contributes twice', () async {
        const body =
            'Rs.450.00 spent on Axis Bank Card XX4321 at SWIGGY. Avl Lmt Rs.1';
        expect(await ingest(body, nativeId: 'm1'), IngestionOutcome.applied);
        expect(await ingest(body, nativeId: 'm1'), IngestionOutcome.duplicate);
        final fingerprint = await spend(
          9900,
          day(2026, 12, 9),
          food,
          fingerprint: 'same',
        );
        await spend(9900, day(2026, 12, 9), food, fingerprint: fingerprint);

        final overview = await analytics.overview(const AnalyticsFilter());
        expect(overview.summary.netExpense, 45000 + 9900);
        expect(overview.summary.transactionCount, 2);
      });

      test('currencies are never combined', () async {
        await spend(100000, day(2026, 12, 3), food);
        await spend(2500, day(2026, 12, 4), food, currency: 'USD');
        expect(await analytics.currencies(), ['INR', 'USD']);
        expect(await analytics.resolveCurrency(null), 'INR');
        expect(await analytics.resolveCurrency('EUR'), 'INR');

        final rupees = await analytics.overview(const AnalyticsFilter());
        expect(rupees.summary.netExpense, 100000);
        final dollars = await analytics.overview(
          const AnalyticsFilter(currencyCode: 'USD'),
        );
        expect(dollars.summary.netExpense, 2500);
        expect(dollars.summary.transactionCount, 1);
      });
    });

    group('corrections', () {
      test('recategorising moves the amount between categories', () async {
        final id = await spend(90000, day(2026, 12, 3), food);
        await spend(10000, day(2026, 12, 4), food);
        expect(
          amounts(await analytics.categoryBreakdown(const AnalyticsFilter())),
          {food: 100000},
        );

        await h.review.recategorize(id, 'groceries');
        expect(
          amounts(await analytics.categoryBreakdown(const AnalyticsFilter())),
          {'groceries': 90000, food: 10000},
        );
        final audit = await AggregateAuditor(
          h.store,
          h.collections,
          h.processor.rules,
        ).verify();
        expect(audit.mismatches, isEmpty);
      });

      test(
        'adding and removing a tag moves an expense between scopes',
        () async {
          final id = await spend(90000, day(2026, 12, 3), food);
          const untagged = AnalyticsFilter();

          await h.review.recategorize(id, food, tags: ['Europe 2027']);
          expect((await analytics.overview(untagged)).summary.netExpense, 0);
          expect(
            (await analytics.tagAnalytics(untagged, europe)).totalExpense,
            90000,
          );

          await h.review.recategorize(id, food, tags: const []);
          expect(
            (await analytics.overview(untagged)).summary.netExpense,
            90000,
          );
          expect(await analytics.tagSummaries(untagged), isEmpty);
        },
      );

      test('splitting spreads one expense over its categories', () async {
        final id = await spend(100000, day(2026, 12, 3), food);
        await h.review.splitCategories(id, {food: 60000, alcohol: 40000});

        final overview = await analytics.overview(const AnalyticsFilter());
        expect(amounts(overview.categoryBreakdown), {
          food: 60000,
          alcohol: 40000,
        });
        expect(overview.summary.transactionCount, 1);

        final part = await analytics.categoryAnalytics(
          const AnalyticsFilter(),
          alcohol,
        );
        expect(part.summary.netExpense, 40000);
        expect(part.contributions.single.isPartial, isTrue);
      });

      test('taking an expense out removes its contribution', () async {
        final id = await spend(90000, day(2026, 12, 3), food);
        await h.review.remove(id);
        expect(await analytics.hasSpending(), isFalse);
      });

      test('answers are reused until the contributions change', () async {
        await spend(90000, day(2026, 12, 3), food);
        const filter = AnalyticsFilter();
        final first = await analytics.categoryBreakdown(filter);
        expect(
          identical(await analytics.categoryBreakdown(filter), first),
          isTrue,
        );
        await spend(10000, day(2026, 12, 4), food);
        final second = await analytics.categoryBreakdown(filter);
        expect(identical(second, first), isFalse);
        expect(amounts(second), {food: 100000});
      });
    });

    group('overview', () {
      setUp(() async {
        for (final (month, amount) in [
          (2, 300000),
          (7, 100000),
          (8, 200000),
          (11, 400000),
          (12, 310000),
        ]) {
          await spend(amount, day(2026, month, 10), food, merchant: 'swiggy');
        }
        await spend(150000, day(2026, 12, 12), 'fuel', creditCardId: 'card');
      });

      test('defaults: last six months of untagged spending', () async {
        const filter = AnalyticsFilter();
        expect(filter.dateRangeType, DateRangeType.last6Months);
        final overview = await analytics.overview(filter);
        expect(overview.range, DateRange(day(2026, 7, 1), day(2026, 12, 20)));

        final summary = overview.summary;
        expect(summary.netExpense, 1160000);
        expect(summary.transactionCount, 5);
        expect(
          summary.monthlyAverage,
          (1160000 / (5 + 20 / 31)).round(),
          reason: 'the running month counts by the days that have passed',
        );
        expect(summary.highestSpendingCategory!.categoryId, food);
        expect(
          summary.comparedWith,
          DateRange(day(2026, 1, 1), day(2026, 6, 20)),
        );
        expect(summary.previousPeriodExpense, 300000);
        expect(
          summary.percentageChange,
          closeTo((1160000 - 300000) / 300000 * 100, 1e-9),
        );
        expect(overview.topMerchants.single.name, 'Swiggy');
        expect(overview.topMerchants.single.amount, 1010000);
      });

      test('the trend follows the interval of the filter', () async {
        final monthly = await analytics.spendingTimeline(
          const AnalyticsFilter(),
        );
        expect(monthly.interval, AggregationInterval.monthly);
        expect(monthly.points.map((point) => point.amount), [
          100000,
          200000,
          0,
          0,
          400000,
          460000,
        ]);
        expect(monthly.points.last.transactionCount, 2);
        expect(monthly.points.last.averageAmount, 230000);
        expect(monthly.points.last.periodEnd, day(2026, 12, 20));
        expect(monthly.highest!.periodStart, day(2026, 12, 1));
        expect(monthly.comparisonPoints, isEmpty);

        final quarterly = await analytics.spendingTimeline(
          const AnalyticsFilter(
            aggregationInterval: AggregationInterval.quarterly,
          ),
        );
        expect(quarterly.points.map((point) => point.amount), [300000, 860000]);
      });

      test('a comparison period is aligned interval by interval', () async {
        final previous = await analytics.spendingTimeline(
          const AnalyticsFilter(
            comparisonPeriod: ComparisonPeriod.previousPeriod,
          ),
        );
        expect(
          previous.comparisonRange,
          DateRange(day(2026, 1, 1), day(2026, 6, 20)),
        );
        expect(previous.comparisonPoints.map((point) => point.amount), [
          0,
          300000,
          0,
          0,
          0,
          0,
        ]);

        await spend(70000, day(2025, 12, 5), food);
        final lastYear = await analytics.spendingTimeline(
          const AnalyticsFilter(
            comparisonPeriod: ComparisonPeriod.samePeriodLastYear,
          ),
        );
        expect(lastYear.comparisonPoints.last.amount, 70000);
        final summary = (await analytics.overview(
          const AnalyticsFilter(
            comparisonPeriod: ComparisonPeriod.samePeriodLastYear,
          ),
        )).summary;
        expect(summary.previousPeriodExpense, 70000);
      });

      test('filters by account, card and category', () async {
        final onCard = await analytics.overview(
          const AnalyticsFilter(accountIds: {'card'}),
        );
        expect(amounts(onCard.categoryBreakdown), {'fuel': 150000});
        final fromBank = await analytics.overview(
          const AnalyticsFilter(accountIds: {'bank'}),
        );
        expect(fromBank.summary.netExpense, 1010000);
        final fuel = await analytics.overview(
          const AnalyticsFilter(categoryIds: {'fuel'}),
        );
        expect(fuel.summary.netExpense, 150000);
        expect(fuel.summary.transactionCount, 1);
      });

      test('an interval of the chart can be inspected', () async {
        final inspection = await analytics.inspectPeriod(
          const AnalyticsFilter(),
          DateRange(day(2026, 12, 1), day(2026, 12, 20)),
        );
        expect(inspection.netExpense, 460000);
        expect(inspection.transactionCount, 2);
        expect(amounts(inspection.categoryBreakdown), {
          food: 310000,
          'fuel': 150000,
        });
        expect(
          inspection.contributions.map((slice) => slice.amount),
          [150000, 310000],
          reason: 'newest first',
        );
      });

      test('a rolling range moves on with the clock', () async {
        const filter = AnalyticsFilter(dateRangeType: DateRangeType.thisMonth);
        expect((await analytics.overview(filter)).summary.netExpense, 460000);
        h.clock.advance(const Duration(days: 20));
        final january = await analytics.overview(filter);
        expect(january.range, DateRange(day(2027, 1, 1), day(2027, 1, 9)));
        expect(january.summary.netExpense, 0);
        expect(january.summary.previousPeriodExpense, 0);
        expect(january.summary.percentageChange, isNull);
      });
    });

    group('categories', () {
      setUp(() async {
        for (final (month, dayOfMonth, amount) in [
          (9, 4, 100000),
          (10, 6, 150000),
          (10, 20, 50000),
          (11, 8, 300000),
          (12, 2, 120000),
        ]) {
          await spend(amount, day(2026, month, dayOfMonth), alcohol);
        }
        await spend(250000, day(2026, 11, 9), food);
        await spend(60000, day(2025, 12, 9), alcohol);
      });

      test('a category over several months', () async {
        final category = await analytics.categoryAnalytics(
          const AnalyticsFilter(),
          alcohol,
        );
        expect(category.categoryName, 'Alcohol');
        expect(category.summary.netExpense, 720000);
        expect(category.summary.transactionCount, 5);
        expect(category.summary.averageTransaction, 144000);
        expect(category.timeline.points.map((point) => point.amount), [
          0,
          0,
          100000,
          200000,
          300000,
          120000,
        ]);
        expect(category.timeline.highest!.periodStart, day(2026, 11, 1));
        expect(category.transactionsPerMonth, closeTo(5 / (5 + 20 / 31), 1e-9));
        expect(
          category.trendPerInterval,
          45714,
          reason: 'slope of the least-squares line through the six months',
        );
        expect(category.contributions, hasLength(5));
        expect(category.contributions.first.contribution.day, day(2026, 12, 2));
      });

      test('period comparisons use the same days of both periods', () async {
        final category = await analytics.categoryAnalytics(
          const AnalyticsFilter(),
          alcohol,
        );
        final byKind = {
          for (final comparison in category.periodComparisons)
            comparison.kind: comparison,
        };
        final month = byKind[PeriodComparisonKind.month]!;
        expect(month.current, DateRange(day(2026, 12, 1), day(2026, 12, 20)));
        expect(month.previous, DateRange(day(2026, 11, 1), day(2026, 11, 20)));
        expect(month.currentAmount, 120000);
        expect(month.previousAmount, 300000);
        expect(month.percentageChange, closeTo(-60, 1e-9));

        final year = byKind[PeriodComparisonKind.year]!;
        expect(year.previous, DateRange(day(2025, 1, 1), day(2025, 12, 20)));
        expect(year.currentAmount, 720000);
        expect(year.previousAmount, 60000);

        final selected = byKind[PeriodComparisonKind.selected]!;
        expect(selected.previous, DateRange(day(2026, 1, 1), day(2026, 6, 20)));
        expect(selected.previousAmount, 0);
        expect(selected.percentageChange, isNull);
      });

      test('several categories share the same intervals', () async {
        final comparison = await analytics.categoryComparison(
          const AnalyticsFilter(
            dateRangeType: DateRangeType.last3Months,
          ).copyWith(aggregationInterval: AggregationInterval.monthly),
          [food, alcohol],
        );
        expect(comparison.periods, hasLength(3));
        expect(comparison.series.map((series) => series.categoryId), [
          food,
          alcohol,
        ]);
        expect(comparison.series.last.points.map((point) => point.amount), [
          200000,
          300000,
          120000,
        ]);
        expect(comparison.series.first.points.map((point) => point.amount), [
          0,
          250000,
          0,
        ]);
        expect(comparison.ranked.first.categoryId, alcohol);
        expect(comparison.ranked.first.amount, 620000);

        final many = await analytics.categoryComparison(
          const AnalyticsFilter(),
          [for (final category in Categories.builtIn) category.id],
        );
        expect(many.series, hasLength(CategoryComparison.maxCategories));
      });

      test('a long list is condensed for a chart', () {
        final breakdown = [
          for (var i = 0; i < 10; i++)
            CategoryBreakdown(
              categoryId: 'c$i',
              categoryName: 'C$i',
              amount: (10 - i) * 100,
              percentage: (10 - i) * 100 / 5500 * 100,
              transactionCount: 1,
            ),
        ];
        final condensed = CategoryBreakdown.condensed(breakdown, limit: 4);
        expect(condensed, hasLength(4));
        expect(condensed.last.isRemainder, isTrue);
        expect(condensed.last.amount, 700 + 600 + 500 + 400 + 300 + 200 + 100);
        expect(
          condensed.fold(0.0, (sum, entry) => sum + entry.percentage),
          closeTo(100, 1e-9),
        );
      });
    });

    group('tags', () {
      setUp(() async {
        await seedTrip();
        await spend(40000, day(2026, 12, 15), food, tags: ['Office party']);
        await spend(900000, day(2025, 5, 2), travel, tags: ['Goa']);
      });

      test('every tag is listed with its figures in the range', () async {
        final tags = await analytics.tagSummaries(const AnalyticsFilter());
        expect(tags.map((tag) => tag.tagName), [
          'Europe 2027',
          'Office party',
          'Goa',
        ]);
        final trip = tags.first;
        expect(trip.totalExpense, 5800000);
        expect(trip.transactionCount, 3);
        expect(trip.topCategory!.categoryId, travel);
        expect(trip.startDate, day(2026, 10, 3));
        expect(trip.endDate, day(2026, 11, 2));
        expect(trip.outsideRange, 0);

        final goa = tags.last;
        expect(goa.totalExpense, 0, reason: 'outside the last six months');
        expect(goa.lifetimeExpense, 900000);
        expect(goa.outsideRange, 900000);
        expect(goa.lastActivity, day(2025, 5, 2));
      });

      test('tags can be sorted by amount, recency and name', () async {
        Future<List<String>> names(TagSort sort) async => [
          for (final tag in await analytics.tagSummaries(
            const AnalyticsFilter(dateRangeType: DateRangeType.allTime),
            sort: sort,
          ))
            tag.tagName,
        ];
        expect(await names(TagSort.expenditure), [
          'Europe 2027',
          'Goa',
          'Office party',
        ]);
        expect(await names(TagSort.recent), [
          'Office party',
          'Europe 2027',
          'Goa',
        ]);
        expect(await names(TagSort.name), [
          'Europe 2027',
          'Goa',
          'Office party',
        ]);
      });

      test('the timeline runs over the days the tag was used', () async {
        final tag = await analytics.tagAnalytics(
          const AnalyticsFilter(),
          europe,
        );
        final timeline = tag.spendingTimeline;
        expect(timeline.range, DateRange(day(2026, 10, 3), day(2026, 11, 2)));
        expect(timeline.interval, AggregationInterval.daily);
        expect(timeline.points, hasLength(31));
        expect(timeline.points.first.amount, 3500000);
        expect(tag.cumulativeTimeline.last.amount, 5800000);
        expect(tag.cumulativeTimeline[2].amount, 5500000);
        expect(tag.cumulativeTimeline.last.transactionCount, 3);

        final weekly = await analytics.tagAnalytics(
          const AnalyticsFilter(
            aggregationInterval: AggregationInterval.weekly,
          ),
          europe,
        );
        expect(weekly.spendingTimeline.points.map((point) => point.amount), [
          3500000,
          2000000,
          0,
          0,
          0,
          300000,
        ]);
        expect(tag.contributions.map((slice) => slice.contribution.day), [
          day(2026, 11, 2),
          day(2026, 10, 5),
          day(2026, 10, 3),
        ]);
      });

      test('the spelling used last names the tag', () async {
        await spend(1000, day(2026, 12, 18), food, tags: ['EUROPE 2027']);
        final tags = await analytics.tagSummaries(const AnalyticsFilter());
        expect(tags.first.tagName, 'EUROPE 2027');
        expect(tags.first.transactionCount, 4);
      });
    });

    test('a tagged trip does not make a category look like a trend', () async {
      final insights = InsightsService(
        aggregates: h.aggregates,
        salary: SalaryService(
          store: h.store,
          collections: h.collections,
          clock: h.clock,
          ids: h.ids,
        ),
        investments: h.investments,
        ingestion: h.ingestion,
        clock: h.clock,
        analytics: analytics,
      );
      for (final (month, amount) in [(9, 100000), (10, 100000), (11, 100000)]) {
        await spend(amount, day(2026, month, 5), food);
      }
      await spend(300000, day(2026, 10, 9), food, tags: ['Europe 2027']);
      await spend(900000, day(2026, 11, 9), food, tags: ['Europe 2027']);
      expect(
        (await insights.insights(
          'INR',
        )).where((insight) => insight.kind == InsightKind.categoryTrend),
        isEmpty,
      );

      await spend(50000, day(2026, 10, 12), food);
      await spend(150000, day(2026, 11, 12), food);
      expect(
        (await insights.insights('INR'))
            .where((insight) => insight.kind == InsightKind.categoryTrend)
            .single
            .evidence['third'],
        250000,
      );
    });
  });

  group('SavedViewService', () {
    late FakeFirebaseFirestore firestore;
    late AccountingHarness h;
    late SavedViewService views;

    SavedViewService serviceOn(AccountingHarness harness) => SavedViewService(
      store: harness.store,
      repository: SavedViewRepository(harness.store, harness.collections),
      clock: harness.clock,
      ids: harness.ids,
    );

    final alcohol = InsightsView(
      section: InsightsSection.categories,
      filter: const AnalyticsFilter(
        dateRangeType: DateRangeType.last12Months,
        transactionScope: TransactionScope.all,
        aggregationInterval: AggregationInterval.monthly,
        comparisonPeriod: ComparisonPeriod.samePeriodLastYear,
        categoryIds: {'food'},
        accountIds: {'card'},
        currencyCode: 'INR',
      ),
      selectedCategoryId: 'c-alcohol',
      comparedCategoryIds: const ['food', 'c-alcohol'],
      charts: {
        InsightChart.categoryTrend: const ChartConfiguration(
          type: ChartType.column,
          metric: ChartMetric.count,
          interval: AggregationInterval.quarterly,
          comparison: ComparisonPeriod.previousPeriod,
        ),
        InsightChart.tagTimeline: const ChartConfiguration(
          type: ChartType.line,
          cumulative: true,
        ),
      },
    );

    setUp(() async {
      firestore = FakeFirebaseFirestore();
      h = AccountingHarness(await openTestStore(firestore));
      views = serviceOn(h);
    });

    test('a saved view keeps filters, selection and chart settings', () async {
      final saved = await views.save('  Alcohol –  last 12 months ', alcohol);
      expect(saved.name, 'Alcohol – last 12 months');
      expect(saved.createdAt, h.clock.nowUtc());

      await h.store.flush();
      final reopened = serviceOn(
        AccountingHarness(await openTestStore(firestore)),
      );
      final restored = (await reopened.views()).single;
      expect(restored, saved);
      expect(restored.view, alcohol);
    });

    test(
      'a fixed range is restored as it was, a rolling one as a rule',
      () async {
        final fixed = InsightsView(
          filter: const AnalyticsFilter().withRange(
            DateRangeType.custom,
            start: day(2026, 1, 1),
            end: day(2026, 12, 31),
          ),
        );
        await views.save('Year 2026', fixed);
        await views.save('Rolling', alcohol);
        final restored = {
          for (final view in await views.views()) view.name: view,
        };
        expect(
          restored['Year 2026']!.view.filter.resolveRange(day(2030, 6, 1)),
          DateRange(day(2026, 1, 1), day(2026, 12, 31)),
        );
        expect(
          restored['Rolling']!.view.filter.resolveRange(day(2030, 6, 1)),
          DateRange(day(2029, 7, 1), day(2030, 6, 1)),
        );
      },
    );

    test('views are renamed, updated and deleted', () async {
      final saved = await views.save('Lifestyle', alcohol);
      h.clock.advance(const Duration(hours: 1));
      final renamed = await views.update(saved.id, name: 'Monthly lifestyle');
      expect(renamed.name, 'Monthly lifestyle');
      expect(renamed.view, alcohol);
      expect(renamed.createdAt, saved.createdAt);
      expect(renamed.updatedAt, h.clock.nowUtc());

      final updated = await views.update(saved.id, view: const InsightsView());
      expect(updated.name, 'Monthly lifestyle');
      expect(updated.view, const InsightsView());

      await views.delete(saved.id);
      expect(await views.views(), isEmpty);
      await expectLater(
        views.update(saved.id, name: 'Gone'),
        throwsA(isA<SavedViewException>()),
      );
    });

    test('names must be given and unique', () async {
      await views.save('Lifestyle', alcohol);
      final other = await views.save('Trips', alcohol);
      for (final name in ['', '   ', 'lifestyle', 'x' * 41]) {
        await expectLater(
          views.save(name, alcohol),
          throwsA(isA<SavedViewException>()),
          reason: name,
        );
      }
      await expectLater(
        views.update(other.id, name: 'LIFESTYLE'),
        throwsA(isA<SavedViewException>()),
      );
      expect((await views.update(other.id, name: 'trips')).name, 'trips');
      expect((await views.views()).map((view) => view.name), [
        'Lifestyle',
        'trips',
      ]);
    });
  });
}
