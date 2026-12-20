import '../../../core/clock.dart';
import '../../../core/id_generator.dart';
import '../../../core/money.dart';
import '../../../core/storage/document_store.dart';
import '../../events/application/financial_event_processor.dart';
import '../../events/domain/financial_event_index_entry.dart';
import '../../events/domain/financial_event_type.dart';
import '../data/goal_repository.dart';
import '../domain/allocation_rules.dart';
import '../domain/financial_goal.dart';
import '../domain/goal_funding.dart';
import '../domain/goal_funding_records.dart';
import '../domain/goal_projection.dart';
import '../domain/goal_status.dart';

/// Supplies the current value of investment holdings so that goals can
/// value their linked allocations without owning investment data.
abstract class HoldingValueSource {
  Future<Map<String, HoldingValue>> holdingValues(StoreReader reader);
}

class NoHoldings implements HoldingValueSource {
  const NoHoldings();

  @override
  Future<Map<String, HoldingValue>> holdingValues(StoreReader reader) async =>
      const {};
}

class GoalSnapshot {
  const GoalSnapshot({
    required this.goal,
    required this.funding,
    required this.projection,
    required this.status,
    required this.budget,
    required this.contributions,
  });

  final FinancialGoal goal;
  final GoalFunding funding;
  final GoalProjection projection;
  final GoalStatus status;
  final BudgetBreakdown budget;
  final List<GoalContribution> contributions;
}

class BalancePoint {
  const BalancePoint(this.at, this.contributedMinor);

  final DateTime at;

  /// Net contributions up to and including [at].
  final int contributedMinor;
}

class SavingsSnapshot {
  SavingsSnapshot({
    required this.allocation,
    required this.linkedInvestments,
    required this.contributions,
  });

  final SavingsAllocation allocation;
  final List<LinkedInvestmentValue> linkedInvestments;
  final List<GoalContribution> contributions;

  int get cashBalanceMinor => allocation.cashBalanceMinor;

  int get investmentValueMinor =>
      linkedInvestments.fold(0, (sum, item) => sum + item.marketValueMinor);

  int get investmentContributionsMinor =>
      linkedInvestments.fold(0, (sum, item) => sum + item.costBasisMinor);

  /// Growth of linked investments, shown apart from contributions.
  int get investmentReturnsMinor =>
      investmentValueMinor - investmentContributionsMinor;

  int get contributedMinor => cashBalanceMinor + investmentContributionsMinor;

  int get balanceMinor => cashBalanceMinor + investmentValueMinor;

  /// Running total of net contributions, oldest first.
  List<BalancePoint> get history {
    var total = 0;
    return [
      for (final contribution in contributions)
        BalancePoint(
          contribution.occurredAt,
          total += contribution.signedAmountMinor,
        ),
    ];
  }
}

class GoalsOverview {
  const GoalsOverview({required this.goals, required this.savings});

  final List<GoalSnapshot> goals;
  final List<SavingsSnapshot> savings;

  /// General savings balance per currency.
  Map<String, int> get savingsBalanceByCurrency {
    final totals = <String, int>{};
    for (final snapshot in savings) {
      final currency = snapshot.allocation.currency;
      totals[currency] = (totals[currency] ?? 0) + snapshot.balanceMinor;
    }
    return totals;
  }
}

class GoalService {
  GoalService({
    required this._store,
    required this._repository,
    required this._processor,
    required this._clock,
    required this._ids,
    this._holdings = const NoHoldings(),
  });

  final DocumentStore _store;
  final GoalRepository _repository;
  final FinancialEventProcessor _processor;
  final Clock _clock;
  final IdGenerator _ids;
  final HoldingValueSource _holdings;

  // ---------------------------------------------------------------- goals

