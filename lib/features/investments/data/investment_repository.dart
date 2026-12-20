import '../../../core/storage/collections.dart';
import '../../../core/storage/document_store.dart';
import '../../goals/application/goal_service.dart';
import '../../goals/domain/goal_funding_records.dart';
import '../domain/investment_holding.dart';

/// Persistence of holdings, their valuation history and dividends. Goals
/// read holding values through [HoldingValueSource]; they never keep a copy.
class InvestmentRepository implements HoldingValueSource {
  InvestmentRepository(this._store, this._collections);

  final DocumentStore _store;
  final Collections _collections;

  Future<List<InvestmentHolding>> holdings([StoreReader? reader]) async {
    final documents = await (reader ?? _store).list(_collections.investments);
    return documents.map(InvestmentHolding.fromJson).toList()
      ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
  }

  Future<InvestmentHolding?> holding(String id, [StoreReader? reader]) async {
    final document = await (reader ?? _store).get(_collections.investments, id);
    return document == null ? null : InvestmentHolding.fromJson(document);
  }

  /// Valuations oldest first, optionally of one holding.
  Future<List<InvestmentValuation>> valuations({String? holdingId}) async {
    final documents = await _store.list(
      _collections.investmentValuations,
      where: holdingId == null
          ? null
          : (document) => document['holdingId'] == holdingId,
    );
    return documents.map(InvestmentValuation.fromJson).toList()
      ..sort((a, b) => a.date.compareTo(b.date));
  }

  /// Dividends newest first, optionally of one holding.
  Future<List<InvestmentDividend>> dividends({String? holdingId}) async {
    final documents = await _store.list(
      _collections.investmentDividends,
      where: holdingId == null
          ? null
          : (document) => document['holdingId'] == holdingId,
    );
    return documents.map(InvestmentDividend.fromJson).toList()
      ..sort((a, b) => b.date.compareTo(a.date));
  }

  /// Saves the holding and records its value for the day of [at].
  void putHolding(
    StoreTransaction tx,
    InvestmentHolding holding, {
    required DateTime at,
  }) {
    tx.set(_collections.investments, holding.id, holding.toJson());
    final valuation = InvestmentValuation(
      holdingId: holding.id,
      date: at,
      valueMinor: holding.currentValueMinor,
      units: holding.units,
    );
    tx.set(_collections.investmentValuations, valuation.id, valuation.toJson());
  }

  void putDividend(StoreTransaction tx, InvestmentDividend dividend) =>
      tx.set(_collections.investmentDividends, dividend.id, dividend.toJson());

  Future<void> deleteHolding(StoreTransaction tx, String id) async {
    tx.delete(_collections.investments, id);
    for (final collection in [
      _collections.investmentValuations,
      _collections.investmentDividends,
    ]) {
      final documents = await tx.list(
        collection,
        where: (document) => document['holdingId'] == id,
      );
      for (final document in documents) {
        tx.delete(collection, document['id'] as String);
      }
    }
  }

  @override
  Future<Map<String, HoldingValue>> holdingValues(StoreReader reader) async => {
    for (final holding in await holdings(reader))
      holding.id: HoldingValue(
        holdingId: holding.id,
        name: holding.name,
        currency: holding.currency,
        units: holding.units,
        currentValueMinor: holding.currentValueMinor,
        costBasisMinor: holding.costBasisMinor,
      ),
  };
}
