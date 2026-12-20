/// Calendar period keys used by aggregates: `yyyy-MM-dd`, `yyyy-MM`, `yyyy`
/// and `yyyy-Qn`. All helpers are pure string and integer arithmetic.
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

  static DateTime monthStart(String monthKey) => DateTime.utc(
    int.parse(monthKey.substring(0, 4)),
    int.parse(monthKey.substring(5, 7)),
  );

  static List<String> daysOfMonth(String monthKey) {
    final start = monthStart(monthKey);
    final days = DateTime.utc(start.year, start.month + 1, 0).day;
    return [for (var day = 1; day <= days; day++) '$monthKey-${_two(day)}'];
  }

  static String quarterKey(String monthKey) {
    final month = int.parse(monthKey.substring(5, 7));
    return '${yearOfMonth(monthKey)}-Q${(month - 1) ~/ 3 + 1}';
  }

  static List<String> monthsOfQuarter(String quarterKey) {
    final year = quarterKey.substring(0, 4);
    final quarter = int.parse(quarterKey.substring(6));
    return [
      for (var i = 0; i < 3; i++) '$year-${_two((quarter - 1) * 3 + 1 + i)}',
    ];
  }

  static String previousQuarter(String quarterKey) {
    final year = int.parse(quarterKey.substring(0, 4));
    final quarter = int.parse(quarterKey.substring(6));
    return quarter == 1 ? '${year - 1}-Q4' : '$year-Q${quarter - 1}';
  }
}