  Future<FinancialGoal> createGoal({
    required String name,
    required GoalCategory category,
    required int targetMinor,
    required String currency,
    String description = '',
    DateTime? targetDate,
    DateTime? startDate,
    ContributionFrequency frequency = ContributionFrequency.monthly,
    int plannedContributionMinor = 0,
    double? assumedAnnualReturnPercent,
    String notes = '',
  }) async {
    final now = _clock.nowUtc();
    final goal = FinancialGoal(
      id: _ids.newId('goal-'),
      name: name.trim(),
      description: description.trim(),
      category: category,
      currency: currency,
      targetMinor: targetMinor,
      targetDate: targetDate?.toUtc(),
      startDate: (startDate ?? now).toUtc(),
      frequency: frequency,
      plannedContributionMinor: plannedContributionMinor,
      assumedAnnualReturnPercent: assumedAnnualReturnPercent,
      notes: notes.trim(),
      createdAt: now,
    );
    _validateGoal(goal, const []);
    await _store.runTransaction((tx) async => _repository.putGoal(tx, goal));
    return goal;
  }

  /// Saves user edits. Funding counters always come from the stored goal.
  Future<void> updateGoal(FinancialGoal edited) =>
      _store.runTransaction((tx) async {
        final stored = await _requireGoal(tx, edited.id);
        _validateGoal(
          edited,
          await _repository.budgetItems(reader: tx, goalId: edited.id),
        );
        _repository.putGoal(
          tx,
          FinancialGoal.fromJson({
            ...edited.toJson(),
            'cashContributedMinor': stored.cashContributedMinor,
            'cashWithdrawnMinor': stored.cashWithdrawnMinor,
            'spentMinor': stored.spentMinor,
          }),
        );
      });

  Future<void> setLifecycle(String goalId, GoalLifecycle lifecycle) =>
      _store.runTransaction((tx) async {
        final goal = await _requireGoal(tx, goalId);
        _repository.putGoal(tx, goal.copyWith(lifecycle: lifecycle));
      });

  /// Deletes a goal that holds no money. Funded goals must be emptied or
  /// cancelled instead so that no funding silently disappears.
  Future<void> deleteGoal(String goalId) => _store.runTransaction((tx) async {
    final goal = await _requireGoal(tx, goalId);
    final owner = FundingOwner.goal(goalId);
    final allocations = await _repository.allocations(reader: tx, owner: owner);
    if (goal.cashContributedMinor != goal.cashWithdrawnMinor ||
        goal.spentMinor != 0 ||
        allocations.isNotEmpty) {
      throw const GoalValidationException(
        'This goal still has funding, spending or linked investments. '
        'Withdraw and unlink first, or cancel the goal instead.',
      );
    }
    for (final item in await _repository.budgetItems(
      reader: tx,
      goalId: goalId,
    )) {
      _repository.deleteBudgetItem(tx, item.id);
    }
    for (final record in await _repository.contributions(
      reader: tx,
      owner: owner,
    )) {
      _repository.deleteContribution(tx, record.id);
    }
    _repository.deleteGoal(tx, goalId);
  });

  void _validateGoal(FinancialGoal goal, List<GoalBudgetItem> items) {
    if (goal.name.isEmpty) {
      throw const GoalValidationException('Give the goal a name.');
    }
    if (goal.targetMinor <= 0) {
      throw const GoalValidationException('Set a target budget above zero.');
    }
    if (goal.plannedContributionMinor < 0) {
      throw const GoalValidationException(
        'The planned contribution cannot be negative.',
      );
    }
    final deadline = goal.targetDate;
    if (deadline != null && !deadline.isAfter(goal.startDate)) {
      throw const GoalValidationException(
        'The target date must be after the start date.',
      );
    }
    final returnAssumption = goal.assumedAnnualReturnPercent;
    if (returnAssumption != null &&
        (returnAssumption < 0 || returnAssumption > 50)) {
      throw const GoalValidationException(
        'The assumed annual return must be between 0% and 50%.',
      );
    }
    if (!BudgetBreakdown(goal.targetMinor, items).isConsistent) {
      throw const GoalValidationException(
        'The budget line items add up to more than this target budget.',
      );
    }
  }

  // --------------------------------------------------------- budget items

