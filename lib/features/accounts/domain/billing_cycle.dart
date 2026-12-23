import 'package:equatable/equatable.dart';

import '../../../core/json.dart';

/// When a credit card bills and when its payment is due. Days are days of
/// the month, 1 to 31; in a shorter month the last day stands in. Dates are
/// calendar days at UTC midnight.
class BillingCycleDetails extends Equatable {
  const BillingCycleDetails({
    this.statementDay,
    this.paymentDueDay,
    this.nextPaymentDueDate,
    this.cycleStartDate,
    this.cycleEndDate,
  });

  factory BillingCycleDetails.fromJson(Object? json) {
    if (json is! Map) return const BillingCycleDetails();
    return BillingCycleDetails(
      statementDay: _day(json['statementDay']),
      paymentDueDay: _day(json['paymentDueDay']),
      nextPaymentDueDate: dateFromJson(json['nextPaymentDueDate']),
      cycleStartDate: dateFromJson(json['cycleStartDate']),
      cycleEndDate: dateFromJson(json['cycleEndDate']),
    );
  }

  static int? _day(Object? value) =>
      value is int && value >= 1 && value <= 31 ? value : null;

  final int? statementDay;
  final int? paymentDueDay;

  /// Actual dates from the issuer, preferred over the configured days.
  final DateTime? nextPaymentDueDate;
  final DateTime? cycleStartDate;
  final DateTime? cycleEndDate;

  bool get isConfigured => statementDay != null && paymentDueDay != null;

  /// The first statement day on or after [day].
  DateTime? nextStatementDate(DateTime day) {
    final end = cycleEndDate;
    if (end != null && !end.isBefore(_dateOnly(day))) return end;
    return statementDay == null ? null : _nextOccurrence(statementDay!, day);
  }

  /// The first payment due day on or after [day].
  DateTime? nextDueDate(DateTime day) {
    final actual = nextPaymentDueDate;
    if (actual != null && !actual.isBefore(_dateOnly(day))) return actual;
    return paymentDueDay == null ? null : _nextOccurrence(paymentDueDay!, day);
  }

  /// Days between a statement and the payment that settles it.
  int? get daysToPay {
    if (!isConfigured) return null;
    final gap = paymentDueDay! - statementDay!;
    return gap > 0 ? gap : gap + 30;
  }

  static DateTime _dateOnly(DateTime day) =>
      DateTime.utc(day.year, day.month, day.day);

  static DateTime _inMonth(int year, int month, int day) {
    final lastDay = DateTime.utc(year, month + 1, 0).day;
    return DateTime.utc(year, month, day > lastDay ? lastDay : day);
  }

  static DateTime _nextOccurrence(int dayOfMonth, DateTime from) {
    final today = _dateOnly(from);
    final thisMonth = _inMonth(today.year, today.month, dayOfMonth);
    return thisMonth.isBefore(today)
        ? _inMonth(today.year, today.month + 1, dayOfMonth)
        : thisMonth;
  }

  Json toJson() => {
    'statementDay': statementDay,
    'paymentDueDay': paymentDueDay,
    'nextPaymentDueDate': dateToJson(nextPaymentDueDate),
    'cycleStartDate': dateToJson(cycleStartDate),
    'cycleEndDate': dateToJson(cycleEndDate),
    'isConfigured': isConfigured,
  };

  @override
  List<Object?> get props => [
    statementDay,
    paymentDueDay,
    nextPaymentDueDate,
    cycleStartDate,
    cycleEndDate,
  ];
}
