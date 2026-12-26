import 'classification_result.dart';

/// Reads the transaction date of a message. Value dates, due dates and
/// statement dates are skipped, and a year is only filled in from the
/// received time when exactly one year fits.
class MessageDateExtractor {
  const MessageDateExtractor({
    this.localOffset = const Duration(hours: 5, minutes: 30),
  });

  /// Offset from UTC of the dates and times printed in messages.
  final Duration localOffset;

  /// A date this long before the message arrived is not its transaction.
  static const Duration oldest = Duration(days: 400);

  /// How far back a date without a year may lie.
  static const Duration yearlessWindow = Duration(days: 180);

  static const List<String> _months = [
    'jan', 'feb', 'mar', 'apr', 'may', 'jun', //
    'jul', 'aug', 'sep', 'oct', 'nov', 'dec',
  ];

  static RegExp _rx(String pattern) => RegExp(pattern, caseSensitive: false);

  static const String _time = r'(?:[:T\s](\d{2}):(\d{2})(?::(\d{2}))?)?';

  static final RegExp _isoDate = _rx(r'\b(\d{4})-(\d{2})-(\d{2})' + _time);
  static final RegExp _numericDate = _rx(
    r'\b(\d{1,2})[-\/](\d{1,2})[-\/](\d{4}|\d{2})(?![0-9])'
    r'(?:\s+(\d{2}):(\d{2})(?::(\d{2}))?)?',
  );
  static final RegExp _namedDate = _rx(
    r'\b(\d{1,2})[-\/\s]?([A-Za-z]{3})[A-Za-z]*[-\/\s,]*(\d{4}|\d{2})(?![0-9])'
    r'(?:\s+(\d{2}):(\d{2})(?::(\d{2}))?)?',
  );
  static final RegExp _yearlessNumeric = _rx(
    r'\b(?:on|dated|dt\.?)\s+(\d{1,2})[-\/](\d{1,2})(?![-\/0-9])',
  );
  static final RegExp _yearlessNamed = _rx(
    r'\b(?:on|dated|dt\.?)\s+(\d{1,2})[-\s]?([A-Za-z]{3})[A-Za-z]*'
    r'(?![-\/\s,]*\d)',
  );

  /// A date introduced like this is not when the transaction happened.
  static final RegExp _otherDate = _rx(
    r'\b(?:value\s*date|due\s*(?:date|by|on)?|statement\s*(?:date|dated)?|'
    r'valid\s*(?:till|until|upto|thru)|expir\w*|before|by)\s*[:\-]?\s*$',
  );

  /// Parses `dd-MM-yy`, `dd/MM/yyyy`, `yyyy-MM-dd`, `dd-MMM-yy`,
  /// `dd/MMM/yyyy`, `ddMMMyy` and `dd MMM yyyy` into a local calendar date.
  DateTime? parseLocalDate(String text) =>
      _dated(text, skipOtherDates: false).firstOrNull?.local;

  MessageDate extract(String text, DateTime receivedUtc) {
    final receivedLocal = receivedUtc.add(localOffset);
    final dated = _dated(text, skipOtherDates: true);
    final yearless = _yearless(text, receivedLocal);
    final firstDated = dated.firstOrNull;
    final firstYearless = yearless.firstOrNull;

    if (firstDated == null ||
        (firstYearless != null && firstYearless.start < firstDated.start)) {
      if (firstYearless == null) return MessageDate(utc: receivedUtc);
      final local = firstYearless.local;
      if (local == null) {
        return MessageDate(utc: receivedUtc, implausible: true);
      }
      return _placed(local, false, receivedUtc, yearInferred: true);
    }
    return _placed(firstDated.local, firstDated.hasTime, receivedUtc);
  }

