import 'dart:math' as math;

import '../../../core/json.dart';

enum InvestmentType {
  mutualFund('Mutual fund'),
  stock('Stock'),
  fixedDeposit('Fixed deposit'),
  bond('Bond'),
  gold('Gold'),
  retirement('Retirement fund'),
  other('Other');

  const InvestmentType(this.label);

  final String label;
}

/// One investment holding. The same holding serves independent investments
/// and investments linked to goals; linking never copies it.
class InvestmentHolding {
  const InvestmentHolding({
    required this.id,
    required this.name,
    required this.type,
    required this.currency,
    required this.createdAt,
    this.units = 0,
    this.costBasisMinor = 0,
    this.currentValueMinor = 0,
    this.valuationDate,
    this.contributedMinor = 0,
    this.withdrawnMinor = 0,
    this.realizedGainMinor = 0,
    this.dividendsCashMinor = 0,
    this.dividendsReinvestedMinor = 0,
    this.lastDividendDate,
    this.dividendAccountId,
    this.notes = '',
  });

  factory InvestmentHolding.fromJson(Json json) => InvestmentHolding(
    id: json['id'] as String,
    name: json['name'] as String,
    type: enumFromJson(
      InvestmentType.values,
      json['type'],
      InvestmentType.other,
    ),
    currency: json['currency'] as String,
    units: (json['units'] as num? ?? 0).toDouble(),
    costBasisMinor: json['costBasisMinor'] as int? ?? 0,
    currentValueMinor: json['currentValueMinor'] as int? ?? 0,
    valuationDate: dateFromJson(json['valuationDate']),
    contributedMinor: json['contributedMinor'] as int? ?? 0,
    withdrawnMinor: json['withdrawnMinor'] as int? ?? 0,
    realizedGainMinor: json['realizedGainMinor'] as int? ?? 0,
    dividendsCashMinor: json['dividendsCashMinor'] as int? ?? 0,
    dividendsReinvestedMinor: json['dividendsReinvestedMinor'] as int? ?? 0,
    lastDividendDate: dateFromJson(json['lastDividendDate']),
    dividendAccountId: json['dividendAccountId'] as String?,
    notes: json['notes'] as String? ?? '',
    createdAt: dateFromJson(json['createdAt'])!,
  );

  final String id;
  final String name;
  final InvestmentType type;
  final String currency;

  /// Units held. Zero for holdings that are tracked by value only.
  final double units;

  /// Contributed capital of what is still held (average cost).
  final int costBasisMinor;

  /// Latest known market value.
  final int currentValueMinor;
  final DateTime? valuationDate;

  /// Lifetime contributions and redemption proceeds.
  final int contributedMinor;
  final int withdrawnMinor;
  final int realizedGainMinor;
  final int dividendsCashMinor;
  final int dividendsReinvestedMinor;
  final DateTime? lastDividendDate;

  /// Bank account that receives cash dividends.
  final String? dividendAccountId;
  final String notes;
  final DateTime createdAt;

  /// Appreciation of what is held. Not income until it is realised.
  int get unrealizedGainMinor => currentValueMinor - costBasisMinor;

  /// Unrealised gain + realised gain + cash dividends. Reinvested dividends
  /// are part of the current value and are therefore not added again.
  int get totalReturnMinor =>
      unrealizedGainMinor + realizedGainMinor + dividendsCashMinor;

  double? get returnPercent =>
      contributedMinor <= 0 ? null : totalReturnMinor / contributedMinor * 100;

  InvestmentHolding copyWith({
    String? name,
    InvestmentType? type,
    double? units,
    int? costBasisMinor,
    int? currentValueMinor,
    DateTime? valuationDate,
    int? contributedMinor,
    int? withdrawnMinor,
    int? realizedGainMinor,
    int? dividendsCashMinor,
    int? dividendsReinvestedMinor,
    DateTime? lastDividendDate,
    String? dividendAccountId,
    bool clearDividendAccount = false,
    String? notes,
  }) => InvestmentHolding(
    id: id,
    name: name ?? this.name,
    type: type ?? this.type,
    currency: currency,
    units: units ?? this.units,
    costBasisMinor: costBasisMinor ?? this.costBasisMinor,
    currentValueMinor: currentValueMinor ?? this.currentValueMinor,
    valuationDate: valuationDate ?? this.valuationDate,
    contributedMinor: contributedMinor ?? this.contributedMinor,
    withdrawnMinor: withdrawnMinor ?? this.withdrawnMinor,
    realizedGainMinor: realizedGainMinor ?? this.realizedGainMinor,
    dividendsCashMinor: dividendsCashMinor ?? this.dividendsCashMinor,
    dividendsReinvestedMinor:
        dividendsReinvestedMinor ?? this.dividendsReinvestedMinor,
    lastDividendDate: lastDividendDate ?? this.lastDividendDate,
    dividendAccountId: clearDividendAccount
        ? null
        : dividendAccountId ?? this.dividendAccountId,
    notes: notes ?? this.notes,
    createdAt: createdAt,
  );

  Json toJson() => {
    'id': id,
    'name': name,
    'type': type.name,
    'currency': currency,
    'units': units,
    'costBasisMinor': costBasisMinor,
    'currentValueMinor': currentValueMinor,
    'valuationDate': dateToJson(valuationDate),
    'contributedMinor': contributedMinor,
    'withdrawnMinor': withdrawnMinor,
    'realizedGainMinor': realizedGainMinor,
    'dividendsCashMinor': dividendsCashMinor,
    'dividendsReinvestedMinor': dividendsReinvestedMinor,
    'lastDividendDate': dateToJson(lastDividendDate),
    'dividendAccountId': dividendAccountId,
    'notes': notes,
    'createdAt': dateToJson(createdAt),
  };
}

