/// Calendar period keys used by aggregates: `yyyy-MM-dd`, `yyyy-MM` and
/// `yyyy`. All helpers are pure string and integer arithmetic.
class Period {
  const Period._();

  static String _two(int value) => value.toString().padLeft(2, '0');

  static String dayKey(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-${_two(date.month)}-${_two(date.day)}';

  static String monthKey(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-${_two(date.month)}';

  static String monthOfDay(String dayKey) => dayKey.substring(0, 7);

  static String yearOfMonth(String monthKey) => monthKey.substring(0, 4);

  static int _monthIndex(String monthKey) =>
      int.parse(monthKey.substring(0, 4)) * 12 +
      int.parse(monthKey.substring(5, 7)) -
      1;

  static String _fromMonthIndex(int index) =>
      '${(index ~/ 12).toString().padLeft(4, '0')}-${_two(index % 12 + 1)}';

  static String addMonths(String monthKey, int delta) =>
      _fromMonthIndex(_monthIndex(monthKey) + delta);

  static int monthsBetween(String fromMonth, String toMonth) =>
      _monthIndex(toMonth) - _monthIndex(fromMonth);

  /// The [count] months ending with [endMonth], oldest first.
  static List<String> lastMonths(String endMonth, int count) => [
    for (var i = count - 1; i >= 0; i--) addMonths(endMonth, -i),
  ];

  static List<String> monthsOfYear(String year) => [
    for (var month = 1; month <= 12; month++) '$year-${_two(month)}',
  ];
}
