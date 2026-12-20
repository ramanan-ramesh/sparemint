import '../../../core/clock.dart';
import '../../../core/id_generator.dart';
import '../../../core/storage/document_store.dart';
import '../../events/application/financial_event_processor.dart';
import '../../events/data/aggregate_repository.dart';
import '../../events/domain/financial_aggregate.dart';
import '../../events/domain/financial_event_index_entry.dart';
import '../../events/domain/financial_event_type.dart';
import '../../goals/data/goal_repository.dart';
import '../../goals/domain/allocation_rules.dart';
import '../../goals/domain/goal_funding_records.dart';
import '../../ingestion/application/review_service.dart';
import '../data/investment_repository.dart';
import '../domain/investment_holding.dart';

class InvestmentException implements Exception {
  const InvestmentException(this.message);

  final String message;

  @override
  String toString() => message;
}

class PortfolioTotals {
  int valueMinor = 0;
  int costBasisMinor = 0;
  int realizedGainMinor = 0;
  int dividendsCashMinor = 0;
  int dividendsReinvestedMinor = 0;

  int get unrealizedGainMinor => valueMinor - costBasisMinor;

  int get totalReturnMinor =>
      unrealizedGainMinor + realizedGainMinor + dividendsCashMinor;
}

class PortfolioSummary {
  PortfolioSummary(this.holdings) {
    for (final holding in holdings) {
      final totals = byCurrency.putIfAbsent(
        holding.currency,
        PortfolioTotals.new,
      );
      totals
        ..valueMinor += holding.currentValueMinor
        ..costBasisMinor += holding.costBasisMinor
        ..realizedGainMinor += holding.realizedGainMinor
        ..dividendsCashMinor += holding.dividendsCashMinor
        ..dividendsReinvestedMinor += holding.dividendsReinvestedMinor;
    }
  }

  final List<InvestmentHolding> holdings;
  final Map<String, PortfolioTotals> byCurrency = {};
}

/// The one investment subsystem. It owns holdings and posts the money side
/// of every movement through the event processor, so balances, aggregates
/// and goals stay consistent:
///
/// * contributions and redemptions are asset movements, never spending
/// * appreciation changes the value of a holding and is never income
/// * a cash dividend is investment income once; a reinvested dividend only
///   enlarges the holding
/// * a percentage allocation is a constant share of the holding, a unit
///   allocation is a fixed number of units, and together they can never
///   exceed the holding
class InvestmentService implements InvestmentEventHandler {
  InvestmentService({
    required this._store,
    required this._repository,
    required this._goals,
    required this._aggregates,
    required this._processor,
    required this._clock,
    required this._ids,
  });

  /// A dividend recorded here and its bank credit may be this far apart
  /// and are still the same dividend.
  static const Duration dividendMatchWindow = Duration(days: 3);

  static const double _unitTolerance = 1e-9;

  final DocumentStore _store;
  final InvestmentRepository _repository;
  final GoalRepository _goals;
  final AggregateRepository _aggregates;
  final FinancialEventProcessor _processor;
  final Clock _clock;
  final IdGenerator _ids;

  // ------------------------------------------------------------- holdings

  /// Adds a holding, optionally with what was already invested before the
  /// app started tracking it. That opening position is not a contribution
  /// of the current period and therefore touches no aggregate.
  Future<InvestmentHolding> createHolding({
    required String name,
    required InvestmentType type,
    required String currency,
    double units = 0,
    int investedMinor = 0,
    int? currentValueMinor,
    String? dividendAccountId,
    String notes = '',
    DateTime? asOf,
  }) async {
    if (name.trim().isEmpty) {
      throw const InvestmentException('Give the holding a name.');
    }
    if (units < 0 || investedMinor < 0 || (currentValueMinor ?? 0) < 0) {
      throw const InvestmentException('Amounts and units cannot be negative.');
    }
    final at = (asOf ?? _clock.nowUtc()).toUtc();
    final holding = InvestmentHolding(
      id: _ids.newId('inv-'),
      name: name.trim(),
      type: type,
      currency: currency,
      units: units,
      costBasisMinor: investedMinor,
      contributedMinor: investedMinor,
      currentValueMinor: currentValueMinor ?? investedMinor,
      valuationDate: at,
      dividendAccountId: dividendAccountId,
      notes: notes.trim(),
      createdAt: _clock.nowUtc(),
    );
    await _store.runTransaction(
      (tx) async => _repository.putHolding(tx, holding, at: at),
    );
    return holding;
  }

