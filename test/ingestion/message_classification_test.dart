import 'package:flutter_test/flutter_test.dart';
import 'package:sparemint/features/accounts/domain/bank_account.dart';
import 'package:sparemint/features/accounts/domain/credit_card.dart';
import 'package:sparemint/features/ingestion/domain/classification/classification_result.dart';
import 'package:sparemint/features/ingestion/domain/classification/financial_indicators.dart';
import 'package:sparemint/features/ingestion/domain/classification/instrument_resolver.dart';
import 'package:sparemint/features/ingestion/domain/classification/message_classifier.dart';
import 'package:sparemint/features/ingestion/domain/financial_message_parser.dart';
import 'package:sparemint/features/ingestion/domain/message_filter.dart';
import 'package:sparemint/features/ingestion/domain/message_source.dart';
import 'package:sparemint/features/ingestion/domain/parsed_event.dart';

final DateTime received = DateTime.utc(2026, 12, 24, 9);
final DateTime created = DateTime.utc(2026);

/// The instruments the supplied messages are about.
final RegisteredInstruments registered = RegisteredInstruments(
  accounts: [
    BankAccount(
      id: 'icici-savings',
      name: 'ICICI Savings',
      institution: 'ICICI Bank Limited',
      institutionCode: 'icic',
      last4: '0581',
      currency: 'INR',
      createdAt: created,
    ),
  ],
  cards: [
    for (final (id, issuer, code, last4) in [
      ('icici-2006', 'ICICI Bank Limited', 'icic', '2006'),
      ('icici-0018', 'ICICI Bank Limited', 'icic', '0018'),
      ('icici-4004', 'ICICI Bank Limited', 'icic', '4004'),
      ('hdfc-6980', 'HDFC Bank', 'hdfc', '6980'),
      ('scapia', 'Federal Bank', 'fdrl', '7731'),
    ])
      CreditCard(
        id: id,
        name: id,
        issuer: issuer,
        issuerCode: code,
        last4: last4,
        currency: 'INR',
        createdAt: created,
      ),
  ],
);

SourceMessage sms(String body, {String sender = ''}) => SourceMessage(
  nativeId: 'n',
  receivedAtUtc: received,
  body: body,
  sender: sender,
);

ClassificationResult classify(
  String body, {
  RegisteredInstruments instruments = RegisteredInstruments.none,
  String sender = '',
}) => const MessageClassifier().classify(
  sms(body, sender: sender),
  instruments: instruments,
);

class Fixture {
  const Fixture(
    this.body,
    this.expected,
    this.amountMinor, {
    this.currency = 'INR',
    this.instrumentId,
    this.merchant,
    this.reference,
  });

  final String body;
  final MessageClass expected;
  final int amountMinor;
  final String currency;
  final String? instrumentId;
  final String? merchant;
  final String? reference;
}

/// Payee wording seen after the supplied set was written.
const List<Fixture> payees = [
  Fixture(
    'ICICI Bank Credit Card XX2006 debited for INR 345.00 on 02-Nov-26 for '
    'UPI-667200080901-RENTMOJO. To dispute call 18001080/SMS BLOCK 2006 to '
    '9215676766',
    MessageClass.creditCardPurchase,
    34500,
    instrumentId: 'icici-2006',
    merchant: 'RENTMOJO',
    reference: '667200080901',
  ),
  Fixture(
    'ICICI Bank Savings Account XX581 is debited for Rs 70.00 on 25-Dec-26 at '
    '18:16:27 for payment to Cane Pub from UPI App. UPI Ref. No.: '
    '635913089302. Call 18002662 for dispute.',
    MessageClass.bankAccountDebit,
    7000,
    instrumentId: 'icici-savings',
    merchant: 'Cane Pub',
    reference: '635913089302',
  ),
  Fixture(
    'ICICI Bank Acct XX581 debited for Rs 40.00 on 21-Dec-26; Cane Pub '
    'credited. UPI:635590295811. Call 18002662 for dispute. SMS BLOCK 581 to '
    '9215676766.',
    MessageClass.bankAccountDebit,
    4000,
    instrumentId: 'icici-savings',
    merchant: 'Cane Pub',
    reference: '635590295811',
  ),
  Fixture(
    'Rs 59.00 successfully debited from ICICI Bank XX581 on 16-Dec-26 towards '
    'Google Play via UPI AutoPay mandate . RRN: 142896753506',
    MessageClass.bankAccountDebit,
    5900,
    instrumentId: 'icici-savings',
    merchant: 'Google Play',
    reference: '142896753506',
  ),
  Fixture(
    'Hi! Your txn of ₹1,246.02 at Rentalmotorbike + Es on your Scapia Federal '
    'Visa credit card was successful. Not you? Go to Scapia support on the '
    'app.- Federal Bank',
    MessageClass.creditCardPurchase,
    124602,
    instrumentId: 'scapia',
    merchant: 'Rentalmotorbike + Es',
  ),
];

