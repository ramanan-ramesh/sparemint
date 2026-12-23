import '../../../core/json.dart';
import 'billing_cycle.dart';
import 'instrument_identifier.dart';

class CreditCard {
  const CreditCard({
    required this.id,
    required this.name,
    required this.currency,
    required this.createdAt,
    this.issuer = '',
    this.issuerCode = '',
    this.last4 = '',
    this.maskedNumber = '',
    this.numberEntryMode = AccountNumberEntryMode.lastFour,
    this.outstandingMinor = 0,
    this.balanceStatus = BalanceStatus.known,
    this.creditLimitMinor,
    this.billingCycle = const BillingCycleDetails(),
    this.updatedAt,
    this.isActive = true,
  });

  factory CreditCard.fromJson(Json json) => CreditCard(
    id: json['id'] as String,
    name: json['name'] as String,
    issuer: json['issuer'] as String? ?? '',
    issuerCode: json['issuerCode'] as String? ?? '',
    last4: json['last4'] as String? ?? '',
    maskedNumber: json['maskedNumber'] as String? ?? '',
    numberEntryMode: enumFromJson(
      AccountNumberEntryMode.values,
      json['numberEntryMode'],
      AccountNumberEntryMode.lastFour,
    ),
    currency: json['currency'] as String,
    outstandingMinor: json['outstandingMinor'] as int? ?? 0,
    balanceStatus: enumFromJson(
      BalanceStatus.values,
      json['balanceStatus'],
      BalanceStatus.known,
    ),
    creditLimitMinor: json['creditLimitMinor'] as int?,
    billingCycle: BillingCycleDetails.fromJson(json['billingCycle']),
    createdAt: dateFromJson(json['createdAt'])!,
    updatedAt: dateFromJson(json['updatedAt']),
    isActive: json['isActive'] as bool? ?? true,
  );

  final String id;
  final String name;
  final String issuer;

  /// Stable bank code (lowercase IFSC prefix) from the bank catalogue; empty
  /// for an issuer typed in by hand.
  final String issuerCode;

  /// The identity suffix alerts are matched by. The complete number is
  /// never stored.
  final String last4;

  /// For display only, for example `XXXX XXXX XXXX 1234`.
  final String maskedNumber;
  final AccountNumberEntryMode numberEntryMode;
  final String currency;

  /// Liability owed to the issuer. Purchases, fees and interest raise it;
  /// refunds and bill payments lower it. It moves with every applied event,
  /// also while [balanceStatus] is unknown.
  final int outstandingMinor;
  final BalanceStatus balanceStatus;
  final int? creditLimitMinor;
  final BillingCycleDetails billingCycle;
  final DateTime createdAt;
  final DateTime? updatedAt;

  /// Inactive cards are kept for history but no longer matched to alerts or
  /// counted in totals.
  final bool isActive;

  String get label => last4.isEmpty ? name : '$name ••$last4';

  bool get hasKnownBalance => balanceStatus != BalanceStatus.unknown;

  /// Whether the amount owed belongs in totals.
  bool get countsInTotals => isActive && hasKnownBalance;

  InstrumentIdentifier? get identifier => last4.isEmpty
      ? null
      : InstrumentIdentifier(
          last4: last4,
          entryMode: numberEntryMode,
          masked: maskedNumber.isEmpty
              ? CardNumber.maskLastFour(last4)
              : maskedNumber,
        );

  /// [creditLimitMinor] is replaced only when [replaceCreditLimit] is set,
  /// so that a limit can also be removed.
  CreditCard copyWith({
    String? name,
    String? issuer,
    String? issuerCode,
    InstrumentIdentifier? identifier,
    int? outstandingMinor,
    BalanceStatus? balanceStatus,
    int? creditLimitMinor,
    bool replaceCreditLimit = false,
    BillingCycleDetails? billingCycle,
    DateTime? updatedAt,
    bool? isActive,
  }) => CreditCard(
    id: id,
    name: name ?? this.name,
    issuer: issuer ?? this.issuer,
    issuerCode: issuerCode ?? this.issuerCode,
    last4: identifier?.last4 ?? last4,
    maskedNumber: identifier?.masked ?? maskedNumber,
    numberEntryMode: identifier?.entryMode ?? numberEntryMode,
    currency: currency,
    outstandingMinor: outstandingMinor ?? this.outstandingMinor,
    balanceStatus: balanceStatus ?? this.balanceStatus,
    creditLimitMinor: replaceCreditLimit || creditLimitMinor != null
        ? creditLimitMinor
        : this.creditLimitMinor,
    billingCycle: billingCycle ?? this.billingCycle,
    createdAt: createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
    isActive: isActive ?? this.isActive,
  );

  Json toJson() => {
    'id': id,
    'name': name,
    'issuer': issuer,
    'issuerCode': issuerCode,
    'last4': last4,
    'maskedNumber': maskedNumber,
    'numberEntryMode': numberEntryMode.name,
    'currency': currency,
    'outstandingMinor': outstandingMinor,
    'balanceStatus': balanceStatus.name,
    'creditLimitMinor': creditLimitMinor,
    'billingCycle': billingCycle.toJson(),
    'createdAt': dateToJson(createdAt),
    'updatedAt': dateToJson(updatedAt),
    'isActive': isActive,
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