  Future<void> updateHolding(
    String holdingId, {
    String? name,
    InvestmentType? type,
    String? dividendAccountId,
    bool clearDividendAccount = false,
    String? notes,
  }) => _store.runTransaction((tx) async {
    final holding = await _require(tx, holdingId);
    _repository.putHolding(
      tx,
      holding.copyWith(
        name: name?.trim(),
        type: type,
        dividendAccountId: dividendAccountId,
        clearDividendAccount: clearDividendAccount,
        notes: notes?.trim(),
      ),
      at: holding.valuationDate ?? _clock.nowUtc(),
    );
  });

  Future<void> deleteHolding(String holdingId) =>
      _store.runTransaction((tx) async {
        final allocations = await _goals.allocations(
          reader: tx,
          holdingId: holdingId,
        );
        if (allocations.isNotEmpty) {
          throw const InvestmentException(
            'This holding is linked to a goal or savings pot. Unlink it first.',
          );
        }
        await _repository.deleteHolding(tx, holdingId);
      });

  // ------------------------------------------------------------ movements

  /// Buys into a holding. [allocationId] directs the new units to a unit
  /// allocation of a goal; percentage allocations take part automatically.
  Future<void> contribute(
    String holdingId,
    int amountMinor, {
    double? units,
    DateTime? at,
    String? fromAccountId,
    String? allocationId,
  }) => _store.runTransaction((tx) async {
    _requirePositive(amountMinor);
    final holding = await _require(tx, holdingId);
    final when = (at ?? _clock.nowUtc()).toUtc();
    final entry = await _processor.apply(
      tx,
      _entry(
        holding,
        FinancialEventType.investmentContribution,
        amountMinor,
        when,
        accountId: fromAccountId,
      ),
    );
    await _applyContribution(
      tx,
      holding,
      entry,
      units: units,
      allocationId: allocationId,
    );
  });

  /// Sells part of a holding and returns the realised gain or loss.
  /// [fromAllocationId] takes the units out of a goal's unit allocation.
  /// Without it only units that no goal owns can be sold.
  Future<int> withdraw(
    String holdingId,
    int proceedsMinor, {
    double? units,
    DateTime? at,
    String? toAccountId,
    String? fromAllocationId,
  }) => _store.runTransaction((tx) async {
    _requirePositive(proceedsMinor);
    final holding = await _require(tx, holdingId);
    final when = (at ?? _clock.nowUtc()).toUtc();
    final redemption = InvestmentMath.redeem(
      holding,
      proceedsMinor,
      units: units,
      at: when,
    );
    final entry = await _processor.apply(
      tx,
      _entry(
        holding,
        FinancialEventType.investmentWithdrawal,
        proceedsMinor,
        when,
        accountId: toAccountId,
        gainMinor: redemption.gainMinor,
      ),
    );
    await _applyRedemption(
      tx,
      holding,
      redemption,
      entry,
      fromAllocationId: fromAllocationId,
    );
    return redemption.gainMinor;
  });