  Future<GoalBudgetItem> addBudgetItem(
    String goalId,
    String name,
    int plannedMinor,
  ) => _store.runTransaction((tx) async {
    final goal = await _requireGoal(tx, goalId);
    final item = GoalBudgetItem(
      id: _ids.newId('item-'),
      goalId: goalId,
      name: name.trim(),
      plannedMinor: plannedMinor,
    );
    final items = await _repository.budgetItems(reader: tx, goalId: goalId);
    _validateBudget(goal, [...items, item]);
    _repository.putBudgetItem(tx, item);
    return item;
  });

  Future<void> updateBudgetItem(
    String itemId, {
    required String name,
    required int plannedMinor,
  }) => _store.runTransaction((tx) async {
    final items = await _repository.budgetItems(reader: tx);
    final current = items.where((item) => item.id == itemId).firstOrNull;
    if (current == null) {
      throw const GoalValidationException('This budget item no longer exists.');
    }
    final updated = GoalBudgetItem(
      id: current.id,
      goalId: current.goalId,
      name: name.trim(),
      plannedMinor: plannedMinor,
      spentMinor: current.spentMinor,
    );
    final goal = await _requireGoal(tx, current.goalId);
    _validateBudget(goal, [
      for (final item in items)
        if (item.goalId == current.goalId) item.id == itemId ? updated : item,
    ]);
    _repository.putBudgetItem(tx, updated);
  });

  Future<void> removeBudgetItem(String itemId) => _store.runTransaction(
    (tx) async => _repository.deleteBudgetItem(tx, itemId),
  );

  void _validateBudget(FinancialGoal goal, List<GoalBudgetItem> items) {
    if (items.any((item) => item.name.isEmpty || item.plannedMinor <= 0)) {
      throw const GoalValidationException(
        'A budget item needs a name and an amount above zero.',
      );
    }
    final breakdown = BudgetBreakdown(goal.targetMinor, items);
    if (!breakdown.isConsistent) {
      throw GoalValidationException(
        'The line items would exceed the goal budget by '
        '${Money.format(-breakdown.unallocatedMinor, goal.currency)}. Raise the '
        'target budget '
        'or lower an item.',
      );
    }
  }

  // -------------------------------------------------------------- savings

  Future<SavingsAllocation> createSavings({
    required String name,
    required String currency,
    String? linkedAccountId,
    String notes = '',
  }) async {
    if (name.trim().isEmpty) {
      throw const GoalValidationException('Give the savings pot a name.');
    }
    final allocation = SavingsAllocation(
      id: _ids.newId('save-'),
      name: name.trim(),
      currency: currency,
      linkedAccountId: linkedAccountId,
      notes: notes.trim(),
      createdAt: _clock.nowUtc(),
    );
    await _store.runTransaction(
      (tx) async => _repository.putSavings(tx, allocation),
    );
    return allocation;
  }

  // ---------------------------------------------- contributions and spend

  /// Sets money aside. This is an allocation, never an expense.
  Future<void> contribute(
    FundingOwner owner,
    int amountMinor, {
    DateTime? at,
    String note = '',
  }) =>
      _move(owner, amountMinor, FinancialEventType.goalContribution, at, note);

  /// Releases money that was set aside and not yet spent.
  Future<void> withdraw(
    FundingOwner owner,
    int amountMinor, {
    DateTime? at,
    String note = '',
  }) => _move(owner, amountMinor, FinancialEventType.goalWithdrawal, at, note);

