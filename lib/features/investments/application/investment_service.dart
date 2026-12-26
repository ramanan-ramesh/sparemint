import '../../../core/clock.dart';
import '../../../core/id_generator.dart';
import '../../../core/storage/document_store.dart';
import '../../events/application/financial_event_processor.dart';
import '../../events/domain/financial_event_index_entry.dart';
import '../../events/domain/financial_event_type.dart';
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

/// The one investment subsystem. It owns holdings and posts every movement
/// through the event processor, so the monthly totals stay consistent:
///
/// * contributions and redemptions are asset movements, never spending
/// * appreciation only changes the value of a holding
/// * a cash dividend is part of the return once; a reinvested dividend only
///   enlarges the holding
class InvestmentService {
  InvestmentService({
    required this._store,
    required this._repository,
    required this._processor,
    required this._clock,
    required this._ids,
  });

  final DocumentStore _store;
  final InvestmentRepository _repository;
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
    String? notes,
  }) => _store.runTransaction((tx) async {
    final holding = await _require(tx, holdingId);
    _repository.putHolding(
      tx,
      holding.copyWith(name: name?.trim(), type: type, notes: notes?.trim()),
      at: holding.valuationDate ?? _clock.nowUtc(),
    );
  });

  Future<void> deleteHolding(String holdingId) =>
      _store.runTransaction((tx) => _repository.deleteHolding(tx, holdingId));

  // ------------------------------------------------------------ movements

  /// Buys into a holding.
  Future<void> contribute(
    String holdingId,
    int amountMinor, {
    double? units,
    DateTime? at,
  }) => _store.runTransaction((tx) async {
    _requirePositive(amountMinor);
    final holding = await _require(tx, holdingId);
    final when = (at ?? _clock.nowUtc()).toUtc();
    await _processor.apply(
      tx,
      _entry(
        holding,
        FinancialEventType.investmentContribution,
        amountMinor,
        when,
      ),
    );
    _repository.putHolding(
      tx,
      InvestmentMath.contribute(holding, amountMinor, units: units, at: when),
      at: when,
    );
  });

  /// Sells part of a holding and returns the realised gain or loss.
  Future<int> withdraw(
    String holdingId,
    int proceedsMinor, {
    double? units,
    DateTime? at,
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
    await _processor.apply(
      tx,
      _entry(
        holding,
        FinancialEventType.investmentWithdrawal,
        proceedsMinor,
        when,
        gainMinor: redemption.gainMinor,
      ),
    );
    _repository.putHolding(tx, redemption.holding, at: when);
    return redemption.gainMinor;
  });

  /// Records a dividend. Paid out, it is part of the return of the
  /// holding. Reinvested, it only enlarges the holding.
  Future<void> recordDividend(
    String holdingId,
    int amountMinor, {
    DateTime? at,
    bool reinvested = false,
    double unitsAdded = 0,
  }) => _store.runTransaction((tx) async {
    _requirePositive(amountMinor);
    final holding = await _require(tx, holdingId);
    final when = (at ?? _clock.nowUtc()).toUtc();
    final entry = await _processor.apply(
      tx,
      _entry(
        holding,
        FinancialEventType.dividend,
        amountMinor,
        when,
        dividendReinvested: reinvested,
      ),
    );
    _repository.putHolding(
      tx,
      InvestmentMath.dividend(
        holding,
        amountMinor,
        reinvested: reinvested,
        unitsAdded: unitsAdded,
        at: when,
      ),
      at: when,
    );
    _repository.putDividend(
      tx,
      InvestmentDividend(
        id: entry.eventFingerprint,
        holdingId: holding.id,
        date: when,
        amountMinor: amountMinor,
        reinvested: reinvested,
        unitsAdded: unitsAdded,
      ),
    );
  });

  /// Updates the market value. Appreciation touches no aggregate; it only
  /// changes the unrealised gain.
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
    _repository.putHolding(
      tx,
      holding.copyWith(
        currentValueMinor: valueMinor,
        units: units,
        valuationDate: when,
      ),
      at: when,
    );
  });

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

  FinancialEventIndexEntry _entry(
    InvestmentHolding holding,
    FinancialEventType type,
    int amountMinor,
    DateTime at, {
    int? gainMinor,
    bool dividendReinvested = false,
  }) => FinancialEventIndexEntry(
    eventFingerprint: _ids.newId('manual-'),
    sourceIds: const ['manual'],
    occurredAt: at,
    amountMinor: amountMinor,
    currency: holding.currency,
    eventType: type,
    investmentId: holding.id,
    investmentType: holding.type.name,
    gainMinor: gainMinor,
    dividendReinvested: dividendReinvested,
  );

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
