import 'package:flutter_test/flutter_test.dart';
import 'package:sparemint/features/ingestion/domain/categorizer.dart';
import 'package:sparemint/features/ingestion/domain/financial_message_parser.dart';
import 'package:sparemint/features/ingestion/domain/merchant_rules.dart';
import 'package:sparemint/features/ingestion/domain/message_filter.dart';
import 'package:sparemint/features/ingestion/domain/message_source.dart';
import 'package:sparemint/features/ingestion/domain/parsed_event.dart';

final DateTime received = DateTime.utc(2026, 12, 18, 9);

SourceMessage sms(String body) =>
    SourceMessage(nativeId: 'n', receivedAtUtc: received, body: body);

ParsedEvent parse(String body) =>
    (const FinancialMessageParser().parse(sms(body)) as ParsedEventOutcome)
        .event;

void main() {
  group('MessageFilter', () {
    const filter = MessageFilter();

    test('rejects OTP messages even when they mention an amount', () {
      expect(
        filter.classify(
          sms(
            '482913 is your OTP for txn of INR 1,499.00 at AMAZON on card '
            'XX4321. Do not share it with anyone.',
          ),
        ),
        MessageRelevance.otp,
      );
      expect(
        filter.classify(sms('Your one time password for login is 771204')),
        MessageRelevance.otp,
      );
    });

    test('rejects offers, reminders, failures and balance updates', () {
      for (final body in [
        'Get a pre-approved personal loan up to Rs.5,00,000! Apply now.',
        'Avl Bal in A/c XX1234 is Rs.45,000 as on 18-12-26.',
        'Rs.999 will be debited from A/c XX1234 on 20-12-26 for NETFLIX.',
        'Your txn of Rs.500 at STORE on card XX4321 was declined.',
      ]) {
        expect(
          filter.classify(sms(body)),
          MessageRelevance.nonFinancial,
          reason: body,
        );
      }
    });

    test('accepts transaction alerts and statement notices', () {
      expect(
        filter.classify(sms('Rs.250.00 debited from A/c XX1234 to VPA a@b')),
        MessageRelevance.financial,
      );
      expect(
        filter.classify(
          sms(
            'Your Card XX4321 statement is generated. Total amount due: '
            'Rs.25,000.00. Payment due date: 25-12-2026.',
          ),
        ),
        MessageRelevance.financial,
      );
    });
  });

  group('FinancialMessageParser', () {
    test('card purchase with ISO timestamp', () {
      final event = parse(
        'Rs.1,499.00 spent on HDFC Bank Card x4321 at AMAZON PAY INDIA on '
        '2026-12-18:14:22:10. Avl Lmt: Rs.85,000. Not you? Call 18002586161',
      );
      expect(event.kind, ParsedKind.cardPurchase);
      expect(event.amountMinor, 149900);
      expect(event.currency, 'INR');
      expect(event.cardLast4, '4321');
      expect(event.merchantRaw, 'AMAZON PAY INDIA');
      expect(event.occurredAtUtc, DateTime.utc(2026, 12, 18, 8, 52, 10));
    });

    test('card purchase in other issuer formats', () {
      final icici = parse(
        'INR 2,350.00 spent using ICICI Bank Card XX4321 on 18-Dec-26 on '
        'SWIGGY. Avl Limit: INR 1,20,000.',
      );
      expect(icici.kind, ParsedKind.cardPurchase);
      expect(icici.amountMinor, 235000);
      expect(icici.merchantRaw, 'SWIGGY');

      final axis = parse(
        'Spent INR 560 Axis Bank Card no. XX4321 18-12-26 10:22:11 IST '
        'ZOMATO Avl Lmt INR 50000',
      );
      expect(axis.kind, ParsedKind.cardPurchase);
      expect(axis.amountMinor, 56000);
      expect(axis.merchantRaw, 'ZOMATO');
      expect(axis.occurredAtUtc, DateTime.utc(2026, 12, 18, 4, 52, 11));
    });

    test('UPI debit with reference and payee handle', () {
      final event = parse(
        'Rs.250.00 debited from A/c XX1234 on 18-12-26 to VPA swiggy@icici '
        '(UPI Ref No 634512345678). Not you? Call 1800',
      );
      expect(event.kind, ParsedKind.bankDebit);
      expect(event.accountLast4, '1234');
      expect(event.merchantRaw, 'swiggy');
      expect(event.reference, '634512345678');
      expect(event.occurredAtUtc, received, reason: 'same day keeps the time');
    });

    test('debit without a currency symbol', () {
      final event = parse(
        'Dear UPI user A/C X1234 debited by 120.0 on date 18Dec26 trf to '
        'RAMESH KUMAR Refno 634512345678. If not u? call 1800111109 -SBI',
      );
      expect(event.kind, ParsedKind.bankDebit);
      expect(event.amountMinor, 12000);
      expect(event.merchantRaw, 'RAMESH KUMAR');
    });

    test('transfer names both accounts', () {
      final event = parse(
        'Rs.15,000.00 debited from A/c XX1234 on 18-12-26 and credited to '
        'A/c XX5678 (IMPS Ref 634511112222).',
      );
      expect(event.kind, ParsedKind.bankDebit);
      expect(event.accountLast4, '1234');
      expect(event.counterpartyLast4, '5678');
    });

    test('bank debit that pays a credit card bill', () {
      final event = parse(
        'Rs.25,000.00 debited from A/c XX1234 on 15-12-26 towards AXIS BANK '
        'CREDIT CARD XX4321 bill payment. Ref 123456.',
      );
      expect(event.kind, ParsedKind.bankDebit);
      expect(event.accountLast4, '1234');
      expect(event.cardLast4, '4321');
      expect(event.hints, contains(ParsedHint.mentionsCardBill));
      expect(event.dateOnly, isTrue);
    });

    test('credits: plain, salary and dividend', () {
      expect(
        parse(
          'Rs.5,000.00 credited to A/c XX1234 on 18-12-26 by a/c linked to '
          'VPA friend@okaxis (UPI Ref No 634598765432).',
        ).kind,
        ParsedKind.bankCredit,
      );
      final salary = parse(
        'INR 90,000.00 credited to your A/c XX1234 on 30-11-26 towards '
        'SALARY NOV 2026 from ACME CORP. Avl Bal INR 1,45,000.00',
      );
      expect(salary.kind, ParsedKind.salaryCredit);
      expect(salary.amountMinor, 9000000);
      expect(
        parse(
          'Rs.1,250.00 credited to A/c XX1234 on 18-12-26 - DIVIDEND TCS '
          'LTD (ACH).',
        ).kind,
        ParsedKind.dividendCredit,
      );
    });

    test('card-side events: payment, refund, fee and interest', () {
      expect(
        parse(
          'Payment of Rs.25,000.00 received towards your Axis Bank Credit '
          'Card XX4321 on 15-12-26. Thank you.',
        ).kind,
        ParsedKind.cardPaymentReceived,
      );
      final refund = parse(
        'Refund of Rs.799.00 from AMAZON has been credited to your Credit '
        'Card XX4321 on 18-12-26.',
      );
      expect(refund.kind, ParsedKind.cardRefund);
      expect(refund.merchantRaw, 'AMAZON');
      expect(
        parse(
          'Late payment fee of Rs.500.00 has been charged to your Credit '
          'Card XX4321.',
        ).kind,
        ParsedKind.cardFee,
      );
      expect(
        parse('Finance charges of Rs.320.50 levied on Card XX4321').kind,
        ParsedKind.cardInterest,
      );
    });

    test('cash withdrawal and investment debit', () {
      expect(
        parse(
          'Rs.5000 withdrawn at ATM from A/c XX1234 on 17-12-26. Avl Bal '
          'Rs.40,000.',
        ).kind,
        ParsedKind.atmWithdrawal,
      );
      final sip = parse(
        'Rs.5,000.00 debited from A/c XX1234 on 05-12-26 towards SIP - '
        'PARAG PARIKH FLEXI CAP MF via NACH.',
      );
      expect(sip.kind, ParsedKind.investmentDebit);
      expect(sip.occurredAtUtc, DateTime.utc(2026, 12, 5, 6, 30));
    });

    test('a statement notice is a notice, never a transaction', () {
      final outcome = const FinancialMessageParser().parse(
        sms(
          'Your Axis Bank Credit Card XX4321 statement is generated. Total '
          'amount due: Rs.25,000.00. Minimum amount due: Rs.1,250.00. Due '
          'date: 25-12-2026.',
        ),
      );
      expect(outcome, isA<ParsedNotice>());
    });

    test('a financial message without an amount is a failure, not a guess', () {
      final outcome = const FinancialMessageParser().parse(
        sms('Your A/c XX1234 has been debited. Contact your branch.'),
      );
      expect((outcome as ParseFailure).reason, 'amount_not_found');
    });

    test('statement rows are classified from their narration', () {
      const parser = FinancialMessageParser(localOffset: Duration.zero);
      final upi = parser.fromStatementRow(
        description: 'UPI/634512345678/SWIGGY/swiggy@icici',
        amountMinor: 25000,
        isDebit: true,
        localDate: DateTime.utc(2026, 12, 18),
        currency: 'INR',
        accountLast4: '1234',
      );
      expect(upi.kind, ParsedKind.bankDebit);
      expect(upi.merchantRaw, 'SWIGGY');
      expect(upi.dateOnly, isTrue);

      final payment = parser.fromStatementRow(
        description: 'PAYMENT RECEIVED - THANK YOU',
        amountMinor: 2500000,
        isDebit: false,
        localDate: DateTime.utc(2026, 12, 15),
        currency: 'INR',
        cardLast4: '4321',
      );
      expect(payment.kind, ParsedKind.cardPaymentReceived);
    });
  });

  group('Categorizer', () {
    CategoryRule rule(
      RuleKind kind, {
      String pattern = '',
      String? categoryId,
      String? accountId,
      bool skip = false,
    }) => CategoryRule(
      id: '$kind$pattern',
      kind: kind,
      pattern: pattern,
      categoryId: categoryId,
      accountId: accountId,
      skip: skip,
      createdAt: DateTime.utc(2026),
    );

    test('known merchant, alias, description pattern, then fallback', () {
      const categorizer = Categorizer(RuleBook());
      final known = categorizer.categorize(merchantRaw: 'Swiggy');
      expect(known.level, CategorizationLevel.knownMerchant);
      expect(known.categoryId, 'food');
      expect(known.merchantId, 'swiggy');

      final alias = categorizer.categorize(merchantRaw: 'BUNDLTECH*ORDER 991');
      expect(alias.level, CategorizationLevel.merchantAlias);
      expect(alias.merchantId, 'swiggy');

      final pattern = categorizer.categorize(merchantRaw: 'SRI SAI MEDICALS');
      expect(pattern.level, CategorizationLevel.descriptionPattern);
      expect(pattern.categoryId, 'health');

      final unknown = categorizer.categorize(merchantRaw: 'RAMESH KUMAR');
      expect(unknown.level, CategorizationLevel.unclassified);
      expect(unknown.categoryId, isNull);
      expect(unknown.merchantId, 'm-rameshkumar');
      expect(unknown.merchantName, 'Ramesh Kumar');
    });

    test('a user rule beats every built-in mapping', () {
      final categorizer = Categorizer(
        RuleBook(
          rules: [
            rule(RuleKind.merchant, pattern: 'SWIGGY', categoryId: 'groceries'),
          ],
        ),
      );
      final result = categorizer.categorize(merchantRaw: 'swiggy');
      expect(result.level, CategorizationLevel.userRule);
      expect(result.categoryId, 'groceries');
      expect(result.explanation, contains('SWIGGY'));
    });

    test('an account rule applies only when nothing else matched', () {
      final categorizer = Categorizer(
        RuleBook(
          rules: [
            rule(RuleKind.account, accountId: 'bank', categoryId: 'rent'),
          ],
        ),
      );
      expect(
        categorizer
            .categorize(merchantRaw: 'RAMESH KUMAR', accountId: 'bank')
            .level,
        CategorizationLevel.accountRule,
      );
      expect(
        categorizer.categorize(merchantRaw: 'ZOMATO', accountId: 'bank').level,
        CategorizationLevel.knownMerchant,
      );
      expect(
        categorizer
            .categorize(merchantRaw: 'RAMESH KUMAR', accountId: 'other')
            .level,
        CategorizationLevel.unclassified,
      );
    });

    test('a user rule can say that a payee is never counted', () {
      final categorizer = Categorizer(
        RuleBook(rules: [rule(RuleKind.merchant, pattern: 'CRED', skip: true)]),
      );
      final result = categorizer.categorize(merchantRaw: 'cred');
      expect(result.skip, isTrue);
      expect(result.categoryId, isNull);
    });

    test('a rule that named a type instead of a category now skips', () {
      final old = CategoryRule.fromJson({
        'id': 'rule-m-cred',
        'kind': 'merchant',
        'pattern': 'CRED',
        'eventType': 'creditCardBillPayment',
        'createdAt': '2026-01-01T00:00:00.000Z',
      });
      expect(old.skip, isTrue);
      expect(CategoryRule.fromJson(old.toJson()).skip, isTrue);
      final category = CategoryRule.fromJson({
        'id': 'rule-m-swiggy',
        'kind': 'merchant',
        'pattern': 'SWIGGY',
        'categoryId': 'food',
        'createdAt': '2026-01-01T00:00:00.000Z',
      });
      expect(category.skip, isFalse);
    });
  });
}