  /// Records a dividend. Paid out, it is investment income and raises the
  /// balance of the receiving bank account. Reinvested, it only enlarges
  /// the holding.
  Future<void> recordDividend(
    String holdingId,
    int amountMinor, {
    DateTime? at,
    bool reinvested = false,
    double unitsAdded = 0,
    String? toAccountId,
  }) => _store.runTransaction((tx) async {
    _requirePositive(amountMinor);
    final holding = await _require(tx, holdingId);
    final when = (at ?? _clock.nowUtc()).toUtc();
    final accountId = reinvested
        ? null
        : toAccountId ?? holding.dividendAccountId;

    // The bank may already have reported this dividend. Link that event
    // instead of counting the dividend a second time.
    final twin = reinvested
        ? null
        : (await _processor.sameAmount(tx, holding.currency, amountMinor))
              .where(
                (entry) =>
                    entry.eventType == FinancialEventType.dividend &&
                    entry.isApplied &&
                    entry.investmentId == null &&
                    !entry.dividendReinvested &&
                    (accountId == null || entry.accountId == accountId) &&
                    entry.occurredAt.difference(when).abs() <=
                        dividendMatchWindow,
              )
              .firstOrNull;
    final FinancialEventIndexEntry entry;
    if (twin != null) {
      entry = twin.copyWith(
        investmentId: holding.id,
        investmentType: holding.type.name,
      );
      await _processor.put(tx, entry);
    } else {
      entry = await _processor.apply(
        tx,
        _entry(
          holding,
          FinancialEventType.dividend,
          amountMinor,
          when,
          accountId: accountId,
          dividendReinvested: reinvested,
        ),
      );
    }
    _applyDividend(tx, holding, entry, unitsAdded: unitsAdded);
  });

  /// Updates the market value. Appreciation is not income and touches no
  /// aggregate; it only changes the unrealised gain.
  Future<void> recordValuation(
    String holdingId,
    int valueMinor, {
    DateTime? at,
    double? units,
  }) => _store.runTransaction((tx) async {
    if (valueMinor < 0 || (units ?? 0) < 0) {
      throw const InvestmentException('The value cannot be negative.');
    }
    final holding = await _require(tx, holdingId);
    final when = (at ?? _clock.nowUtc()).toUtc();
    final updated = holding.copyWith(
      currentValueMinor: valueMinor,
      units: units,
      valuationDate: when,
    );
    AllocationRules.ensureConsistent(
      await _goals.allocations(reader: tx, holdingId: holdingId),
      updated.units,
    );
    _repository.putHolding(tx, updated, at: when);
  });

  // ------------------------------------------------------ reviewed events

  /// Applies an investment event that came through the review inbox to the
  /// holding the user chose, together with its financial effects.
  @override
  Future<void> applyReviewed(
    StoreTransaction tx,
    FinancialEventIndexEntry entry,
  ) async {
    final holding = await _require(tx, entry.investmentId!);
    if (holding.currency != entry.currency) {
      throw const InvestmentException(
        'The holding is in a different currency than this event.',
      );
    }
    final tagged = entry.copyWith(
      investmentType: holding.type.name,
      goalId: null,
      savingsAllocationId: null,
    );
    switch (entry.eventType) {
      case FinancialEventType.investmentContribution:
        final applied = await _processor.correct(
          tx,
          entry.eventFingerprint,
          (_) => tagged,
        );
        await _applyContribution(tx, holding, applied);
      case FinancialEventType.investmentWithdrawal:
        final redemption = InvestmentMath.redeem(
          holding,
          entry.amountMinor,
          at: entry.occurredAt,
        );
        final applied = await _processor.correct(
          tx,
          entry.eventFingerprint,
          (_) => tagged.copyWith(gainMinor: redemption.gainMinor),
        );
        await _applyRedemption(tx, holding, redemption, applied);
      case FinancialEventType.dividend:
        final applied = await _processor.correct(
          tx,
          entry.eventFingerprint,
          (_) => tagged,
        );
        _applyDividend(tx, holding, applied);
      default:
        await _processor.correct(tx, entry.eventFingerprint, (_) => tagged);
    }
  }

  // -------------------------------------------------------------- queries

  Future<PortfolioSummary> portfolio() async =>
      PortfolioSummary(await _repository.holdings());