  MessageDate _placed(
    DateTime local,
    bool hasTime,
    DateTime receivedUtc, {
    bool yearInferred = false,
  }) {
    final receivedLocal = receivedUtc.add(localOffset);
    final sameDay =
        local.year == receivedLocal.year &&
        local.month == receivedLocal.month &&
        local.day == receivedLocal.day;
    if (!hasTime && sameDay) {
      return MessageDate(
        utc: receivedUtc,
        fromMessage: true,
        yearInferred: yearInferred,
      );
    }
    final utc =
        (hasTime ? local : DateTime.utc(local.year, local.month, local.day, 12))
            .subtract(localOffset);
    if (utc.isAfter(receivedUtc.add(const Duration(days: 1))) ||
        utc.isBefore(receivedUtc.subtract(oldest))) {
      return MessageDate(utc: receivedUtc, implausible: true);
    }
    return MessageDate(
      utc: utc,
      dateOnly: !hasTime,
      fromMessage: true,
      yearInferred: yearInferred,
    );
  }

  bool _isOtherDate(String text, int start) =>
      _otherDate.hasMatch(text.substring(start < 24 ? 0 : start - 24, start));

  List<({int start, DateTime local, bool hasTime})> _dated(
    String text, {
    required bool skipOtherDates,
  }) {
    final found = <({int start, DateTime local, bool hasTime})>[];
    void add(RegExpMatch match, int year, int month, int day) {
      if (month < 1 || month > 12 || day < 1 || day > 31) return;
      if (skipOtherDates && _isOtherDate(text, match.start)) return;
      final hour = int.tryParse(match.group(4) ?? '');
      final minute = int.tryParse(match.group(5) ?? '');
      final second = int.tryParse(match.group(6) ?? '') ?? 0;
      final hasTime =
          hour != null && minute != null && hour < 24 && minute < 60;
      found.add((
        start: match.start,
        local: DateTime.utc(
          year < 100 ? 2000 + year : year,
          month,
          day,
          hasTime ? hour : 0,
          hasTime ? minute : 0,
          hasTime ? second : 0,
        ),
        hasTime: hasTime,
      ));
    }

    for (final match in _isoDate.allMatches(text)) {
      add(
        match,
        int.parse(match.group(1)!),
        int.parse(match.group(2)!),
        int.parse(match.group(3)!),
      );
    }
    for (final match in _numericDate.allMatches(text)) {
      add(
        match,
        int.parse(match.group(3)!),
        int.parse(match.group(2)!),
        int.parse(match.group(1)!),
      );
    }
    for (final match in _namedDate.allMatches(text)) {
      add(
        match,
        int.parse(match.group(3)!),
        _months.indexOf(match.group(2)!.toLowerCase()) + 1,
        int.parse(match.group(1)!),
      );
    }
    return found..sort((a, b) => a.start.compareTo(b.start));
  }

  /// Dates written without a year, such as `On 29-11`. [local] is null when
  /// no year or more than one year puts the date in the accepted window.
  List<({int start, DateTime? local})> _yearless(
    String text,
    DateTime receivedLocal,
  ) {
    final found = <({int start, DateTime? local})>[];
    void add(RegExpMatch match, int month, int day) {
      if (month < 1 || month > 12 || day < 1 || day > 31) return;
      final fitting = [
        for (final year in [receivedLocal.year, receivedLocal.year - 1])
          if (DateTime.utc(year, month, day).month == month &&
              !DateTime.utc(
                year,
                month,
                day,
              ).isAfter(receivedLocal.add(const Duration(days: 1))) &&
              !DateTime.utc(
                year,
                month,
                day,
              ).isBefore(receivedLocal.subtract(yearlessWindow)))
            DateTime.utc(year, month, day),
      ];
      found.add((
        start: match.start,
        local: fitting.length == 1 ? fitting.single : null,
      ));
    }

    for (final match in _yearlessNumeric.allMatches(text)) {
      add(match, int.parse(match.group(2)!), int.parse(match.group(1)!));
    }
    for (final match in _yearlessNamed.allMatches(text)) {
      add(
        match,
        _months.indexOf(match.group(2)!.toLowerCase()) + 1,
        int.parse(match.group(1)!),
      );
    }
    return found..sort((a, b) => a.start.compareTo(b.start));
  }
}