  Future<void> _move(
    FundingOwner owner,
    int amountMinor,
    FinancialEventType type,
    DateTime? at,
    String note,
  ) => _store.runTransaction((tx) async {
    if (amountMinor <= 0) {
      throw const GoalValidationException('Enter an amount above zero.');
    }
    final String currency;
    final int availableCash;
    if (owner.type == FundingOwnerType.goal) {
      final goal = await _requireGoal(tx, owner.id);
      currency = goal.currency;
      availableCash = GoalFunding.of(goal, const []).allocatedCashMinor;
    } else {
      final savings = await _repository.savingsAllocation(owner.id, tx);
      if (savings == null) {
        throw const GoalValidationException(
          'This savings pot no longer exists.',
        );
      }
      currency = savings.currency;
      availableCash = savings.cashBalanceMinor;
    }
    if (type == FinancialEventType.goalWithdrawal &&
        amountMinor > availableCash) {
      throw const GoalValidationException(
        'You can withdraw at most the cash that is still set aside.',
      );
    }
    final entry = await _processor.apply(
      tx,
      FinancialEventIndexEntry(
        eventFingerprint: _ids.newId('manual-'),
        sourceIds: const ['manual'],
        occurredAt: (at ?? _clock.nowUtc()).toUtc(),
        amountMinor: amountMinor,
        currency: currency,
        eventType: type,
        goalId: owner.goalId,
        savingsAllocationId: owner.savingsAllocationId,
      ),
    );
    if (note.trim().isEmpty) return;
    final recordId = GoalContribution.idForEvent(entry.eventFingerprint);
    final records = await _repository.contributions(reader: tx, owner: owner);
    final record = records.firstWhere((item) => item.id == recordId);
    _repository.putContribution(
      tx,
      GoalContribution(
        id: record.id,
        owner: record.owner,
        kind: record.kind,
        amountMinor: record.amountMinor,
        currency: record.currency,
        occurredAt: record.occurredAt,
        note: note.trim(),
      ),
    );
  });

  /// Records a purchase made for a goal. It is an expense, counted once,
  /// and it reduces the funding still available for the goal.
  Future<void> recordExpense(
    String goalId,
    int amountMinor, {
    String? categoryId,
    String? accountId,
    String? creditCardId,
    String? budgetItemId,
    DateTime? at,
  }) => _store.runTransaction((tx) async {
    if (amountMinor <= 0) {
      throw const GoalValidationException('Enter an amount above zero.');
    }
    final goal = await _requireGoal(tx, goalId);
    if (budgetItemId != null) {
      final items = await _repository.budgetItems(reader: tx, goalId: goalId);
      if (!items.any((item) => item.id == budgetItemId)) {
        throw const GoalValidationException(
          'This budget item does not belong to the goal.',
        );
      }
    }
    await _processor.apply(
      tx,
      FinancialEventIndexEntry(
        eventFingerprint: _ids.newId('manual-'),
        sourceIds: const ['manual'],
        occurredAt: (at ?? _clock.nowUtc()).toUtc(),
        amountMinor: amountMinor,
        currency: goal.currency,
        eventType: creditCardId != null
            ? FinancialEventType.creditCardPurchase
            : FinancialEventType.bankDebit,
        accountId: creditCardId == null ? accountId : null,
        creditCardId: creditCardId,
        categoryId: categoryId,
        goalId: goalId,
        goalBudgetItemId: budgetItemId,
      ),
    );
  });

  // -------------------------------------------------- linked investments

  /// Links a holding, or part of it, to a goal or savings allocation.
  /// Fails when that part is already owned by another allocation.
  Future<GoalAllocation> linkInvestment(
    FundingOwner owner,
    String holdingId, {
    required AllocationBasis basis,
    required double value,
  }) => _store.runTransaction((tx) async {
    final holding = (await _holdings.holdingValues(tx))[holdingId];
    if (holding == null) {
      throw const GoalValidationException('This holding no longer exists.');
    }
    final currency = owner.type == FundingOwnerType.goal
        ? (await _requireGoal(tx, owner.id)).currency
        : (await _repository.savingsAllocation(owner.id, tx))?.currency;
    if (currency != holding.currency) {
      throw const GoalValidationException(
        'The holding is in a different currency than this goal.',
      );
    }
    final existing = await _repository.allocations(
      reader: tx,
      holdingId: holdingId,
    );
    if (existing.any(
      (item) => item.owner.type == owner.type && item.owner.id == owner.id,
    )) {
      throw const GoalValidationException(
        'This holding is already linked here. Change the existing link.',
      );
    }
    final allocation = GoalAllocation(
      id: _ids.newId('alloc-'),
      owner: owner,
      holdingId: holdingId,
      basis: basis,
      value: value,
      createdAt: _clock.nowUtc(),
    );
    AllocationRules.ensureAvailable(
      others: existing,
      candidate: allocation,
      holdingUnits: holding.units,
    );
    _repository.putAllocation(tx, allocation);
    return allocation;
  });

