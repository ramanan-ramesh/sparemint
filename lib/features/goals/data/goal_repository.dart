import '../../../core/storage/collections.dart';
import '../../../core/storage/document_store.dart';
import '../domain/financial_goal.dart';
import '../domain/goal_funding_records.dart';

class GoalRepository {
  GoalRepository(this._store, this._collections);

  final DocumentStore _store;
  final Collections _collections;

  Future<List<FinancialGoal>> goals([StoreReader? reader]) async {
    final documents = await (reader ?? _store).list(_collections.goals);
    return documents.map(FinancialGoal.fromJson).toList()
      ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
  }

  Future<FinancialGoal?> goal(String id, [StoreReader? reader]) async {
    final document = await (reader ?? _store).get(_collections.goals, id);
    return document == null ? null : FinancialGoal.fromJson(document);
  }

  Future<List<SavingsAllocation>> savings([StoreReader? reader]) async {
    final documents = await (reader ?? _store).list(
      _collections.savingsAllocations,
    );
    return documents.map(SavingsAllocation.fromJson).toList()
      ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
  }

  Future<SavingsAllocation?> savingsAllocation(
    String id, [
    StoreReader? reader,
  ]) async {
    final document = await (reader ?? _store).get(
      _collections.savingsAllocations,
      id,
    );
    return document == null ? null : SavingsAllocation.fromJson(document);
  }

  Future<List<GoalBudgetItem>> budgetItems({
    StoreReader? reader,
    String? goalId,
  }) async {
    final documents = await (reader ?? _store).list(
      _collections.goalBudgetItems,
      where: goalId == null ? null : (document) => document['goalId'] == goalId,
    );
    return documents.map(GoalBudgetItem.fromJson).toList()
      ..sort((a, b) => a.id.compareTo(b.id));
  }

  Future<List<GoalContribution>> contributions({
    StoreReader? reader,
    FundingOwner? owner,
  }) async {
    final documents = await (reader ?? _store).list(
      _collections.goalContributions,
      where: owner?.matches,
    );
    return documents.map(GoalContribution.fromJson).toList()
      ..sort((a, b) => a.occurredAt.compareTo(b.occurredAt));
  }

  Future<List<GoalAllocation>> allocations({
    StoreReader? reader,
    String? holdingId,
    FundingOwner? owner,
  }) async {
    final documents = await (reader ?? _store).list(
      _collections.goalAllocations,
      where: (document) =>
          (holdingId == null || document['holdingId'] == holdingId) &&
          (owner == null || owner.matches(document)),
    );
    return documents.map(GoalAllocation.fromJson).toList()
      ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
  }

  void putGoal(StoreTransaction tx, FinancialGoal goal) =>
      tx.set(_collections.goals, goal.id, goal.toJson());

  void putSavings(StoreTransaction tx, SavingsAllocation allocation) => tx.set(
    _collections.savingsAllocations,
    allocation.id,
    allocation.toJson(),
  );

  void putBudgetItem(StoreTransaction tx, GoalBudgetItem item) =>
      tx.set(_collections.goalBudgetItems, item.id, item.toJson());

  void putAllocation(StoreTransaction tx, GoalAllocation allocation) =>
      tx.set(_collections.goalAllocations, allocation.id, allocation.toJson());

  void putContribution(StoreTransaction tx, GoalContribution contribution) =>
      tx.set(
        _collections.goalContributions,
        contribution.id,
        contribution.toJson(),
      );

  void deleteGoal(StoreTransaction tx, String id) =>
      tx.delete(_collections.goals, id);

  void deleteSavings(StoreTransaction tx, String id) =>
      tx.delete(_collections.savingsAllocations, id);

  void deleteBudgetItem(StoreTransaction tx, String id) =>
      tx.delete(_collections.goalBudgetItems, id);

  void deleteAllocation(StoreTransaction tx, String id) =>
      tx.delete(_collections.goalAllocations, id);

  void deleteContribution(StoreTransaction tx, String id) =>
      tx.delete(_collections.goalContributions, id);
}
