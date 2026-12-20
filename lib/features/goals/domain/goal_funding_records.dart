import '../../../core/json.dart';

enum FundingOwnerType { goal, savings }

/// A goal or a general savings allocation that money can be set aside for.
class FundingOwner {
  const FundingOwner.goal(this.id) : type = FundingOwnerType.goal;

  const FundingOwner.savings(this.id) : type = FundingOwnerType.savings;

  const FundingOwner(this.type, this.id);

  final FundingOwnerType type;
  final String id;

  String? get goalId => type == FundingOwnerType.goal ? id : null;

  String? get savingsAllocationId =>
      type == FundingOwnerType.savings ? id : null;

  bool matches(Json json) =>
      json['ownerType'] == type.name && json['ownerId'] == id;
}

enum GoalContributionKind {
  cashContribution(1),
  cashWithdrawal(-1),
  investmentContribution(1),
  investmentWithdrawal(-1);

  const GoalContributionKind(this.sign);

  /// +1 when the movement adds funding, -1 when it removes funding.
  final int sign;
}

/// One contribution to, or withdrawal from, a goal or savings allocation.
/// Kept for funding history and contribution-rate calculations.
class GoalContribution {
  const GoalContribution({
    required this.id,
    required this.owner,
    required this.kind,
    required this.amountMinor,
    required this.currency,
    required this.occurredAt,
    this.holdingId,
    this.note = '',
  });

  factory GoalContribution.fromJson(Json json) => GoalContribution(
    id: json['id'] as String,
    owner: FundingOwner(
      enumFromJson(
        FundingOwnerType.values,
        json['ownerType'],
        FundingOwnerType.goal,
      ),
      json['ownerId'] as String,
    ),
    kind: enumFromJson(
      GoalContributionKind.values,
      json['kind'],
      GoalContributionKind.cashContribution,
    ),
    amountMinor: json['amountMinor'] as int,
    currency: json['currency'] as String,
    occurredAt: dateFromJson(json['occurredAt'])!,
    holdingId: json['holdingId'] as String?,
    note: json['note'] as String? ?? '',
  );

  /// Id of the record written for the financial event [fingerprint].
  static String idForEvent(String fingerprint) => 'evt-$fingerprint';

  final String id;
  final FundingOwner owner;
  final GoalContributionKind kind;
  final int amountMinor;
  final String currency;
  final DateTime occurredAt;
  final String? holdingId;
  final String note;

  int get signedAmountMinor => amountMinor * kind.sign;

  Json toJson() => {
    'id': id,
    'ownerType': owner.type.name,
    'ownerId': owner.id,
    'kind': kind.name,
    'amountMinor': amountMinor,
    'currency': currency,
    'occurredAt': dateToJson(occurredAt),
    'holdingId': holdingId,
    'note': note,
  };
}

enum AllocationBasis { percentage, units }

/// Links an investment holding, or an identifiable part of it, to exactly
/// one goal or savings allocation.
class GoalAllocation {
  const GoalAllocation({
    required this.id,
    required this.owner,
    required this.holdingId,
    required this.basis,
    required this.value,
    required this.createdAt,
  });

  factory GoalAllocation.fromJson(Json json) => GoalAllocation(
    id: json['id'] as String,
    owner: FundingOwner(
      enumFromJson(
        FundingOwnerType.values,
        json['ownerType'],
        FundingOwnerType.goal,
      ),
      json['ownerId'] as String,
    ),
    holdingId: json['holdingId'] as String,
    basis: enumFromJson(
      AllocationBasis.values,
      json['basis'],
      AllocationBasis.percentage,
    ),
    value: (json['value'] as num).toDouble(),
    createdAt: dateFromJson(json['createdAt'])!,
  );

  final String id;
  final FundingOwner owner;
  final String holdingId;
  final AllocationBasis basis;

  /// Percent of the holding (0-100) or a number of units, per [basis].
  final double value;
  final DateTime createdAt;

  /// Share of the holding owned by this allocation, between 0 and 1.
  double fractionOf(double holdingUnits) {
    final fraction = switch (basis) {
      AllocationBasis.percentage => value / 100,
      AllocationBasis.units => holdingUnits <= 0 ? 0.0 : value / holdingUnits,
    };
    return fraction.clamp(0.0, 1.0).toDouble();
  }

  GoalAllocation copyWith({double? value}) => GoalAllocation(
    id: id,
    owner: owner,
    holdingId: holdingId,
    basis: basis,
    value: value ?? this.value,
    createdAt: createdAt,
  );

  Json toJson() => {
    'id': id,
    'ownerType': owner.type.name,
    'ownerId': owner.id,
    'holdingId': holdingId,
    'basis': basis.name,
    'value': value,
    'createdAt': dateToJson(createdAt),
  };
}

/// Current figures of a holding as needed to value goal allocations. The
/// investment feature provides them; goals never store investment values.
class HoldingValue {
  const HoldingValue({
    required this.holdingId,
    required this.name,
    required this.currency,
    required this.units,
    required this.currentValueMinor,
    required this.costBasisMinor,
  });

  final String holdingId;
  final String name;
  final String currency;
  final double units;
  final int currentValueMinor;
  final int costBasisMinor;
}