/// Every message of `MessageTypes.txt`, character for character.
const List<Fixture> supplied = [
  Fixture(
    'Dear Customer, Acct XX581 is credited with Rs 2000.00 on 01-Nov-26 from '
    'RAMESH L. UPI:211435456684-ICICI Bank.',
    MessageClass.bankAccountCredit,
    200000,
    instrumentId: 'icici-savings',
    merchant: 'RAMESH L',
    reference: '211435456684',
  ),
  Fixture(
    'ICICI Bank Account XX581 credited:Rs. 1,43,193.00 on 30-Oct-26. Info '
    'NEFT-DEUTH00630301036-SIEMEN. Available Balance is Rs. 1,52,737.31.',
    MessageClass.bankAccountCredit,
    14319300,
    instrumentId: 'icici-savings',
    merchant: 'SIEMEN',
    reference: 'DEUTH00630301036',
  ),
  Fixture(
    'ICICI Bank Acct XX581 debited for Rs 116.00 on 31-Oct-26; G KARUNAKAR '
    'RED credited. UPI:184616575270. Call 18002662 for dispute. SMS BLOCK '
    '581 to 9215676766.',
    MessageClass.bankAccountDebit,
    11600,
    instrumentId: 'icici-savings',
    merchant: 'G KARUNAKAR RED',
    reference: '184616575270',
  ),
  Fixture(
    'Rs 59.00 debited from ICICI Bank Savings Account XX581 on 11-Oct-26 '
    'towards Google Play for UPI Mandate AutoPay Retrieval Ref '
    'No.485258562846',
    MessageClass.bankAccountDebit,
    5900,
    instrumentId: 'icici-savings',
    merchant: 'Google Play',
    reference: '485258562846',
  ),
  Fixture(
    'FlipkartInternetPrivate refund of Rs 18,187.00 credited to ICICI Bank '
    'Credit Card XX2006 on 14-OCT-26. Revised total due Rs 10,554.39, '
    'minimum due Rs .00',
    MessageClass.creditCardRefund,
    1818700,
    instrumentId: 'icici-2006',
    merchant: 'FlipkartInternetPrivate',
  ),
  Fixture(
    'Refund received of ₹753.33 on your Scapia Federal Visa Credit Card from '
    'Riderly London Gb. If you have opted for an EMI, kindly cancel on '
    'Scapia app. - Federal Bank',
    MessageClass.creditCardRefund,
    75333,
    instrumentId: 'scapia',
    merchant: 'Riderly London Gb',
  ),
  Fixture(
    'Alert! Rs. 999 refunded by UPI-Myntra on 07/JUL/2026 & adjusted against '
    'HDFC Bank Credit Card 6980 View updated balance here: '
    'https://1.hdfc.bank.in/HDFCBK/s/X60GZENk',
    MessageClass.creditCardRefund,
    99900,
    instrumentId: 'hdfc-6980',
    merchant: 'Myntra',
  ),
  Fixture(
    'Online Refund For UPI Ecom Trxn refund of Rs 190.00 credited to ICICI '
    'Bank Credit Card XX2006 on 15-OCT-26. Revised total due Rs 10,364.39, '
    'minimum due Rs .00',
    MessageClass.creditCardRefund,
    19000,
    instrumentId: 'icici-2006',
  ),
  Fixture(
    'Payment of Rs 2,03,169.00 has been received on your ICICI Bank Credit '
    'Card XX0018 through Bharat Bill Payment System on 27-AUG-26.',
    MessageClass.creditCardBillPayment,
    20316900,
    instrumentId: 'icici-0018',
  ),
  Fixture(
    "Yay! We've received your payment of ₹3,125.42 towards your Scapia "
    'Federal credit card. -Federal Bank',
    MessageClass.creditCardBillPayment,
    312542,
    instrumentId: 'scapia',
  ),
  Fixture(
    'HDFC Bank Cardmember, Online Payment of Rs.17040 vide Ref# QZ1NZCJ04 '
    'was credited to your card ending 6980 On 19/DEC/2026_value Date '
    '19/DEC/2026',
    MessageClass.creditCardBillPayment,
    1704000,
    instrumentId: 'hdfc-6980',
    reference: 'QZ1NZCJ04',
  ),
  Fixture(
    'Txn Rs.111.51\n'
    'On HDFC Bank Card 6980\n'
    'At *esp1@ca\n'
    'by UPI 669915173906\n'
    'On 29-11\n'
    'Not You?\n'
    'Call 18002586161/SMS BLOCK CC 6980 to 7308080808',
    MessageClass.creditCardPurchase,
    11151,
    instrumentId: 'hdfc-6980',
    reference: '669915173906',
  ),
  Fixture(
    'ICICI Bank Credit Card XX2006 debited for INR 2,476.31 on 21-Dec-26 for '
    'UPI-672194422020-NoBroker. To dispute call 18001080/SMS BLOCK 2006 to '
    '9215676766',
    MessageClass.creditCardPurchase,
    247631,
    instrumentId: 'icici-2006',
    merchant: 'NoBroker',
    reference: '672194422020',
  ),
  Fixture(
    'Hi! Your txn of ₹1,868.74 at Vueling Airlines Sa Barce on your Scapia '
    'Federal Visa credit card was successful. Not you? Go to Scapia support '
    'on the app.- Federal Bank',
    MessageClass.creditCardPurchase,
    186874,
    instrumentId: 'scapia',
    merchant: 'Vueling Airlines Sa Barce',
  ),
  Fixture(
    'CHF 27.60 spent using ICICI Bank Card XX4004 on 04-Jun-26 on SNL LAKE '
    'LUGANO. Avl Limit: INR 5,31,767.04. If not you, call 1800 2662/SMS '
    'BLOCK 4004 to 9215676766.',
    MessageClass.creditCardPurchase,
    2760,
    currency: 'CHF',
    instrumentId: 'icici-4004',
    merchant: 'SNL LAKE LUGANO',
  ),
  Fixture(
    'Your txn of ₹516.87 at Agoda on your Scapia Federal Visa credit card '
    'earned you 10% rewards! Not you? Call 18002961199. - Federal Bank',
    MessageClass.creditCardPurchase,
    51687,
    instrumentId: 'scapia',
    merchant: 'Agoda',
  ),
  Fixture(
    'Spent Rs.261.06 On HDFC Bank Card 6980 At INNOVATIVERETAILCONCEP On '
    '2026-10-13:09:35:57.Not You? To Block+Reissue Call 18002586161/SMS '
    'BLOCK CC 6980 to 7308080808',
    MessageClass.creditCardPurchase,
    26106,
    instrumentId: 'hdfc-6980',
    merchant: 'INNOVATIVERETAILCONCEP',
  ),
  Fixture(
    'Rs 30,919.00 spent on ICICI Bank Card XX2006 on 06-Dec-26 at '
    'UPI-67060338795. Avl Lmt: Rs 4,88,985.02. To dispute, call '
    '18002662/SMS BLOCK 2006 to 9215676766. To convert this txn to EMI give '
    'a missed call on 9924667667. Know more about EMI conversion at '
    'https://icici.co/ICICIT/t/DSynud',
    MessageClass.creditCardPurchase,
    3091900,
    instrumentId: 'icici-2006',
    reference: '67060338795',
  ),
];

