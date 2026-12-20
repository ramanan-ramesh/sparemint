import 'goal_funding_records.dart';

class GoalValidationException implements Exception {
  const GoalValidationException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Guards the rule that no part of a holding is owned by more than one goal
/// or savings allocation.
class AllocationRules {
  const AllocationRules._();

  static const double _tolerance = 1e-9;

  static double allocatedFraction(
    Iterable<GoalAllocation> allocations,
    double holdingUnits,
  ) => allocations.fold(
    0.0,
    (sum, allocation) => sum + _rawFraction(allocation, holdingUnits),
  );

  static double _rawFraction(GoalAllocation allocation, double holdingUnits) =>
      switch (allocation.basis) {
        AllocationBasis.percentage => allocation.value / 100,
        AllocationBasis.units =>
          holdingUnits <= 0 ? double.infinity : allocation.value / holdingUnits,
      };

  /// Throws when [candidate] together with the [others] already linked to
  /// the same holding would claim more than the whole holding.
  static void ensureAvailable({
    required Iterable<GoalAllocation> others,
    required GoalAllocation candidate,
    required double holdingUnits,
  }) {
    if (candidate.value <= 0) {
      throw const GoalValidationException('Allocate more than zero.');
    }
    if (candidate.basis == AllocationBasis.units && holdingUnits <= 0) {
      throw const GoalValidationException(
        'This holding has no units. Link it by percentage instead.',
      );
    }
    final taken = allocatedFraction(others, holdingUnits);
    final wanted = _rawFraction(candidate, holdingUnits);
    if (taken + wanted > 1 + _tolerance) {
      final free = ((1 - taken) * 100).clamp(0, 100).toStringAsFixed(1);
      throw GoalValidationException(
        'Only $free% of this holding is not yet allocated to another goal.',
      );
    }
  }

  /// Throws when the [allocations] of a holding no longer fit into it, for
  /// example after units were redeemed.
  static void ensureConsistent(
    Iterable<GoalAllocation> allocations,
    double holdingUnits,
  ) {
    if (allocatedFraction(allocations, holdingUnits) > 1 + _tolerance) {
      throw const GoalValidationException(
        'Goal allocations would exceed the remaining holding. Redeem from a '
        'goal allocation or reduce the allocations first.',
      );
    }
  }
}
