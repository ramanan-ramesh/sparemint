import '../../../core/json.dart';

enum GoalCategory {
  trip('Trip'),
  purchase('Purchase'),
  vehicle('Vehicle'),
  gadget('Gadget'),
  homeImprovement('Home improvement'),
  emergencyFund('Emergency fund'),
  education('Education'),
  custom('Custom');

  const GoalCategory(this.label);

  final String label;
}

enum ContributionFrequency {
  weekly('Weekly', 52 / 12),
  biweekly('Every two weeks', 26 / 12),
  monthly('Monthly', 1),
  quarterly('Quarterly', 1 / 3),
  yearly('Yearly', 1 / 12);

  const ContributionFrequency(this.label, this.perMonth);

  final String label;

  /// Number of contributions in an average month.
  final double perMonth;
}

/// What the user decided about a goal. The displayed status is derived from
/// this plus progress, target date and planned contributions.
enum GoalLifecycle { active, paused, cancelled, completed }

class FinancialGoal {
  const FinancialGoal({
    required this.id,
    required this.name,
    required this.category,
    required this.currency,
    required this.targetMinor,
    required this.startDate,
    required this.createdAt,
    this.description = '',
    this.targetDate,
    this.frequency = ContributionFrequency.monthly,
    this.plannedContributionMinor = 0,
    this.cashContributedMinor = 0,
    this.cashWithdrawnMinor = 0,
    this.spentMinor = 0,
    this.lifecycle = GoalLifecycle.active,
    this.assumedAnnualReturnPercent,
    this.notes = '',
  });

  factory FinancialGoal.fromJson(Json json) => FinancialGoal(
    id: json['id'] as String,
    name: json['name'] as String,
    description: json['description'] as String? ?? '',
    category: enumFromJson(
      GoalCategory.values,
      json['category'],
      GoalCategory.custom,
    ),
    currency: json['currency'] as String,
    targetMinor: json['targetMinor'] as int,
    targetDate: dateFromJson(json['targetDate']),
    startDate: dateFromJson(json['startDate'])!,
    frequency: enumFromJson(
      ContributionFrequency.values,
      json['frequency'],
      ContributionFrequency.monthly,
    ),
    plannedContributionMinor: json['plannedContributionMinor'] as int? ?? 0,
    cashContributedMinor: json['cashContributedMinor'] as int? ?? 0,
    cashWithdrawnMinor: json['cashWithdrawnMinor'] as int? ?? 0,
    spentMinor: json['spentMinor'] as int? ?? 0,
    lifecycle: enumFromJson(
      GoalLifecycle.values,
      json['lifecycle'],
      GoalLifecycle.active,
    ),
    assumedAnnualReturnPercent: (json['assumedAnnualReturnPercent'] as num?)
        ?.toDouble(),
    notes: json['notes'] as String? ?? '',
    createdAt: dateFromJson(json['createdAt'])!,
  );

  final String id;
  final String name;
  final String description;
  final GoalCategory category;
  final String currency;
  final int targetMinor;
  final DateTime? targetDate;
  final DateTime startDate;
  final ContributionFrequency frequency;
  final int plannedContributionMinor;

  /// Cash earmarked for the goal. A contribution is never an expense.
  final int cashContributedMinor;
  final int cashWithdrawnMinor;

  /// Purchases attributed to the goal. These are expenses, counted once.
  final int spentMinor;
  final GoalLifecycle lifecycle;

  /// Annual return the user explicitly chose for projections. Null means
  /// projections assume no return at all.
  final double? assumedAnnualReturnPercent;
  final String notes;
  final DateTime createdAt;

  int get plannedMonthlyContributionMinor =>
      (plannedContributionMinor * frequency.perMonth).round();