  /// Portfolio value in [currency] at the end of each month, taken from the
  /// last valuation of every holding up to that point.
  Future<Map<String, int>> valueByMonth(
    String currency,
    List<String> monthKeys,
  ) async {
    final holdings = {
      for (final holding in await _repository.holdings())
        if (holding.currency == currency) holding.id,
    };
    final valuations = (await _repository.valuations())
        .where((valuation) => holdings.contains(valuation.holdingId))
        .toList();
    final result = <String, int>{};
    for (final month in monthKeys) {
      final latest = <String, int>{};
      for (final valuation in valuations) {
        final valuationMonth = valuation.date.toIso8601String().substring(0, 7);
        if (valuationMonth.compareTo(month) <= 0) {
          latest[valuation.holdingId] = valuation.valueMinor;
        }
      }
      result[month] = latest.values.fold(0, (sum, value) => sum + value);
    }
    return result;
  }

  // -------------------------------------------------------------- helpers

  Future<void> _applyContribution(
    StoreTransaction tx,
    InvestmentHolding holding,
    FinancialEventIndexEntry entry, {
    double? units,
    String? allocationId,
  }) async {
    final updated = InvestmentMath.contribute(
      holding,
      entry.amountMinor,
      units: units,
      at: entry.occurredAt,
    );
    _repository.putHolding(tx, updated, at: entry.occurredAt);

    final allocations = await _goals.allocations(
      reader: tx,
      holdingId: holding.id,
    );
    if (allocationId != null) {
      final target = _allocation(allocations, allocationId);
      if (target.basis != AllocationBasis.units) {
        throw const InvestmentException(
          'A percentage link already takes its share of every contribution.',
        );
      }
      if (units == null || units <= 0) {
        throw const InvestmentException(
          'Enter the units bought to add them to the goal.',
        );
      }
      _goals.putAllocation(tx, target.copyWith(value: target.value + units));
    }
    await _attribute(
      tx,
      entry,
      allocations,
      GoalContributionKind.investmentContribution,
      directedAllocationId: allocationId,
    );
  }

  Future<void> _applyRedemption(
    StoreTransaction tx,
    InvestmentHolding holding,
    Redemption redemption,
    FinancialEventIndexEntry entry, {
    String? fromAllocationId,
  }) async {
    _repository.putHolding(tx, redemption.holding, at: entry.occurredAt);
    final before = await _goals.allocations(reader: tx, holdingId: holding.id);
    var after = before;
    if (fromAllocationId != null) {
      final source = _allocation(before, fromAllocationId);
      if (source.basis != AllocationBasis.units) {
        throw const InvestmentException(
          'A percentage link shrinks with the holding. Choose a unit link.',
        );
      }
      final remaining = source.value - redemption.unitsRedeemed;
      if (remaining < -_unitTolerance) {
        throw const InvestmentException(
          'The goal does not own that many units of this holding.',
        );
      }
      final keeps = remaining > _unitTolerance;
      if (keeps) {
        _goals.putAllocation(tx, source.copyWith(value: remaining));
      } else {
        _goals.deleteAllocation(tx, source.id);
      }
      after = [
        for (final allocation in before)
          if (allocation.id != source.id)
            allocation
          else if (keeps)
            source.copyWith(value: remaining),
      ];
    }
    // Units that belong to a goal cannot be sold as if they were free.
    AllocationRules.ensureConsistent(after, redemption.holding.units);
    await _attribute(
      tx,
      entry,
      before,
      GoalContributionKind.investmentWithdrawal,
      directedAllocationId: fromAllocationId,
    );
  }