  Future<void> updateAllocation(String allocationId, double value) =>
      _store.runTransaction((tx) async {
        final all = await _repository.allocations(reader: tx);
        final current = all
            .where((item) => item.id == allocationId)
            .firstOrNull;
        if (current == null) {
          throw const GoalValidationException('This link no longer exists.');
        }
        final holding = (await _holdings.holdingValues(tx))[current.holdingId];
        final updated = current.copyWith(value: value);
        AllocationRules.ensureAvailable(
          others: all.where(
            (item) =>
                item.holdingId == current.holdingId && item.id != allocationId,
          ),
          candidate: updated,
          holdingUnits: holding?.units ?? 0,
        );
        _repository.putAllocation(tx, updated);
      });

  Future<void> unlinkInvestment(String allocationId) => _store.runTransaction(
    (tx) async => _repository.deleteAllocation(tx, allocationId),
  );

  // -------------------------------------------------------------- queries

  Future<GoalsOverview> overview() async {
    final now = _clock.nowUtc();
    final goals = await _repository.goals();
    final savings = await _repository.savings();
    final items = await _repository.budgetItems();
    final contributions = await _repository.contributions();
    final allocations = await _repository.allocations();
    final holdings = await _holdings.holdingValues(_store);

    List<LinkedInvestmentValue> linkedTo(FundingOwnerType type, String id) => [
      for (final allocation in allocations)
        if (allocation.owner.type == type &&
            allocation.owner.id == id &&
            holdings.containsKey(allocation.holdingId))
          LinkedInvestmentValue.of(allocation, holdings[allocation.holdingId]!),
    ];
    List<GoalContribution> recordsOf(FundingOwnerType type, String id) => [
      for (final record in contributions)
        if (record.owner.type == type && record.owner.id == id) record,
    ];

    return GoalsOverview(
      goals: [
        for (final goal in goals)
          _snapshot(
            goal,
            linkedTo(FundingOwnerType.goal, goal.id),
            [
              for (final item in items)
                if (item.goalId == goal.id) item,
            ],
            recordsOf(FundingOwnerType.goal, goal.id),
            now,
          ),
      ],
      savings: [
        for (final allocation in savings)
          SavingsSnapshot(
            allocation: allocation,
            linkedInvestments: linkedTo(
              FundingOwnerType.savings,
              allocation.id,
            ),
            contributions: recordsOf(FundingOwnerType.savings, allocation.id),
          ),
      ],
    );
  }

  GoalSnapshot _snapshot(
    FinancialGoal goal,
    List<LinkedInvestmentValue> linked,
    List<GoalBudgetItem> items,
    List<GoalContribution> contributions,
    DateTime now,
  ) {
    final funding = GoalFunding.of(goal, linked);
    final projection = GoalProjectionCalculator.project(
      goal: goal,
      funding: funding,
      contributions: contributions,
      now: now,
    );
    return GoalSnapshot(
      goal: goal,
      funding: funding,
      projection: projection,
      status: GoalStatusEvaluator.evaluate(
        goal: goal,
        funding: funding,
        projection: projection,
        now: now,
      ),
      budget: BudgetBreakdown(goal.targetMinor, items),
      contributions: contributions,
    );
  }

  Future<FinancialGoal> _requireGoal(StoreReader reader, String id) async {
    final goal = await _repository.goal(id, reader);
    if (goal == null) {
      throw const GoalValidationException('This goal no longer exists.');
    }
    return goal;
  }
}
