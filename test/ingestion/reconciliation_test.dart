import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:sparemint/features/accounts/domain/bank_account.dart';
import 'package:sparemint/features/events/domain/financial_aggregate.dart';
import 'package:sparemint/features/events/domain/financial_event_type.dart';
import 'package:sparemint/features/goals/domain/financial_goal.dart';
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
    test('a known merchant is applied without review', () async {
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

    test('an expense can be split between categories', () async {
      await ingest('Rs.800.00 spent on Axis Bank Card XX4321 at GREEN LEAF.');
      final item = await onlyPending();

      await expectLater(
        h.review.resolve(
          item.id,
          const ReviewDecision(
            eventType: FinancialEventType.creditCardPurchase,
            categorySplits: {'groceries': 500, 'health': 500},
          ),
        ),
        throwsA(isA<ReviewException>()),
      );

      await h.review.resolve(
        item.id,
        const ReviewDecision(
          eventType: FinancialEventType.creditCardPurchase,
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

    test('an unknown merchant waits for review and teaches a rule', () async {
      const first = 'Rs.800.00 spent on Axis Bank Card XX4321 at GREEN LEAF.';
      expect(await ingest(first), IngestionOutcome.queuedForReview);
      expect((await h.month()).expense, 0, reason: 'nothing applied yet');

      final item = await onlyPending();
      expect(item.reason, ReviewReason.needsCategory);
      expect(item.merchantName, 'Green Leaf');
      expect(item.paymentSource, 'Axis Ace ••4321');
      expect(item.amountMinor, 80000);

      await h.review.resolve(
        item.id,
        const ReviewDecision(
          eventType: FinancialEventType.creditCardPurchase,
          categoryId: 'groceries',
          rememberRule: true,
        ),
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

    test('a recent categorisation can be corrected', () async {
      await ingest('Rs.450.00 spent on Axis Bank Card XX4321 at SWIGGY.');
      final recent = (await h.review.inbox()).recent.single;
      await h.review.recategorize(recent.id, 'groceries');

      final month = await h.month();
      expect(month.expense, 45000);
      expect(month.dimension(Metrics.expenseCategoryPrefix), {
        'groceries': 45000,
      });
      expect((await h.review.inbox()).recent.single.categoryId, 'groceries');
    });
  });

  group('credit card reconciliation', () {
    setUp(
      () => ingest('Rs.25,000.00 spent on Axis Bank Card XX4321 at AMAZON.'),
    );

    test(
      'a bank debit naming the card is a settlement, not spending',
      () async {
        final outcome = await ingest(
          'Rs.25,000.00 debited from A/c XX1234 towards AXIS BANK CREDIT CARD '
          'XX4321 bill payment. Ref 998877.',
        );
        expect(outcome, IngestionOutcome.applied);
        final month = await h.month();
        expect(month.expense, 2500000, reason: 'only the purchase');
        expect(month.metric(Metrics.cardPaymentTotal), 2500000);
        expect(await h.outstanding(), 0);
        expect(await h.balance('bank'), 10000000 - 2500000);

        final confirmation = await ingest(
          'Payment of Rs.25,000.00 received towards your Axis Bank Credit '
          'Card XX4321. Thank you.',
          at: h.clock.nowUtc().add(const Duration(hours: 6)),
        );
        expect(confirmation, IngestionOutcome.applied);
        expect(await h.outstanding(), 0, reason: 'liability reduced once');
        expect((await h.month()).metric(Metrics.cardPaymentTotal), 2500000);
      },
    );

    test('an unidentified card payment is never classified silently', () async {
      final outcome = await ingest(
        'Rs.25,000.00 debited from A/c XX1234 towards CREDIT CARD bill '
        'payment via BillDesk.',
      );
      expect(outcome, IngestionOutcome.queuedForReview);
      final item = await onlyPending();
      expect(item.reason, ReviewReason.possibleCardPayment);
      expect(item.suggestedType, FinancialEventType.creditCardBillPayment);
      expect(await h.outstanding(), 2500000);
      expect(await h.balance('bank'), 10000000);

      await h.review.resolve(
        item.id,
        const ReviewDecision(
          eventType: FinancialEventType.creditCardBillPayment,
          creditCardId: 'card',
        ),
      );
      expect(await h.outstanding(), 0);
      expect((await h.month()).expense, 2500000);
    });

    test('issuer wording plus the statement amount is applied', () async {
      expect(
        await ingest(
          'Your Axis Bank Credit Card XX4321 statement is generated. Total '
          'amount due: Rs.25,000.00. Minimum amount due: Rs.1,250.00. Due '
          'date: 30-12-2026.',
        ),
        IngestionOutcome.statementRecorded,
      );
      final outcome = await ingest(
        'Rs.25,000.00 debited from A/c XX1234 towards AXIS CREDIT CARD bill '
        'payment.',
      );
      expect(outcome, IngestionOutcome.applied);
      final statement = (await h.accounts.statements()).single;
      expect(statement.isSettled, isTrue);
      expect(await h.outstanding(), 0);
    });

    test(
      'a debit that merely equals the statement amount asks first',
      () async {
        await ingest(
          'Your Axis Bank Credit Card XX4321 statement is generated. Total '
          'amount due: Rs.25,000.00. Due date: 30-12-2026.',
        );
        final outcome = await ingest(
          'Rs.25,000.00 debited from A/c XX1234 to VPA someone@upi.',
        );
        expect(outcome, IngestionOutcome.queuedForReview);
        final item = await onlyPending();
        expect(item.reason, ReviewReason.possibleCardPayment);
        expect(item.suggestedCreditCardId, 'card');
        expect(await h.outstanding(), 2500000);
      },
    );

    test('a refund lowers spending and the liability', () async {
      final outcome = await ingest(
        'Refund of Rs.5,000.00 from AMAZON has been credited to your Credit '
        'Card XX4321.',
      );
      expect(outcome, IngestionOutcome.applied);
      final month = await h.month();
      expect(month.expense, 2000000);
      expect(month.income, 0);
      expect(await h.outstanding(), 2000000);
    });
  });

  group('bank reconciliation', () {
    test('a transfer to an own account is one movement', () async {
      final debit = await ingest(
        'Rs.15,000.00 debited from A/c XX1234 and credited to A/c XX5678 '
        '(IMPS Ref 634511112222).',
      );
      expect(debit, IngestionOutcome.applied);
      final credit = await ingest(
        'Rs.15,000.00 credited to A/c XX5678 by NEFT.',
        at: h.clock.nowUtc().add(const Duration(minutes: 20)),
      );
      expect(credit, IngestionOutcome.mergedAcrossSources);

      final month = await h.month();
      expect(month.expense, 0);
      expect(month.income, 0);
      expect(month.metric(Metrics.transferInternal), 1500000);
      expect(await h.balance('bank'), 10000000 - 1500000);
      expect(await h.balance('bank2'), 5000000 + 1500000);
    });

    test('two unexplained legs are paired only after confirmation', () async {
      await ingest('Rs.7,000.00 debited from A/c XX1234 to VPA me.self@upi.');
      await ingest(
        'Rs.7,000.00 credited to A/c XX5678 by a/c linked to VPA me@upi.',
        at: h.clock.nowUtc().add(const Duration(minutes: 30)),
      );
      final pending = (await h.review.inbox()).pending;
      expect(pending, hasLength(2));
      final credit = pending.firstWhere(
        (item) => item.reason == ReviewReason.ambiguousTransfer,
      );
      expect(credit.counterpartFingerprint, isNotNull);
      expect((await h.month()).expense, 0);

      await h.review.resolve(
        credit.id,
        const ReviewDecision(eventType: FinancialEventType.internalTransfer),
      );
      expect((await h.review.inbox()).pending, isEmpty);
      final month = await h.month();
      expect(month.expense, 0);
      expect(month.income, 0);
      expect(await h.balance('bank'), 10000000 - 700000);
      expect(await h.balance('bank2'), 5000000 + 700000);
    });

    test(
      'a cash withdrawal becomes spending only when the user says so',
      () async {
        await ingest('Rs.5000 withdrawn at ATM from A/c XX1234. Avl Bal Rs.1');
        expect((await h.month()).expense, 0);
        expect(await h.balance(BankAccount.cashWalletId), 500000);

        final withdrawal = (await h.review.inbox()).recent.single;
        await h.review.countCashWithdrawalAsSpending(withdrawal.id);

        final month = await h.month();
        expect(month.expense, 500000);
        expect(month.dimension(Metrics.expenseCategoryPrefix), {
          'cash': 500000,
        });
        expect(month.metric(Metrics.cashWithdrawal), 0);
        expect(await h.balance(BankAccount.cashWalletId), 0);
        expect(await h.balance('bank'), 10000000 - 500000);
        await expectLater(
          h.review.countCashWithdrawalAsSpending(withdrawal.id),
          throwsA(isA<ReviewException>()),
          reason: 'it is spending now, not a withdrawal',
        );
      },
    );

    test('cash withdrawal, salary and dividend are applied by rule', () async {
      expect(
        await ingest('Rs.5000 withdrawn at ATM from A/c XX1234. Avl Bal Rs.1'),
        IngestionOutcome.applied,
      );
      expect(
        await ingest(
          'INR 90,000.00 credited to your A/c XX1234 towards SALARY DEC '
          'from ACME CORP.',
        ),
        IngestionOutcome.applied,
      );
      expect(
        await ingest(
          'Rs.1,250.00 credited to A/c XX1234 - DIVIDEND TCS LTD (ACH).',
        ),
        IngestionOutcome.applied,
      );
      final month = await h.month();
      expect(month.expense, 0);
      expect(month.metric(Metrics.cashWithdrawal), 500000);
      expect(month.dimension(Metrics.incomeTypePrefix), {
        'salary': 9000000,
        'dividend': 125000,
      });
      expect(await h.balance(BankAccount.cashWalletId), 500000);
      expect(await h.balance('bank'), 10000000 - 500000 + 9000000 + 125000);
    });

    test('an unexplained credit is classified by the user', () async {
      await ingest('Rs.3,000.00 credited to A/c XX1234 by VPA someone@upi.');
      final item = await onlyPending();
      expect(item.reason, ReviewReason.newEvent);
      await h.review.resolve(
        item.id,
        const ReviewDecision(eventType: FinancialEventType.otherIncome),
      );
      expect((await h.month()).income, 300000);

      await ingest('Rs.900.00 debited from A/c XX1234 to VPA shop@upi.');
      await expectLater(
        h.review.resolve(
          (await onlyPending()).id,
          const ReviewDecision(eventType: FinancialEventType.salary),
        ),
        throwsA(isA<ReviewException>()),
        reason: 'a debit cannot be income',
      );
    });

    test('a reviewed debit can fund a goal without being spending', () async {
      final goal = await h.goals.createGoal(
        name: 'Laptop',
        category: GoalCategory.gadget,
        targetMinor: 10000000,
        currency: 'INR',
      );
      await ingest('Rs.10,000.00 debited from A/c XX1234 to VPA rd.pot@upi.');
      await h.review.resolve(
        (await onlyPending()).id,
        ReviewDecision(
          eventType: FinancialEventType.goalContribution,
          goalId: goal.id,
        ),
      );
      expect((await h.month()).expense, 0);
      expect(
        (await h.goals.overview()).goals.single.funding.fundingValueMinor,
        1000000,
      );
      expect(await h.balance('bank'), 10000000 - 1000000);
    });
  });

  group('privacy and failures', () {
    /// Everything written to Firestore.
    Future<String> stored() async {
      await h.store.flush();
      return (h.store.firestore as FakeFirebaseFirestore).dump();
    }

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
      await ingest('Your A/c XX1234 has been debited. Contact your branch.');
      final persisted = await stored();
      for (final secret in [
        'Not you?',
        '18002586161',
        '634512345678',
        'greenleaf@icici',
        'Contact your branch',
      ]) {
        expect(persisted.contains(secret), isFalse, reason: secret);
      }
      final pending = jsonEncode((await onlyPending()).toJson());
      expect(pending, contains('Greenleaf'));
    });

    test(
      'a malformed message leaves a marker that can be retried or parked',
      () async {
        const body = 'Your A/c XX1234 has been debited. Contact your branch.';
        expect(await ingest(body), IngestionOutcome.failed);
        var failure = (await h.review.inbox()).failures.single;
        expect(failure.reason, 'amount_not_found');
        expect(failure.attempts, 1);

        expect(
          await h.review.retryFailure(failure.id),
          IngestionOutcome.failed,
        );
        failure = (await h.review.inbox()).failures.single;
        expect(failure.attempts, 2);

        await h.review.markUnsupported(failure.id);
        expect((await h.review.inbox()).failures, isEmpty);
        expect(
          await h.pipeline.process(sms, sms.mailbox.last),
          IngestionOutcome.duplicate,
        );
      },
    );

    test('a dismissed item is not imported again', () async {
      const body = 'Rs.999.00 debited from A/c XX1234 to VPA unknown@upi.';
      await ingest(body);
      await h.review.dismiss((await onlyPending()).id);
      expect((await h.review.inbox()).pending, isEmpty);
      expect(
        await h.pipeline.process(sms, sms.mailbox.last),
        IngestionOutcome.duplicate,
      );
      expect((await h.month()).expense, 0);
      expect(await h.balance('bank'), 10000000);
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
        expect(report.applied, 1);
        expect(report.failed, 1);
        expect((await h.month()).expense, 45000);
        expect(await h.outstanding(), 45000 - 200000);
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
          type: FinancialEventType.bankDebit,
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

  test('a manual entry is applied and shown as recent activity', () async {
    await h.review.recordManual(
      type: FinancialEventType.bankDebit,
      amountMinor: 15000,
      currency: 'INR',
      categoryId: 'food',
      merchantName: 'Tea stall',
    );
    final month = await h.month();
    expect(month.expense, 15000);
    expect(month.dimension(Metrics.expenseMerchantPrefix), {
      'm-teastall': 15000,
    });
    expect((await h.review.inbox()).recent.single.title, 'Tea stall');
    expect((await h.ingestion.merchantNames())['m-teastall'], 'Tea Stall');
  });
}
