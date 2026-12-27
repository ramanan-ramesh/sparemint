import '../../../core/storage/collections.dart';
import '../../../core/storage/document_store.dart';
import '../../events/domain/financial_event_index_entry.dart';
import '../../events/domain/financial_event_type.dart';
import '../domain/analytics_models.dart';

/// Money put into or returned by investments on one day. Never spending.
class InvestmentMovement {
  const InvestmentMovement({
    required this.day,
    required this.currency,
    this.invested = 0,
    this.realisedReturns = 0,
  });

  final DateTime day;
  final String currency;
  final int invested;
  final int realisedReturns;
}

class AnalyticsSnapshot {
  const AnalyticsSnapshot({
    required this.revision,
    required this.spending,
    required this.investing,
  });

  /// Changes whenever the contributions do.
  final int revision;
  final List<SpendingContribution> spending;
  final List<InvestmentMovement> investing;
}

/// The counted events as analytical contributions.
///
/// They are read from the compact event index, which the store already
/// holds in memory, so nothing is fetched and no message is read. The
/// index is written in the transaction that counts, corrects or removes an
/// event, which is what keeps the contributions exact after a category or
/// tag change. The result is kept until the index changes.
class AnalyticsRepository {
  AnalyticsRepository(this._store, this._collections);

  final DocumentStore _store;
  final Collections _collections;
  AnalyticsSnapshot? _snapshot;

  int get revision => _store.revisionOf(_collections.financialEventIndex);

  Future<AnalyticsSnapshot> snapshot() async {
    final current = revision;
    final cached = _snapshot;
    if (cached != null && cached.revision == current) return cached;
    final spending = <SpendingContribution>[];
    final investing = <InvestmentMovement>[];
    final documents = await _store.list(
      _collections.financialEventIndex,
      where: (document) =>
          document['processingStatus'] == ProcessingStatus.applied.name,
    );
    for (final document in documents) {
      final entry = FinancialEventIndexEntry.fromJson(document);
      final period = entry.appliedAggregatePeriod;
      if (period == null) continue;
      final day = DateTime.utc(
        int.parse(period.substring(0, 4)),
        int.parse(period.substring(5, 7)),
        int.parse(period.substring(8, 10)),
      );
      final type = entry.eventType;
      if (type.usesCategory) {
        spending.add(
          SpendingContribution(
            id: entry.eventFingerprint,
            day: day,
            occurredAt: entry.occurredAt,
            amountMinor: entry.amountMinor,
            currency: entry.currency,
            eventType: type,
            categoryId: entry.categoryId,
            categorySplits: entry.categorySplits,
            tags: entry.tags,
            accountId: entry.accountId,
            creditCardId: entry.creditCardId,
            merchantId: entry.merchantId,
          ),
        );
      } else if (type == FinancialEventType.investmentContribution) {
        investing.add(
          InvestmentMovement(
            day: day,
            currency: entry.currency,
            invested: entry.amountMinor,
          ),
        );
      } else if (type == FinancialEventType.investmentWithdrawal ||
          type == FinancialEventType.dividend) {
        investing.add(
          InvestmentMovement(
            day: day,
            currency: entry.currency,
            realisedReturns: type == FinancialEventType.dividend
                ? entry.amountMinor
                : entry.gainMinor ?? 0,
          ),
        );
      }
    }
    return _snapshot = AnalyticsSnapshot(
      revision: current,
      spending: spending,
      investing: investing,
    );
  }
}