  FinancialGoal copyWith({
    String? name,
    String? description,
    GoalCategory? category,
    int? targetMinor,
    DateTime? targetDate,
    bool clearTargetDate = false,
    DateTime? startDate,
    ContributionFrequency? frequency,
    int? plannedContributionMinor,
    GoalLifecycle? lifecycle,
    double? assumedAnnualReturnPercent,
    bool clearReturnAssumption = false,
    String? notes,
  }) => FinancialGoal(
    id: id,
    name: name ?? this.name,
    description: description ?? this.description,
    category: category ?? this.category,
    currency: currency,
    targetMinor: targetMinor ?? this.targetMinor,
    targetDate: clearTargetDate ? null : targetDate ?? this.targetDate,
    startDate: startDate ?? this.startDate,
    frequency: frequency ?? this.frequency,
    plannedContributionMinor:
        plannedContributionMinor ?? this.plannedContributionMinor,
    cashContributedMinor: cashContributedMinor,
    cashWithdrawnMinor: cashWithdrawnMinor,
    spentMinor: spentMinor,
    lifecycle: lifecycle ?? this.lifecycle,
    assumedAnnualReturnPercent: clearReturnAssumption
        ? null
        : assumedAnnualReturnPercent ?? this.assumedAnnualReturnPercent,
    notes: notes ?? this.notes,
    createdAt: createdAt,
  );

  /// The funding counters are owned by the event processor; the goal service
  /// keeps the stored values when it saves user edits.
  Json toJson() => {
    'id': id,
    'name': name,
    'description': description,
    'category': category.name,
    'currency': currency,
    'targetMinor': targetMinor,
    'targetDate': dateToJson(targetDate),
    'startDate': dateToJson(startDate),
    'frequency': frequency.name,
    'plannedContributionMinor': plannedContributionMinor,
    'cashContributedMinor': cashContributedMinor,
    'cashWithdrawnMinor': cashWithdrawnMinor,
    'spentMinor': spentMinor,
    'lifecycle': lifecycle.name,
    'assumedAnnualReturnPercent': assumedAnnualReturnPercent,
    'notes': notes,
    'createdAt': dateToJson(createdAt),
  };
}

/// Optional line of a goal's budget, for example "Flights" of a trip.
class GoalBudgetItem {
  const GoalBudgetItem({
    required this.id,
    required this.goalId,
    required this.name,
    required this.plannedMinor,
    this.spentMinor = 0,
  });

  factory GoalBudgetItem.fromJson(Json json) => GoalBudgetItem(
    id: json['id'] as String,
    goalId: json['goalId'] as String,
    name: json['name'] as String,
    plannedMinor: json['plannedMinor'] as int,
    spentMinor: json['spentMinor'] as int? ?? 0,
  );

  final String id;
  final String goalId;
  final String name;
  final int plannedMinor;
  final int spentMinor;

  int get remainingMinor => plannedMinor - spentMinor;

  Json toJson() => {
    'id': id,
    'goalId': goalId,
    'name': name,
    'plannedMinor': plannedMinor,
    'spentMinor': spentMinor,
  };
}

/// Savings without a target or deadline that accumulate indefinitely.
class SavingsAllocation {
  const SavingsAllocation({
    required this.id,
    required this.name,
    required this.currency,
    required this.createdAt,
    this.linkedAccountId,
    this.cashContributedMinor = 0,
    this.cashWithdrawnMinor = 0,
    this.notes = '',
  });

  factory SavingsAllocation.fromJson(Json json) => SavingsAllocation(
    id: json['id'] as String,
    name: json['name'] as String,
    currency: json['currency'] as String,
    linkedAccountId: json['linkedAccountId'] as String?,
    cashContributedMinor: json['cashContributedMinor'] as int? ?? 0,
    cashWithdrawnMinor: json['cashWithdrawnMinor'] as int? ?? 0,
    notes: json['notes'] as String? ?? '',
    createdAt: dateFromJson(json['createdAt'])!,
  );

  final String id;
  final String name;
  final String currency;
  final String? linkedAccountId;
  final int cashContributedMinor;
  final int cashWithdrawnMinor;
  final String notes;
  final DateTime createdAt;

  int get cashBalanceMinor => cashContributedMinor - cashWithdrawnMinor;

  Json toJson() => {
    'id': id,
    'name': name,
    'currency': currency,
    'linkedAccountId': linkedAccountId,
    'cashContributedMinor': cashContributedMinor,
    'cashWithdrawnMinor': cashWithdrawnMinor,
    'notes': notes,
    'createdAt': dateToJson(createdAt),
  };
}
