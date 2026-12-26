import 'dart:convert';

import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sparemint/features/accounts/domain/bank_account.dart';
import 'package:sparemint/features/events/domain/financial_aggregate.dart';
import 'package:sparemint/features/events/domain/financial_event_type.dart';
import 'package:sparemint/features/ingestion/application/ingestion_pipeline.dart';
import 'package:sparemint/features/ingestion/application/review_service.dart';
import 'package:sparemint/features/ingestion/data/statement_import_source.dart';
import 'package:sparemint/features/ingestion/domain/message_source.dart';
import 'package:sparemint/features/ingestion/domain/review_models.dart';
import 'package:sparemint/features/ingestion/domain/source_checkpoint.dart';

import '../support/test_store.dart';
import '../support/accounting_harness.dart';

void main() {
  late AccountingHarness h;
  late FakeSource sms;
  var sequence = 0;

  Future<IngestionOutcome> ingest(String body, {DateTime? at}) {
    final message = SourceMessage(
      nativeId: 'sms-${sequence++}',
      receivedAtUtc: at ?? h.clock.nowUtc(),
      body: body,
    );
    sms.mailbox.add(message);
    return h.pipeline.process(sms, message);
  }

  Future<PendingReviewItem> onlyPending() async =>
      (await h.review.inbox()).pending.single;

  /// Everything written to Firestore.
  Future<String> stored() async {
    await h.store.flush();
    return (h.store.firestore as FakeFirebaseFirestore).dump();
  }

  setUp(() async {
    h = AccountingHarness(await openTestStore());
    await h.seedInstruments();
    sms = FakeSource(
      'sms',
      cursorType: CursorType.timestampNativeId,
      sourceType: SourceType.sms,
    );
    h.sync.register(sms);
  });

  group('categorisation', () {
    test('without built-in counting a known merchant only waits', () async {
      h = AccountingHarness(await openTestStore(), countBuiltInRules: false);
      await h.seedInstruments();
      h.sync.register(sms);
      final first = await ingest(
        'Rs.450.00 spent on Axis Bank Card XX4321 at SWIGGY. Avl Lmt Rs.1',
      );
      expect(first, IngestionOutcome.queuedForReview);
      expect((await h.month()).metrics, isEmpty);
      final item = await onlyPending();
      expect(item.suggestedCategoryId, 'food');

      await h.review.resolve(
        item.id,
        const ReviewDecision(categoryId: 'food', rememberRule: true),
      );
      final second = await ingest(
        'Rs.200.00 spent on Axis Bank Card XX4321 at SWIGGY. Avl Lmt Rs.1',
      );
      expect(second, IngestionOutcome.applied, reason: 'the user decided');
    });

    test('a known merchant is counted without asking', () async {
      final outcome = await ingest(
        'Rs.450.00 spent on Axis Bank Card XX4321 at SWIGGY. Avl Lmt Rs.1',
      );
      expect(outcome, IngestionOutcome.applied);
      final month = await h.month();
      expect(month.expense, 45000);
      expect(month.dimension(Metrics.expenseCategoryPrefix), {'food': 45000});
      expect(month.dimension(Metrics.expenseMerchantPrefix), {'swiggy': 45000});
      final inbox = await h.review.inbox();
      expect(inbox.pending, isEmpty);
      expect(inbox.recent.single.autoApplied, isTrue);
    });

    test('an unknown merchant waits, uncounted, and teaches a rule', () async {
      const first = 'Rs.800.00 spent on Axis Bank Card XX4321 at GREEN LEAF.';
      expect(await ingest(first), IngestionOutcome.queuedForReview);
      expect((await h.month()).metrics, isEmpty, reason: 'nothing counted yet');

      final item = await onlyPending();
      expect(item.suggestedType, FinancialEventType.creditCardPurchase);
      expect(item.suggestedCategoryId, isNull);
      expect(item.merchantName, 'Green Leaf');
      expect(item.paymentSource, 'Axis Ace ••4321');
      expect(item.amountMinor, 80000);

      await expectLater(
        h.review.resolve(item.id, const ReviewDecision()),
        throwsA(isA<ReviewException>()),
        reason: 'the category is what counts it',
      );
      await h.review.resolve(
        item.id,
        const ReviewDecision(categoryId: 'groceries', rememberRule: true),
      );
      expect((await h.review.inbox()).pending, isEmpty);
      expect((await h.month()).dimension(Metrics.expenseCategoryPrefix), {
        'groceries': 80000,
      });

      final second = await ingest(
        'Rs.120.00 spent on Axis Bank Card XX4321 at GREEN LEAF.',
        at: h.clock.nowUtc().add(const Duration(days: 1)),
      );
      expect(second, IngestionOutcome.applied, reason: 'the rule now decides');
      expect((await h.month()).dimension(Metrics.expenseCategoryPrefix), {
        'groceries': 92000,
      });
    });

    test('an expense can be split between categories', () async {
      await ingest('Rs.800.00 spent on Axis Bank Card XX4321 at GREEN LEAF.');
      final item = await onlyPending();

      await expectLater(
        h.review.resolve(
          item.id,
          const ReviewDecision(
            categorySplits: {'groceries': 500, 'health': 500},
          ),
        ),
        throwsA(isA<ReviewException>()),
      );

      await h.review.resolve(
        item.id,
        const ReviewDecision(
          categorySplits: {'groceries': 50000, 'health': 30000},
        ),
      );
      var month = await h.month();
      expect(month.expense, 80000);
      expect(month.dimension(Metrics.expenseCategoryPrefix), {
        'groceries': 50000,
        'health': 30000,
      });
      expect((await h.review.inbox()).recent.single.splits.length, 2);

      await h.review.recategorize(item.id, 'food');
      month = await h.month();
      expect(month.expense, 80000);
      expect(month.dimension(Metrics.expenseCategoryPrefix), {'food': 80000});
    });

    test('a recent categorisation can be corrected or taken out', () async {
      await ingest('Rs.450.00 spent on Axis Bank Card XX4321 at SWIGGY.');
      final recent = (await h.review.inbox()).recent.single;
      await h.review.recategorize(recent.id, 'groceries');

      final month = await h.month();
      expect(month.expense, 45000);
      expect(month.dimension(Metrics.expenseCategoryPrefix), {
        'groceries': 45000,
      });
      expect((await h.review.inbox()).recent.single.categoryId, 'groceries');

      await h.review.remove(recent.id);
      expect((await h.month()).metrics, isEmpty);
      expect((await h.review.inbox()).recent, isEmpty);
      expect(
        await h.pipeline.process(sms, sms.mailbox.last),
        IngestionOutcome.duplicate,
        reason: 'what was taken out is not imported again',
      );
      await expectLater(
        h.review.remove(recent.id),
        throwsA(isA<ReviewException>()),
      );
    });

    test('a refund linked to purchases cancels them out by category', () async {
      await ingest('Rs.450.00 spent on Axis Bank Card XX4321 at SWIGGY.');
      await ingest('Rs.350.00 spent on Axis Bank Card XX4321 at SWIGGY.');
      await ingest(
        'Refund of Rs.800.00 from AMAZON has been credited to your Credit '
        'Card XX4321.',
      );
      final inbox = await h.review.inbox();
      final purchases = inbox.recent
          .where((activity) => activity.eventType.isSpending)
          .toList();
      final refund = inbox.recent.firstWhere(
        (activity) => activity.eventType.isRefund,
      );
      expect(purchases, hasLength(2));

      await expectLater(
        h.review.linkRefund(refund.id, {purchases.first.id}),
        throwsA(isA<ReviewException>()),
      );
      await h.review.linkRefund(refund.id, {for (final p in purchases) p.id});

      final month = await h.month();
      expect(month.expense, 0);
      expect(
        month
            .dimension(Metrics.expenseCategoryPrefix)
            .values
            .where((v) => v != 0),
        isEmpty,
      );
    });
  });

  group('what is not spending leaves no trace', () {
    setUp(
      () => ingest('Rs.25,000.00 spent on Axis Bank Card XX4321 at AMAZON.'),
    );

    Future<void> expectUntouched(String body) async {
      final before = await h.month();
      expect(await ingest(body), IngestionOutcome.notSpending, reason: body);
      expect((await h.month()).metrics, before.metrics, reason: body);
      expect(await h.indexEntries(), hasLength(1), reason: body);
      expect((await h.review.inbox()).pending, isEmpty, reason: body);
    }

    test('paying a card bill does not count its purchases again', () async {
      await expectUntouched(
        'Rs.25,000.00 debited from A/c XX1234 towards AXIS BANK CREDIT CARD '
        'XX4321 bill payment. Ref 998877.',
      );
      await expectUntouched(
        'Payment of Rs.25,000.00 received towards your Axis Bank Credit '
        'Card XX4321. Thank you.',
      );
      await expectUntouched(
        'Rs.25,000.00 debited from A/c XX1234 towards CREDIT CARD bill '
        'payment via BillDesk.',
      );
      expect((await h.month()).expense, 2500000, reason: 'only the purchase');
    });

    test('a statement notice states what is due and is not recorded', () async {
      await expectUntouched(
        'Your Axis Bank Credit Card XX4321 statement is generated. Total '
        'amount due: Rs.25,000.00. Minimum amount due: Rs.1,250.00. Due '
        'date: 30-12-2026.',
      );
      expect(await stored(), isNot(contains('statement')));
    });

    test('a transfer between own accounts is not spending', () async {
      await expectUntouched(
        'Rs.15,000.00 debited from A/c XX1234 and credited to A/c XX5678 '
        '(IMPS Ref 634511112222).',
      );
      await expectUntouched('Rs.15,000.00 credited to A/c XX5678 by NEFT.');
    });

    test('money received and investing are not spending', () async {
      await expectUntouched(
        'INR 90,000.00 credited to your A/c XX1234 towards SALARY DEC from '
        'ACME CORP.',
      );
      await expectUntouched(
        'Rs.1,250.00 credited to A/c XX1234 - DIVIDEND TCS LTD (ACH).',
      );
      await expectUntouched(
        'Rs.3,000.00 credited to A/c XX1234 by VPA someone@upi.',
      );
      await expectUntouched(
        'Rs.10000.00 debited from A/c XX1234 towards SIP - NIFTY INDEX FUND '
        'MF via NACH.',
      );
    });
  });

  group('the inbox is optional', () {
    const toPriya =
        'Rs.900.00 debited from A/c XX1234 to VPA priya.s@upi (UPI Ref No '
        '634511110001).';

    test('what waits is not counted and is listed newest first', () async {
      await ingest(toPriya, at: DateTime.utc(2026, 12, 18, 9));
      await ingest(
        'Rs.800.00 spent on Axis Bank Card XX4321 at GREEN LEAF.',
        at: DateTime.utc(2026, 12, 19, 9),
      );
      expect((await h.month()).metrics, isEmpty);
      final inbox = await h.review.inbox();
      expect(inbox.openCount, 2);
      expect(inbox.pending.map((item) => item.merchantName), [
        'Green Leaf',
        'Priya S',
      ]);
    });

    test('a skipped item is not counted and not imported again', () async {
      await ingest(toPriya);
      await h.review.dismiss((await onlyPending()).id);
      expect((await h.review.inbox()).pending, isEmpty);
      expect(
        await h.pipeline.process(sms, sms.mailbox.last),
        IngestionOutcome.duplicate,
      );
      expect((await h.month()).metrics, isEmpty);
    });

    test('everything that waits can be skipped at once', () async {
      await ingest(toPriya);
      await ingest('Rs.800.00 spent on Axis Bank Card XX4321 at GREEN LEAF.');
      await ingest('Rs.450.00 spent on Axis Bank Card XX4321 at SWIGGY.');

      expect(await h.review.dismissAll(), 2);
      final inbox = await h.review.inbox();
      expect(inbox.pending, isEmpty);
      expect(inbox.recent, hasLength(1), reason: 'what was counted stays');
      expect((await h.month()).expense, 45000);
    });

    test('a payee can be skipped for good', () async {
      await ingest(toPriya);
      await ingest(
        'Rs.1,200.00 debited from A/c XX1234 to VPA priya.s@upi (UPI Ref No '
        '634511110002).',
      );
      await ingest('Rs.800.00 spent on Axis Bank Card XX4321 at GREEN LEAF.');
      final item = (await h.review.inbox()).pending.firstWhere(
        (item) => item.merchantName == 'Priya S',
      );

      await h.review.alwaysSkip(item.merchantKey!);

      expect((await onlyPending()).merchantName, 'Green Leaf');
      expect((await h.ingestion.ruleBook()).rules.single.skip, isTrue);
      expect(
        await ingest(
          'Rs.700.00 debited from A/c XX1234 to VPA priya.s@upi (UPI Ref No '
          '634511110003).',
        ),
        IngestionOutcome.notSpending,
      );
      expect((await h.month()).metrics, isEmpty);
    });

    test('withdrawn cash is counted only when the user says so', () async {
      expect(
        await ingest('Rs.5000 withdrawn at ATM from A/c XX1234. Avl Bal Rs.1'),
        IngestionOutcome.queuedForReview,
      );
      final item = await onlyPending();
      expect(item.merchantName, 'Cash withdrawal');
      expect(item.suggestedCategoryId, 'cash');
      expect(item.merchantKey, isNull, reason: 'no rule is learned from it');
      expect((await h.month()).metrics, isEmpty);

      await h.review.resolve(
        item.id,
        ReviewDecision(
          categoryId: item.suggestedCategoryId,
          rememberRule: true,
        ),
      );
      final month = await h.month();
      expect(month.expense, 500000);
      expect(month.dimension(Metrics.expenseCategoryPrefix), {'cash': 500000});
      expect((await h.ingestion.ruleBook()).rules, isEmpty);
    });

    test('a rule the user set for a payee outranks the built-in one', () async {
      await ingest('Rs.450.00 spent on Axis Bank Card XX4321 at SWIGGY.');
      final swiggy = (await h.review.inbox()).recent.single;
      await h.review.recategorize(swiggy.id, 'groceries', rememberRule: true);
      expect(
        await ingest(
          'Rs.300.00 spent on Axis Bank Card XX4321 at SWIGGY.',
          at: h.clock.nowUtc().add(const Duration(hours: 1)),
        ),
        IngestionOutcome.applied,
      );
      expect((await h.month()).dimension(Metrics.expenseCategoryPrefix), {
        'groceries': 75000,
      });
    });
  });

  group('re-checking what waits', () {
    BankAccount federal() => BankAccount(
      id: 'federal',
      name: 'Federal Savings',
      institution: 'FEDERAL',
      last4: '0581',
      currency: 'INR',
      createdAt: DateTime.utc(2026),
    );

    test('a waiting item is refreshed but never counted by itself', () async {
      expect(
        await ingest(
          'Rs.450.00 debited from A/c XX0581 at SWIGGY. Avl Bal Rs.1',
          at: h.clock.nowUtc().subtract(const Duration(days: 1)),
        ),
        IngestionOutcome.queuedForReview,
        reason: 'the account is not one of the user\'s yet',
      );
      final before = await onlyPending();
      expect(before.paymentSource, 'Account ••0581');
      expect(before.suggestedCategoryId, 'food');

      await h.accounts.saveAccount(federal());
      final result = await h.review.recheckPending();

      expect(result.resolved, 0);
      final inbox = await h.review.inbox();
      expect(inbox.pending.single.accountId, 'federal');
      expect(inbox.pending.single.suggestedCategoryId, 'food');
      expect(inbox.recent, isEmpty);
      expect((await h.month()).expense, 0);
    });

    test('items that still need a category are refreshed', () async {
      await ingest('Rs.800.00 debited from A/c XX0581 at GREEN LEAF.');
      final before = await onlyPending();

      await h.accounts.saveAccount(federal());
      final result = await h.review.recheckPending();

      expect(result.resolved, 0);
      expect(result.refreshed, 1);
      final after = await onlyPending();
      expect(after.id, before.id);
      expect(after.accountId, 'federal');
      expect(after.paymentSource, 'Federal Savings ••0581');
      expect(after.createdAt, before.createdAt);
    });

    test('an item that turns out not to be spending is dropped', () async {
      await ingest(
        'Rs.15,000.00 debited from A/c XX1234 and credited to A/c XX0581 '
        '(IMPS Ref 634511112222).',
      );
      expect((await h.review.inbox()).pending, hasLength(1));

      await h.accounts.saveAccount(federal());
      final result = await h.review.recheckPending();

      expect(result.resolved, 1);
      expect((await h.review.inbox()).pending, isEmpty);
      expect((await h.month()).metrics, isEmpty);
    });

    test(
      'items of earlier versions that are not spending are dropped',
      () async {
        await h.store.runTransaction((tx) async {
          tx.set(h.collections.pendingReviews, 'old', {
            'id': 'old',
            'amountMinor': 300000,
            'currency': 'INR',
            'occurredAt': '2026-12-10T10:00:00.000Z',
            'suggestedType': 'otherIncome',
            'confidence': 0.5,
            'reason': 'newEvent',
            'sourceReference': 'sms',
            'paymentSource': 'HDFC Savings ••1234',
            'createdAt': '2026-12-10T10:00:00.000Z',
            'outflow': false,
          });
        });
        expect((await h.review.inbox()).pending, isEmpty);

        await h.review.recheckPending();
        expect(await h.store.list(h.collections.pendingReviews), isEmpty);
      },
    );

    test('messages that were never imported stay out', () async {
      sms.deliver(
        'sms-unseen',
        'Rs.450.00 spent on Axis Bank Card XX4321 at SWIGGY.',
        h.clock.nowUtc(),
      );
      await ingest('Rs.800.00 debited from A/c XX0581 at GREEN LEAF.');
      await h.review.recheckPending();
      expect(await h.indexEntries(), hasLength(1));
      expect((await h.month()).expense, 0);
    });
  });

  group('privacy', () {
    test('OTP messages leave no trace', () async {
      final outcome = await ingest(
        '482913 is your OTP for txn of INR 1,499.00 at AMAZON on card XX4321.',
      );
      expect(outcome, IngestionOutcome.excludedOtp);
      expect(await h.indexEntries(), isEmpty);
      expect(await stored(), isNot(contains('482913')));
    });

    test('message bodies and references are never persisted', () async {
      await ingest(
        'Rs.250.00 debited from A/c XX1234 to VPA greenleaf@icici (UPI Ref '
        'No 634512345678). Not you? Call 18002586161',
      );
      final persisted = await stored();
      for (final secret in [
        'Not you?',
        '18002586161',
        '634512345678',
        'greenleaf@icici',
      ]) {
        expect(persisted.contains(secret), isFalse, reason: secret);
      }
      final pending = jsonEncode((await onlyPending()).toJson());
      expect(pending, contains('Greenleaf'));
    });

    test('a message that cannot be read is not kept in any form', () async {
      const body = 'Your A/c XX1234 has been debited. Contact your branch.';
      expect(await ingest(body), IngestionOutcome.failed);
      expect(await h.indexEntries(), isEmpty);
      expect((await h.review.inbox()).pending, isEmpty);
      expect(await stored(), isNot(contains('Contact your branch')));
      expect(
        await h.pipeline.process(sms, sms.mailbox.last),
        IngestionOutcome.failed,
        reason: 'nothing remembers it either',
      );
    });
  });

  group('classification evidence', () {
    const foreign =
        'CHF 27.60 spent using Axis Bank Card XX4321 on 18-Dec-26 on SNL LAKE '
        'LUGANO. Avl Limit: INR 5,31,767.04.';

    test('a foreign amount is neither converted nor taken as rupees', () async {
      expect(await ingest(foreign), IngestionOutcome.queuedForReview);
      final item = await onlyPending();
      expect((item.amountMinor, item.currency), (2760, 'CHF'));
      expect(item.settlementCurrency, 'INR');
      expect(item.creditCardId, 'card');
      expect(item.explanation, contains('nothing is converted'));

      await expectLater(
        h.review.resolve(item.id, const ReviewDecision(categoryId: 'food')),
        throwsA(isA<ReviewException>()),
        reason: 'the debited amount has to be entered',
      );

      await h.review.resolve(
        item.id,
        const ReviewDecision(categoryId: 'food', amountMinor: 265075),
      );
      expect((await h.month()).expense, 265075);
      expect(await h.aggregates.currencies(), {'INR'});
      expect((await h.review.inbox()).recent.single.currency, 'INR');
    });

    test('a negative amount records the opposite direction', () async {
      await ingest(foreign);
      await h.review.resolve(
        (await onlyPending()).id,
        const ReviewDecision(categoryId: 'food', amountMinor: -265075),
      );
      final month = await h.month();
      expect(month.expense, -265075);
      expect(
        (await h.review.inbox()).recent.single.eventType,
        FinancialEventType.creditCardRefund,
      );
    });

    test('a card of unknown kind waits, with the category as a hint', () async {
      expect(
        await ingest('Rs.500.00 spent on Kotak Bank Card 9911 at SWIGGY.'),
        IngestionOutcome.queuedForReview,
        reason: 'a known merchant does not settle the instrument',
      );
      final item = await onlyPending();
      expect(item.suggestedCategoryId, 'food');
      expect(item.eitherSide, isTrue);
      expect(item.alternativeType, FinancialEventType.bankDebit);
      expect(item.explanation, contains('credit card or a debit card'));
      expect((await h.month()).expense, 0);

      await expectLater(
        h.review.resolve(
          item.id,
          ReviewDecision(categoryId: item.suggestedCategoryId),
        ),
        throwsA(isA<ReviewException>()),
        reason: 'the instrument interpretation is required',
      );
      await h.review.resolve(
        item.id,
        ReviewDecision(
          eventType: FinancialEventType.bankDebit,
          categoryId: item.suggestedCategoryId,
          accountId: 'bank',
        ),
      );
      expect((await h.month()).expense, 50000);
      final counted = (await h.indexEntries()).single;
      expect(counted.eventType, FinancialEventType.bankDebit);
      expect(counted.accountId, 'bank');
      expect(counted.creditCardId, isNull);
    });

    test('an unclear card credit is not counted as a refund', () async {
      expect(
        await ingest(
          'Rs.500.00 credited to your Axis Bank Credit Card XX4321.',
        ),
        IngestionOutcome.queuedForReview,
      );
      final item = await onlyPending();
      expect(item.outflow, isFalse);
      expect(item.suggestedType, FinancialEventType.creditCardRefund);
      expect(item.alternativeIsNotSpending, isTrue);
      expect(item.needsInterpretation, isTrue);
      expect(item.explanation, contains('without refund or payment wording'));
      expect((await h.month()).metrics, isEmpty);
    });

    test(
      'amount, date and payee can be corrected while categorising',
      () async {
        await ingest('Rs.800.00 spent on Axis Bank Card XX4321 at GREEN LEAF.');
        await h.review.resolve(
          (await onlyPending()).id,
          ReviewDecision(
            categoryId: 'groceries',
            amountMinor: 75000,
            occurredAt: DateTime.utc(2026, 11, 30, 12),
            merchantName: 'Blue Leaf',
          ),
        );
        expect((await h.month()).expense, 0);
        final november = await h.month('2026-11');
        expect(november.expense, 75000);
        expect(november.dimension(Metrics.expenseMerchantPrefix), {
          'm-blueleaf': 75000,
        });
      },
    );

    test('three shown digits match only with the right institution', () async {
      await h.accounts.saveAccount(
        BankAccount(
          id: 'icici',
          name: 'Second Savings',
          institution: 'ICICI Bank Limited',
          institutionCode: 'icic',
          last4: '0581',
          currency: 'INR',
          createdAt: DateTime.utc(2026, 1, 3),
        ),
      );
      await ingest(
        'ICICI Bank Acct XX581 debited for Rs 116.00 on 19-Dec-26; G '
        'KARUNAKAR RED credited. UPI:184616575270.',
      );
      await ingest('Rs 90.00 debited from Acct XX581 to VPA a@upi -HDFC Bank');
      final pending = (await h.review.inbox()).pending;
      expect(pending.map((item) => item.accountId).toSet(), {'icici', null});
      expect(pending.every((item) => item.outflow), isTrue);
    });
  });

  group('statement import', () {
    StatementImportSource statement(String rows) => StatementImportSource(
      providerAccountId: 'card',
      last4: '4321',
      isCreditCard: true,
      importedAtUtc: h.clock.nowUtc(),
      csv: 'Date,Description,Amount,Type\n$rows',
    );

    test(
      'rows already reported by SMS are merged, new rows are processed',
      () async {
        await ingest(
          'Rs.450.00 spent on Axis Bank Card XX4321 at SWIGGY.',
          at: DateTime.utc(2026, 12, 19, 14),
        );
        final report = await h.sync.sync(
          statement(
            '19/12/2026,SWIGGY BANGALORE,450.00,DR\n'
            '19/12/2026,GREEN LEAF STORES,800.00,DR\n'
            '18/12/2026,PAYMENT RECEIVED - THANK YOU,"2,000.00",CR\n'
            'not a date,BROKEN ROW,,\n',
          ),
        );
        expect(report.count(IngestionOutcome.mergedAcrossSources), 1);
        expect(report.queuedForReview, 1);
        expect(report.notSpending, 1, reason: 'the bill payment');
        expect(report.failed, 1);
        expect(report.applied, 0);
        expect(
          report.summary,
          '1 to categorise, 1 not spending, 1 already known, 1 could not be '
          'read',
        );
        expect((await h.month()).expense, 45000);
      },
    );

    test('an overlapping statement only adds its new rows', () async {
      await h.sync.sync(statement('19/12/2026,SWIGGY BANGALORE,450.00,DR\n'));
      final report = await h.sync.sync(
        statement(
          '19/12/2026,SWIGGY BANGALORE,450.00,DR\n'
          '20/12/2026,ZOMATO ONLINE,300.00,DR\n',
        ),
      );
      expect(report.count(IngestionOutcome.duplicate), 1);
      expect(report.applied, 1);
      expect((await h.month()).expense, 75000);
    });
  });

  test(
    'the recent activity cache is capped and keeps the newest entry',
    () async {
      // The fixed clock gives every entry the same processing time.
      const total = RecentActivity.capacity + 5;
      for (var i = 0; i < total; i++) {
        await h.review.recordManual(
          amountMinor: 100 + i,
          currency: 'INR',
          merchantName: 'Shop $i',
        );
      }
      final recent = (await h.review.inbox()).recent;
      expect(recent, hasLength(RecentActivity.capacity));
      expect(recent.any((item) => item.title == 'Shop ${total - 1}'), isTrue);
      expect(
        (await h.month()).expense,
        List.generate(total, (i) => 100 + i).reduce((a, b) => a + b),
        reason: 'totals never depend on the cache',
      );
    },
  );

  test('an expense added by hand is counted and shown as recent', () async {
    await h.review.recordManual(
      amountMinor: 15000,
      currency: 'INR',
      categoryId: 'food',
      merchantName: 'Tea stall',
      creditCardId: 'card',
    );
    final month = await h.month();
    expect(month.expense, 15000);
    expect(month.dimension(Metrics.expenseMerchantPrefix), {
      'm-teastall': 15000,
    });
    final recent = (await h.review.inbox()).recent.single;
    expect(recent.title, 'Tea stall');
    expect(recent.eventType, FinancialEventType.creditCardPurchase);
    expect((await h.ingestion.merchantNames())['m-teastall'], 'Tea Stall');
  });
}