/// Value of a holding on one day. At most one per holding and day.
class InvestmentValuation {
  const InvestmentValuation({
    required this.holdingId,
    required this.date,
    required this.valueMinor,
    required this.units,
  });

  factory InvestmentValuation.fromJson(Json json) => InvestmentValuation(
    holdingId: json['holdingId'] as String,
    date: dateFromJson(json['date'])!,
    valueMinor: json['valueMinor'] as int,
    units: (json['units'] as num? ?? 0).toDouble(),
  );

  final String holdingId;
  final DateTime date;
  final int valueMinor;
  final double units;

  String get id => '${holdingId}_${date.toIso8601String().substring(0, 10)}';

  Json toJson() => {
    'id': id,
    'holdingId': holdingId,
    'date': dateToJson(date),
    'valueMinor': valueMinor,
    'units': units,
  };
}

/// A dividend of a holding: when, how much, and where it went.
class InvestmentDividend {
  const InvestmentDividend({
    required this.id,
    required this.holdingId,
    required this.date,
    required this.amountMinor,
    required this.reinvested,
    this.accountId,
    this.unitsAdded = 0,
  });

  factory InvestmentDividend.fromJson(Json json) => InvestmentDividend(
    id: json['id'] as String,
    holdingId: json['holdingId'] as String,
    date: dateFromJson(json['date'])!,
    amountMinor: json['amountMinor'] as int,
    reinvested: json['reinvested'] as bool? ?? false,
    accountId: json['accountId'] as String?,
    unitsAdded: (json['unitsAdded'] as num? ?? 0).toDouble(),
  );

  /// Fingerprint of the dividend's financial event.
  final String id;
  final String holdingId;
  final DateTime date;
  final int amountMinor;
  final bool reinvested;

  /// Bank account that received a cash dividend.
  final String? accountId;
  final double unitsAdded;

  Json toJson() => {
    'id': id,
    'holdingId': holdingId,
    'date': dateToJson(date),
    'amountMinor': amountMinor,
    'reinvested': reinvested,
    'accountId': accountId,
    'unitsAdded': unitsAdded,
  };
}

class Redemption {
  const Redemption({
    required this.holding,
    required this.fraction,
    required this.unitsRedeemed,
    required this.gainMinor,
  });

  final InvestmentHolding holding;

  /// Share of the holding that was redeemed, between 0 and 1.
  final double fraction;
  final double unitsRedeemed;

  /// Proceeds minus the average cost of the redeemed part.
  final int gainMinor;
}

/// Pure arithmetic of holding movements, using the average cost method.
class InvestmentMath {
  const InvestmentMath._();

  /// Buying adds to units, cost basis and value. When units are known the
  /// purchase price also revalues the whole holding.
  static InvestmentHolding contribute(
    InvestmentHolding holding,
    int amountMinor, {
    double? units,
    required DateTime at,
  }) {
    final totalUnits = holding.units + (units ?? 0);
    final value = units != null && units > 0
        ? (amountMinor / units * totalUnits).round()
        : holding.currentValueMinor + amountMinor;
    return holding.copyWith(
      units: totalUnits,
      costBasisMinor: holding.costBasisMinor + amountMinor,
      currentValueMinor: value,
      valuationDate: at,
      contributedMinor: holding.contributedMinor + amountMinor,
    );
  }

  /// Selling removes the same share of units and cost basis. The realised
  /// gain is the proceeds minus the cost of that share.
  static Redemption redeem(
    InvestmentHolding holding,
    int proceedsMinor, {
    double? units,
    required DateTime at,
  }) {
    final byUnits = units != null && units > 0 && holding.units > 0;
    final rawFraction = byUnits
        ? units / holding.units
        : holding.currentValueMinor <= 0
        ? 1.0
        : proceedsMinor / holding.currentValueMinor;
    final fraction = rawFraction.clamp(0.0, 1.0).toDouble();
    final unitsRedeemed = byUnits
        ? math.min(units, holding.units)
        : holding.units * fraction;
    final costRemoved = (holding.costBasisMinor * fraction).round();
    final gain = proceedsMinor - costRemoved;
    final remainingUnits = math.max(0.0, holding.units - unitsRedeemed);
    final value = byUnits
        ? (proceedsMinor / unitsRedeemed * remainingUnits).round()
        : math.max(0, holding.currentValueMinor - proceedsMinor);
    return Redemption(
      fraction: fraction,
      unitsRedeemed: unitsRedeemed,
      gainMinor: gain,
      holding: holding.copyWith(
        units: remainingUnits,
        costBasisMinor: holding.costBasisMinor - costRemoved,
        currentValueMinor: value,
        valuationDate: at,
        withdrawnMinor: holding.withdrawnMinor + proceedsMinor,
        realizedGainMinor: holding.realizedGainMinor + gain,
      ),
    );
  }

  /// A cash dividend leaves the holding untouched; the money goes to the
  /// bank. A reinvested dividend enlarges the holding without adding
  /// contributed capital, so it shows up as return exactly once.
  static InvestmentHolding dividend(
    InvestmentHolding holding,
    int amountMinor, {
    required bool reinvested,
    double unitsAdded = 0,
    required DateTime at,
  }) => reinvested
      ? holding.copyWith(
          units: holding.units + unitsAdded,
          currentValueMinor: holding.currentValueMinor + amountMinor,
          valuationDate: at,
          dividendsReinvestedMinor:
              holding.dividendsReinvestedMinor + amountMinor,
          lastDividendDate: at,
        )
      : holding.copyWith(
          dividendsCashMinor: holding.dividendsCashMinor + amountMinor,
          lastDividendDate: at,
        );
}
