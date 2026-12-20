import 'package:flutter_test/flutter_test.dart';
import 'package:sparemint/core/money.dart';
import 'package:sparemint/core/period.dart';

void main() {
  group('Money', () {
    test('formats rupees with Indian digit grouping', () {
      expect(Money.format(12345600, 'INR'), '₹1,23,456');
      expect(Money.format(12345650, 'INR'), '₹1,23,456.50');
      expect(Money.format(-50000, 'INR'), '-₹500');
      expect(Money.format(50000, 'INR', signed: true), '+₹500');
    });

    test('formats compact amounts', () {
      expect(Money.format(15000000, 'INR', compact: true), '₹1.5L');
      expect(Money.format(250000, 'INR', compact: true), '₹2.5K');
      expect(Money.format(2500000000, 'INR', compact: true), '₹2.5Cr');
    });

    test('parses message and user input into minor units', () {
      expect(Money.tryParseMinor('1,23,456.50'), 12345650);
      expect(Money.tryParseMinor('₹ 499'), 49900);
      expect(Money.tryParseMinor('abc'), isNull);
      expect(Money.tryParseMinor('1200', currency: 'JPY'), 1200);
    });
  });

  group('Period', () {
    test('moves across year boundaries', () {
      expect(Period.addMonths('2026-12', 1), '2027-01');
      expect(Period.addMonths('2026-01', -1), '2025-12');
      expect(Period.lastMonths('2026-02', 3), [
        '2025-12',
        '2026-01',
        '2026-02',
      ]);
      expect(Period.monthsBetween('2025-11', '2026-02'), 3);
    });

    test('derives days and quarters', () {
      expect(Period.daysOfMonth('2028-02'), hasLength(29));
      expect(Period.quarterKey('2026-12'), '2026-Q4');
      expect(Period.previousQuarter('2026-Q1'), '2025-Q4');
      expect(Period.monthsOfQuarter('2026-Q2'), [
        '2026-04',
        '2026-05',
        '2026-06',
      ]);
    });
  });
}
