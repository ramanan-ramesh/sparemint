import 'dart:math' as math;

import 'package:intl/intl.dart';

/// Amounts are integers in the minor unit of their currency. Values in
/// different currencies are never added together.
class Money {
  const Money._();

  static const String defaultCurrency = 'INR';
  static const Set<String> _zeroDecimalCurrencies = {'JPY', 'KRW', 'VND'};
  static const Map<String, String> _symbols = {
    'INR': '₹',
    'USD': r'$',
    'EUR': '€',
    'GBP': '£',
    'JPY': '¥',
    'AED': 'AED ',
    'SGD': r'S$',
  };

  static int minorDigits(String currency) =>
      _zeroDecimalCurrencies.contains(currency) ? 0 : 2;

  static int minorPerMajor(String currency) =>
      math.pow(10, minorDigits(currency)).toInt();

  static String symbol(String currency) => _symbols[currency] ?? '$currency ';

  static String format(
    int amountMinor,
    String currency, {
    bool signed = false,
  }) {
    final negative = amountMinor < 0;
    final scale = minorPerMajor(currency);
    final absolute = amountMinor.abs();
    final sign = negative ? '-' : (signed && amountMinor > 0 ? '+' : '');
    final hasFraction = absolute % scale != 0;
    final formatter = NumberFormat.currency(
      locale: currency == 'INR' ? 'en_IN' : 'en_US',
      symbol: symbol(currency),
      decimalDigits: hasFraction ? minorDigits(currency) : 0,
    );
    return '$sign${formatter.format(absolute / scale)}';
  }

  /// Parses a non-negative amount typed by the user, such as `1,23,456.50`,
  /// into minor units using integer arithmetic only. Returns null for
  /// anything else, including more decimals than the currency has.
  ///
  /// With [allowNegative] a leading `-` is accepted.
  static int? tryParseMinorExact(
    String input, {
    String currency = defaultCurrency,
    bool allowNegative = false,
  }) {
    var text = input.replaceAll(RegExp(r'[,\s]'), '');
    final negative = allowNegative && text.startsWith('-');
    if (negative) text = text.substring(1);
    final match = RegExp(r'^(\d*)(?:\.(\d*))?$').firstMatch(text);
    if (match == null) return null;
    final whole = match.group(1)!;
    final fraction = match.group(2) ?? '';
    final digits = minorDigits(currency);
    if ((whole.isEmpty && fraction.isEmpty) ||
        fraction.length > digits ||
        whole.length > 15) {
      return null;
    }
    final minor = int.parse(
      '${whole.isEmpty ? '0' : whole}${fraction.padRight(digits, '0')}',
    );
    return negative ? -minor : minor;
  }

  /// Parses user or message input such as `1,23,456.50` into minor units.
  static int? tryParseMinor(String input, {String currency = defaultCurrency}) {
    final cleaned = input.replaceAll(RegExp(r'[^0-9.\-]'), '');
    if (cleaned.isEmpty || cleaned == '-' || cleaned == '.') return null;
    final value = double.tryParse(cleaned);
    if (value == null || value.isNaN || value.isInfinite) return null;
    return (value * minorPerMajor(currency)).round();
  }
}
