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
    bool compact = false,
    bool signed = false,
    bool whole = false,
  }) {
    final negative = amountMinor < 0;
    final scale = minorPerMajor(currency);
    // Derived figures such as shares and projections are shown rounded to
    // whole units; amounts of actual events keep their fraction.
    final absolute = whole
        ? (amountMinor.abs() / scale).round() * scale
        : amountMinor.abs();
    final sign = negative ? '-' : (signed && amountMinor > 0 ? '+' : '');
    if (compact) {
      return '$sign${symbol(currency)}${_compact(absolute / scale, currency)}';
    }
    final hasFraction = absolute % scale != 0;
    final formatter = NumberFormat.currency(
      locale: currency == 'INR' ? 'en_IN' : 'en_US',
      symbol: symbol(currency),
      decimalDigits: hasFraction ? minorDigits(currency) : 0,
    );
    return '$sign${formatter.format(absolute / scale)}';
  }

  static String _compact(double major, String currency) {
    String trim(double value) {
      final text = value.toStringAsFixed(value >= 100 ? 0 : 1);
      return text.endsWith('.0') ? text.substring(0, text.length - 2) : text;
    }

    if (currency == 'INR') {
      if (major >= 10000000) return '${trim(major / 10000000)}Cr';
      if (major >= 100000) return '${trim(major / 100000)}L';
    } else {
      if (major >= 1000000000) return '${trim(major / 1000000000)}B';
      if (major >= 1000000) return '${trim(major / 1000000)}M';
    }
    if (major >= 1000) return '${trim(major / 1000)}K';
    return trim(major);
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
