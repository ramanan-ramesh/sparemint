import 'package:flutter_test/flutter_test.dart';
import 'package:sparemint/core/money.dart';
import 'package:sparemint/features/accounts/domain/billing_cycle.dart';
import 'package:sparemint/features/accounts/domain/instrument_identifier.dart';

void main() {
  group('last four digits', () {
    test('exactly four digits are accepted', () {
      final account = BankAccountNumber.validateLastFour('1234').identifier!;
      expect(account.last4, '1234');
      expect(account.entryMode, AccountNumberEntryMode.lastFour);
      expect(account.masked, 'XXXXXX1234');
      expect(
        CardNumber.validateLastFour('0042').identifier!.masked,
        'XXXX XXXX XXXX 0042',
      );
    });

    test('fewer, more or other characters are rejected', () {
      for (final input in ['', '123', '12345', '12a4', '12 34']) {
        expect(
          BankAccountNumber.validateLastFour(input).isValid,
          isFalse,
          reason: input,
        );
        expect(CardNumber.validateLastFour(input).isValid, isFalse);
      }
    });
  });

  group('complete bank account number', () {
    test('is checked for structure and reduced to its last four digits', () {
      final result = BankAccountNumber.validateFull(' 0012-3456 7890 ');
      expect(result.identifier!.last4, '7890');
      expect(result.identifier!.entryMode, AccountNumberEntryMode.fullNumber);
      expect(result.identifier!.masked, 'XXXXXXXX7890');
    });

    test('rejects letters, and numbers that are too short or too long', () {
      expect(BankAccountNumber.validateFull('12AB567890').isValid, isFalse);
      expect(BankAccountNumber.validateFull('12345').isValid, isFalse);
      expect(BankAccountNumber.validateFull('1' * 21).isValid, isFalse);
    });

    test('uses the length of the bank where it is known', () {
      expect(
        BankAccountNumber.validateFull(
          '50100123456789',
          bankName: 'hdfc bank',
        ).isValid,
        isTrue,
      );
      final wrong = BankAccountNumber.validateFull(
        '501001234567',
        bankName: 'HDFC Bank',
      );
      expect(wrong.isValid, isFalse);
      expect(wrong.error, contains('14'));
      expect(wrong.error, isNot(contains('501001234567')));
      expect(
        BankAccountNumber.validateFull(
          '501001234567',
          bankName: 'A bank nobody listed',
        ).isValid,
        isTrue,
      );
    });

    test('a number that fails the card checksum is still fine', () {
      expect(CardNumber.passesLuhn('50100123456788'), isFalse);
      expect(BankAccountNumber.validateFull('50100123456788').isValid, isTrue);
    });
  });

  group('complete card number', () {
    test('valid numbers of each layout are masked in their grouping', () {
      const expected = {
        '4111 1111 1111 1111': ('XXXX XXXX XXXX 1111', '1111'),
        '3782-822463-10005': ('XXXX XXXXXX X0005', '0005'),
        '30569309025904': ('XXXX XXXXXX 5904', '5904'),
        '4222222222222': ('XXXX XXXX X222 2', '2222'),
      };
      expected.forEach((input, wanted) {
        final identifier = CardNumber.validateFull(input).identifier!;
        expect(identifier.masked, wanted.$1);
        expect(identifier.last4, wanted.$2);
        expect(identifier.entryMode, AccountNumberEntryMode.fullNumber);
      });
    });

    test('a wrong checksum, length or character is rejected', () {
      final checksum = CardNumber.validateFull('4111111111111112');
      expect(checksum.isValid, isFalse);
      expect(checksum.error, isNot(contains('4111')));
      expect(CardNumber.validateFull('411111111111').isValid, isFalse);
      expect(CardNumber.validateFull('41111111111111111').isValid, isFalse);
      expect(CardNumber.validateFull('4111x11111111111').isValid, isFalse);
    });

    test('the accepted lengths can be configured', () {
      expect(
        CardNumber.validateFull('4222222222222', lengths: {16}).isValid,
        isFalse,
      );
    });
  });

  group('billing cycle', () {
    const cycle = BillingCycleDetails(statementDay: 31, paymentDueDay: 20);

    test('a short month uses its last day', () {
      expect(
        cycle.nextStatementDate(DateTime.utc(2027, 2, 10)),
        DateTime.utc(2027, 2, 28),
      );
      expect(
        cycle.nextStatementDate(DateTime.utc(2028, 2, 10)),
        DateTime.utc(2028, 2, 29),
      );
    });

    test('a day that has passed moves to the next month', () {
      expect(
        cycle.nextDueDate(DateTime.utc(2026, 12, 22)),
        DateTime.utc(2027, 1, 20),
      );
      expect(
        cycle.nextDueDate(DateTime.utc(2026, 12, 20)),
        DateTime.utc(2026, 12, 20),
      );
    });

    test('an actual due date wins until it has passed', () {
      final actual = BillingCycleDetails(
        statementDay: 31,
        paymentDueDay: 20,
        nextPaymentDueDate: DateTime.utc(2026, 12, 24),
      );
      expect(
        actual.nextDueDate(DateTime.utc(2026, 12, 22)),
        DateTime.utc(2026, 12, 24),
      );
      expect(
        actual.nextDueDate(DateTime.utc(2026, 12, 25)),
        DateTime.utc(2027, 1, 20),
      );
    });

    test('survives storage and tolerates what is missing', () {
      expect(BillingCycleDetails.fromJson(cycle.toJson()), cycle);
      expect(BillingCycleDetails.fromJson(null).isConfigured, isFalse);
      expect(
        BillingCycleDetails.fromJson({'statementDay': 40}).statementDay,
        isNull,
      );
    });
  });

  group('amount input', () {
    test('is parsed without floating point', () {
      expect(Money.tryParseMinorExact('1,23,456.5'), 12345650);
      expect(Money.tryParseMinorExact('0'), 0);
      expect(Money.tryParseMinorExact('.07'), 7);
      expect(Money.tryParseMinorExact('4.35'), 435);
      expect(Money.tryParseMinorExact('1.005'), isNull);
      expect(Money.tryParseMinorExact(''), isNull);
      expect(Money.tryParseMinorExact('-5'), isNull);
      expect(Money.tryParseMinorExact('12', currency: 'JPY'), 12);
    });

    test('is grouped the Indian way for rupees only', () {
      expect(Money.groupInput('1234567.5', 'INR'), '12,34,567.5');
      expect(Money.groupInput('1234567.5', 'USD'), '1,234,567.5');
      expect(Money.groupInput('007', 'INR'), '7');
      expect(Money.inputText(12345650, 'INR'), '1,23,456.50');
      expect(Money.inputText(500000, 'USD'), '5,000');
    });
  });
}