void main() {
  group('supplied messages', () {
    for (final (index, fixture) in [...supplied, ...payees].indexed) {
      test('${index + 1}: ${fixture.expected.label}', () {
        expect(
          const MessageFilter().classify(sms(fixture.body)),
          MessageRelevance.financial,
        );
        final result = classify(fixture.body, instruments: registered);
        expect(result.classification, fixture.expected);
        expect(result.amount!.minor, fixture.amountMinor);
        expect(result.amount!.currency, fixture.currency);
        expect(result.confidence, ConfidenceLevel.high, reason: '$result');
        expect(result.accountId ?? result.creditCardId, fixture.instrumentId);
        expect(result.merchant, fixture.merchant);
        expect(result.reference, fixture.reference);
        expect(result.evidence, isNotEmpty);
        expect(
          result.issues.where((issue) => !issue.contains('year')),
          isEmpty,
        );
      });
    }

    test('refunds, payments and purchases keep their own event kind', () {
      ParsedKind kindOf(int number) =>
          (const FinancialMessageParser().parse(
                    sms(supplied[number - 1].body),
                    instruments: registered,
                  )
                  as ParsedEventOutcome)
              .event
              .kind;
      expect([1, 2].map(kindOf), everyElement(ParsedKind.bankCredit));
      expect([3, 4].map(kindOf), everyElement(ParsedKind.bankDebit));
      expect([5, 6, 7, 8].map(kindOf), everyElement(ParsedKind.cardRefund));
      expect(
        [9, 10, 11].map(kindOf),
        everyElement(ParsedKind.cardPaymentReceived),
      );
      expect(
        [12, 13, 14, 15, 16, 17, 18].map(kindOf),
        everyElement(ParsedKind.cardPurchase),
      );
    });
  });

  group('instrument', () {
    test('a generic card is a credit card only with supporting evidence', () {
      const body = 'Spent Rs.261.06 On HDFC Bank Card 6980 At BIG BAZAAR';
      final unknown = classify(body);
      expect(unknown.instrumentUncertain, isTrue);
      expect(unknown.classification, MessageClass.unknown);
      expect(unknown.confidence, ConfidenceLevel.medium);
      expect(unknown.alternative, MessageClass.bankAccountDebit);

      final known = classify(body, instruments: registered);
      expect(known.classification, MessageClass.creditCardPurchase);
      expect(known.creditCardId, 'hdfc-6980');
      expect(known.confidence, ConfidenceLevel.high);

      expect(
        classify('Rs.500 spent on card XX6980 at BIG BAZAAR').confidence,
        ConfidenceLevel.low,
        reason: 'no issuer either',
      );
      expect(
        classify(
          'Rs.500 spent on HDFC Bank Card 6980 at BIG BAZAAR. Avl Bal '
          'Rs.9,500.00',
        ).instrument,
        FinancialInstrument.bankAccount,
        reason: 'an account balance means a debit card',
      );
    });

    test('the last digits alone do not identify an instrument', () {
      const body = 'Rs.500 spent on Axis Bank Credit Card XX6980 at STORE';
      final result = classify(body, instruments: registered);
      expect(result.classification, MessageClass.creditCardPurchase);
      expect(
        result.creditCardId,
        isNull,
        reason: 'the registered 6980 card is from HDFC',
      );

      expect(
        classify(
          'Rs.500 debited from Acct XX581 to VPA shop@upi -HDFC Bank',
          instruments: registered,
        ).accountId,
        isNull,
      );
      expect(
        classify(
          'Rs.500 debited from A/c XX0581 to VPA shop@icici',
          instruments: registered,
        ).accountId,
        'icici-savings',
        reason: 'a bank name inside a payment handle is not the institution',
      );
    });

    test('the sender identifies the institution when the text does not', () {
      const body = 'Rs.500 spent on your credit card at STORE';
      expect(classify(body, instruments: registered).creditCardId, isNull);
      expect(
        classify(
          body,
          instruments: registered,
          sender: 'AX-HDFCBK',
        ).creditCardId,
        'hdfc-6980',
      );
    });
  });

  group('direction', () {
    test('a credit of the other party does not make a debit a credit', () {
      final result = classify(
        'A/c XX1234 debited Rs 900.00 and RAMESH KUMAR credited. UPI 4455',
      );
      expect(result.classification, MessageClass.bankAccountDebit);
      expect(result.confidence, ConfidenceLevel.high);
    });

    test('the registered account decides which side of a transfer is mine', () {
      final result = classify(
        'Rs.1,000.00 debited from A/c XX9999 and credited to ICICI Bank A/c '
        'XX0581 (IMPS Ref 634511112222).',
        instruments: registered,
      );
      expect(result.classification, MessageClass.bankAccountCredit);
      expect(result.accountId, 'icici-savings');
      expect(result.counterpartAccount!.digits, '9999');
    });

    test('contradictory actions on one instrument stay unclear', () {
      final result = classify(
        'Rs.500.00 debited from A/c XX1234 and credited to A/c XX1234.',
      );
      expect(result.confidence, ConfidenceLevel.low);
      expect(result.issues.single, contains('both a debit and a credit'));
    });

    test('a card credit without refund or payment wording stays unclear', () {
      final result = classify(
        'Rs.500.00 credited to your ICICI Bank Credit Card XX2006.',
        instruments: registered,
      );
      expect(result.classification, MessageClass.unknown);
      expect(result.confidence, ConfidenceLevel.low);
      expect(result.alternative, MessageClass.creditCardBillPayment);
    });

    test('a bank debit towards a credit card is a bill payment', () {
      final result = classify(
        'Rs.25,000.00 debited from A/c XX0581 towards HDFC Bank Credit Card '
        '6980 bill payment.',
        instruments: registered,
      );
      expect(result.classification, MessageClass.bankAccountDebit);
      expect(result.nature, TransactionNature.billPayment);
      expect(result.namedCard!.digits, '6980');
    });
  });

  group('amount', () {
    test('balances, limits, dues and rewards are never the amount', () {
      final result = classify(
        'Avl Bal Rs.9,000.00. Rs.250.00 debited from A/c XX1234 at STORE. '
        'Cashback of Rs.25 earned.',
      );
      expect(result.amount!.minor, 25000);
      expect(result.amounts.map((amount) => amount.role), [
        AmountRole.balance,
        AmountRole.transaction,
        AmountRole.reward,
      ]);
    });

    test('several possible amounts are flagged, not guessed silently', () {
      final result = classify(
        'USD 20.00 (INR 1,700.00) spent on ICICI Bank Credit Card XX2006.',
      );
      expect(result.confidence, ConfidenceLevel.low);
      expect(result.issues, contains(contains('Several amounts')));
    });

    test('a message with only a balance has no transaction amount', () {
      expect(
        classify('A/c XX1234 debited. Avl Bal Rs.9,000.00').rejection,
        Rejection.amountNotFound,
      );
    });
  });

  group('date', () {
    test('a date without a year takes it from the arrival time', () {
      final result = classify(supplied[11].body);
      expect(result.date.utc, DateTime.utc(2026, 11, 29, 6, 30));
      expect(result.date.yearInferred, isTrue);
      expect(result.issues.single, contains('year'));
    });

    test('value dates and impossible dates are not the transaction date', () {
      expect(
        classify(supplied[10].body).date.utc,
        DateTime.utc(2026, 12, 19, 6, 30),
      );
      final malformed = classify(
        'Rs.250.00 debited from A/c XX1234 on 45-13-26 at STORE.',
      );
      expect(malformed.date.utc, received);
      expect(malformed.date.fromMessage, isFalse);

      final stale = classify(
        'Rs.250.00 debited from A/c XX1234 on 01-01-20 at STORE.',
      );
      expect(stale.date.utc, received);
      expect(stale.date.implausible, isTrue);
    });
  });

  group('MessageFilter', () {
    test('messages that report no completed transaction are dropped', () {
      for (final body in [
        'Get 10% cashback up to Rs.500 on spends above Rs.2,000 with your '
            'HDFC Credit Card. Use code SAVE10. T&C apply.',
        'Your ICICI Bank Credit Card XX2006 bill: total due Rs 10,554.39, '
            'minimum due Rs 520.00. Payment due on 05-Jan-27. Ignore if paid.',
        'Reminder: Rs.2,000 is overdue on your Credit Card XX2006. Please '
            'pay now to avoid charges.',
        'Your transaction of Rs.500.00 on Card XX2006 at STORE was cancelled.',
        'Refund of Rs.799.00 for your order has been initiated to your '
            'Credit Card XX2006.',
        'Your payment of Rs.500 on Card XX2006 was not successful.',
        "We're unable to confirm txn of INR 47677.74 on ICICI Bank Credit Card "
            'XX0018 on 30-NOV-26. To dispute call 18001080 or 912233667777 if '
            'not in India',
      ]) {
        expect(
          const MessageFilter().classify(sms(body)),
          MessageRelevance.nonFinancial,
          reason: body,
        );
      }
    });

    test('a cancellation that confirms the refund is a transaction', () {
      expect(
        const MessageFilter().classify(
          sms(
            'Booking cancelled. Refund of Rs.799.00 credited to your Credit '
            'Card XX2006.',
          ),
        ),
        MessageRelevance.financial,
      );
    });
  });
}
