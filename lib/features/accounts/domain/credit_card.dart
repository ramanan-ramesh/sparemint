import '../../../core/json.dart';

class CreditCard {
  const CreditCard({
    required this.id,
    required this.name,
    required this.currency,
    required this.createdAt,
    this.issuer = '',
    this.last4 = '',
    this.outstandingMinor = 0,
    this.creditLimitMinor,
  });

  factory CreditCard.fromJson(Json json) => CreditCard(
    id: json['id'] as String,
    name: json['name'] as String,
    issuer: json['issuer'] as String? ?? '',
    last4: json['last4'] as String? ?? '',
    currency: json['currency'] as String,
    outstandingMinor: json['outstandingMinor'] as int? ?? 0,
    creditLimitMinor: json['creditLimitMinor'] as int?,
    createdAt: dateFromJson(json['createdAt'])!,
  );

  final String id;
  final String name;
  final String issuer;
  final String last4;
  final String currency;

  /// Liability owed to the issuer. Purchases, fees and interest raise it;
  /// refunds and bill payments lower it.
  final int outstandingMinor;
  final int? creditLimitMinor;
  final DateTime createdAt;

  String get label => last4.isEmpty ? name : '$name ••$last4';

  CreditCard copyWith({
    String? name,
    String? issuer,
    String? last4,
    int? outstandingMinor,
    int? creditLimitMinor,
  }) => CreditCard(
    id: id,
    name: name ?? this.name,
    issuer: issuer ?? this.issuer,
    last4: last4 ?? this.last4,
    currency: currency,
    outstandingMinor: outstandingMinor ?? this.outstandingMinor,
    creditLimitMinor: creditLimitMinor ?? this.creditLimitMinor,
    createdAt: createdAt,
  );

  Json toJson() => {
    'id': id,
    'name': name,
    'issuer': issuer,
    'last4': last4,
    'currency': currency,
    'outstandingMinor': outstandingMinor,
    'creditLimitMinor': creditLimitMinor,
    'createdAt': dateToJson(createdAt),
  };
}

enum StatementStatus { open, partiallyPaid, paid, overdue }

/// A billing-cycle statement. It is tracked separately from purchases (which
/// build the liability) and from bill payments (which settle it).
class CreditCardStatement {
  const CreditCardStatement({
    required this.id,
    required this.creditCardId,
    required this.statementDate,
    required this.dueDate,
    required this.totalDueMinor,
    required this.currency,
    this.minimumDueMinor = 0,
    this.paidMinor = 0,
  });

  factory CreditCardStatement.fromJson(Json json) => CreditCardStatement(
    id: json['id'] as String,
    creditCardId: json['creditCardId'] as String,
    statementDate: dateFromJson(json['statementDate'])!,
    dueDate: dateFromJson(json['dueDate'])!,
    totalDueMinor: json['totalDueMinor'] as int,
    minimumDueMinor: json['minimumDueMinor'] as int? ?? 0,
    paidMinor: json['paidMinor'] as int? ?? 0,
    currency: json['currency'] as String,
  );

  final String id;
  final String creditCardId;
  final DateTime statementDate;
  final DateTime dueDate;
  final int totalDueMinor;
  final int minimumDueMinor;

  /// Sum of the bill payments settled against this statement.
  final int paidMinor;
  final String currency;

  int get remainingMinor =>
      paidMinor >= totalDueMinor ? 0 : totalDueMinor - paidMinor;

  bool get isSettled => paidMinor >= totalDueMinor;

  StatementStatus statusAt(DateTime nowUtc) {
    if (isSettled) return StatementStatus.paid;
    final requiredByDueDate = minimumDueMinor > 0
        ? minimumDueMinor
        : totalDueMinor;
    if (nowUtc.isAfter(dueDate) && paidMinor < requiredByDueDate) {
      return StatementStatus.overdue;
    }
    return paidMinor > 0 ? StatementStatus.partiallyPaid : StatementStatus.open;
  }

  Json toJson() => {
    'id': id,
    'creditCardId': creditCardId,
    'statementDate': dateToJson(statementDate),
    'dueDate': dateToJson(dueDate),
    'totalDueMinor': totalDueMinor,
    'minimumDueMinor': minimumDueMinor,
    'paidMinor': paidMinor,
    'currency': currency,
  };
}