  void _applyDividend(
    StoreTransaction tx,
    InvestmentHolding holding,
    FinancialEventIndexEntry entry, {
    double unitsAdded = 0,
  }) {
    _repository.putHolding(
      tx,
      InvestmentMath.dividend(
        holding,
        entry.amountMinor,
        reinvested: entry.dividendReinvested,
        unitsAdded: unitsAdded,
        at: entry.occurredAt,
      ),
      at: entry.occurredAt,
    );
    _repository.putDividend(
      tx,
      InvestmentDividend(
        id: entry.eventFingerprint,
        holdingId: holding.id,
        date: entry.occurredAt,
        amountMinor: entry.amountMinor,
        reinvested: entry.dividendReinvested,
        accountId: entry.accountId,
        unitsAdded: unitsAdded,
      ),
    );
  }

  /// Writes the funding history and savings aggregates of the goals that
  /// take part in an investment movement: the whole amount for a directed
  /// unit allocation, the percentage share for percentage allocations.
  Future<void> _attribute(
    StoreTransaction tx,
    FinancialEventIndexEntry entry,
    List<GoalAllocation> allocations,
    GoalContributionKind kind, {
    String? directedAllocationId,
  }) async {
    final shares = <GoalAllocation, int>{
      for (final allocation in allocations)
        if (allocation.id == directedAllocationId)
          allocation: entry.amountMinor
        else if (allocation.basis == AllocationBasis.percentage)
          allocation: (entry.amountMinor * allocation.value / 100).round(),
    };
    final metrics = <String, int>{};
    void add(String key, int value) =>
        metrics[key] = (metrics[key] ?? 0) + value;
    final contribution = kind == GoalContributionKind.investmentContribution;
    for (final MapEntry(key: allocation, value: share) in shares.entries) {
      if (share <= 0) continue;
      _goals.putContribution(
        tx,
        GoalContribution(
          id: 'inv-${entry.eventFingerprint}-${allocation.id}',
          owner: allocation.owner,
          kind: kind,
          amountMinor: share,
          currency: entry.currency,
          occurredAt: entry.occurredAt,
          holdingId: entry.investmentId,
        ),
      );
      if (allocation.owner.type == FundingOwnerType.goal) {
        add(
          contribution
              ? Metrics.goalContributionTotal
              : Metrics.goalWithdrawalTotal,
          share,
        );
        if (contribution) {
          add('${Metrics.goalContributionPrefix}${allocation.owner.id}', share);
        }
      } else {
        add(
          contribution
              ? Metrics.savingsContributionTotal
              : Metrics.savingsWithdrawalTotal,
          share,
        );
      }
    }
    if (metrics.isEmpty) return;
    await _aggregates.applyDeltas(
      tx,
      dayKey: entry.appliedAggregatePeriod!,
      currency: entry.currency,
      metrics: metrics,
    );
  }

  FinancialEventIndexEntry _entry(
    InvestmentHolding holding,
    FinancialEventType type,
    int amountMinor,
    DateTime at, {
    String? accountId,
    int? gainMinor,
    bool dividendReinvested = false,
  }) => FinancialEventIndexEntry(
    eventFingerprint: _ids.newId('manual-'),
    sourceIds: const ['manual'],
    occurredAt: at,
    amountMinor: amountMinor,
    currency: holding.currency,
    eventType: type,
    accountId: accountId,
    investmentId: holding.id,
    investmentType: holding.type.name,
    gainMinor: gainMinor,
    dividendReinvested: dividendReinvested,
  );

  GoalAllocation _allocation(List<GoalAllocation> allocations, String id) {
    final allocation = allocations.where((item) => item.id == id).firstOrNull;
    if (allocation == null) {
      throw const InvestmentException(
        'This goal link does not belong to the holding.',
      );
    }
    return allocation;
  }

  void _requirePositive(int amountMinor) {
    if (amountMinor <= 0) {
      throw const InvestmentException('Enter an amount above zero.');
    }
  }

  Future<InvestmentHolding> _require(StoreReader reader, String id) async {
    final holding = await _repository.holding(id, reader);
    if (holding == null) {
      throw const InvestmentException('This holding no longer exists.');
    }
    return holding;
  }
}
