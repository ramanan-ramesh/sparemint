import '../../../core/json.dart';
import '../../../core/storage/collections.dart';
import '../../../core/storage/document_store.dart';
import '../../goals/domain/goal_funding_records.dart';
import '../data/aggregate_repository.dart';
import '../domain/accounting_rules.dart';
import '../domain/financial_event_index_entry.dart';
import '../domain/financial_event_type.dart';

/// Applies, reverses and corrects financial events.
///
/// The index entry and every effect it causes are written in the caller's
/// transaction. Because an entry that is already `applied` is never applied
/// again, retries and re-imports cannot double count.
class FinancialEventProcessor {
  FinancialEventProcessor(
    this._collections,
    this._aggregates, {
    this.rules = const AccountingRules(),
  });

  /// A bank debit and the issuer's payment confirmation are treated as one
  /// settlement when they are at most this far apart.
  static const Duration cardPaymentMatchWindow = Duration(days: 5);

  final Collections _collections;
  final AggregateRepository _aggregates;
  final AccountingRules rules;

  Future<FinancialEventIndexEntry?> find(
    StoreReader reader,
    String fingerprint,
  ) async {
    final document = await reader.get(
      _collections.financialEventIndex,
      fingerprint,
    );
    return document == null
        ? null
        : FinancialEventIndexEntry.fromJson(document);
  }

  void put(StoreTransaction tx, FinancialEventIndexEntry entry) => tx.set(
    _collections.financialEventIndex,
    entry.eventFingerprint,
    entry.toJson(),
  );

  /// Applies [entry] unless an entry with the same fingerprint is already
  /// applied. Returns the stored entry.
  Future<FinancialEventIndexEntry> apply(
    StoreTransaction tx,
    FinancialEventIndexEntry entry,
  ) async {
    final existing = await find(tx, entry.eventFingerprint);
    if (existing != null && existing.isApplied) return existing;

    var prepared = entry.copyWith(
      processingStatus: ProcessingStatus.applied,
      appliedAggregatePeriod: rules.aggregateDayFor(entry.occurredAt),
    );
    if (prepared.eventType == FinancialEventType.creditCardBillPayment) {
      prepared = await _reconcileCardPayment(tx, prepared);
    }
    await _write(tx, prepared, 1);
    put(tx, prepared);
    return prepared;
  }

  /// Takes back the effects of an applied entry. The entry stays in the
  /// index so the same source event is not imported again.
  Future<FinancialEventIndexEntry?> reverse(
    StoreTransaction tx,
    String fingerprint, {
    ProcessingStatus status = ProcessingStatus.reversed,
  }) async {
    final existing = await find(tx, fingerprint);
    if (existing == null) return null;
    if (existing.isApplied) {
      await _write(tx, existing, -1);
      if (existing.eventType == FinancialEventType.creditCardBillPayment) {
        await _promotePaymentPartner(tx, existing);
      }
    }
    final updated = existing.copyWith(
      processingStatus: status,
      appliedAggregatePeriod: null,
      statementId: null,
      reconciliationGroupId: null,
      appliesToLiability: true,
    );
    put(tx, updated);
    return updated;
  }

  /// Reverses the previous contribution of an event and applies the
  /// corrected one, atomically.
  Future<FinancialEventIndexEntry> correct(
    StoreTransaction tx,
    String fingerprint,
    FinancialEventIndexEntry Function(FinancialEventIndexEntry current) update,
  ) async {
    final reversed = await reverse(tx, fingerprint);
    if (reversed == null) {
      throw StateError('No financial event with fingerprint $fingerprint');
    }
    return apply(tx, update(reversed));
  }

  Future<void> _write(
    StoreTransaction tx,
    FinancialEventIndexEntry entry,
    int sign,
  ) async {
    final effects = rules.effectsOf(entry);
    Map<String, int> signed(Map<String, int> values) => {
      for (final value in values.entries) value.key: value.value * sign,
    };
    await _aggregates.applyDeltas(
      tx,
      dayKey: entry.appliedAggregatePeriod!,
      currency: entry.currency,
      metrics: signed(effects.metrics),
      monthlyMetrics: signed(effects.monthlyMetrics),
    );
    for (final counter in effects.counters) {
      final collection = _collectionOf(counter.target);
      final Json? document = await tx.get(collection, counter.documentId);
      if (document == null) continue;
      document[counter.field] =
          (document[counter.field] as int? ?? 0) + counter.delta * sign;
      tx.set(collection, counter.documentId, document);
    }
    final record = _contributionRecordOf(entry);
    if (record != null) {
      if (sign > 0) {
        tx.set(_collections.goalContributions, record.id, record.toJson());
      } else {
        tx.delete(_collections.goalContributions, record.id);
      }
    }
  }

  /// Savings movements leave a funding-history record on their goal or
  /// savings allocation for as long as the event is applied.
  GoalContribution? _contributionRecordOf(FinancialEventIndexEntry entry) {
    final owner = entry.goalId != null
        ? FundingOwner.goal(entry.goalId!)
        : entry.savingsAllocationId != null
        ? FundingOwner.savings(entry.savingsAllocationId!)
        : null;
    final kind = switch (entry.eventType) {
      FinancialEventType.goalContribution =>
        GoalContributionKind.cashContribution,
      FinancialEventType.goalWithdrawal => GoalContributionKind.cashWithdrawal,
      FinancialEventType.investmentContribution =>
        GoalContributionKind.investmentContribution,
      FinancialEventType.investmentWithdrawal =>
        GoalContributionKind.investmentWithdrawal,
      _ => null,
    };
    if (owner == null || kind == null) return null;
    return GoalContribution(
      id: GoalContribution.idForEvent(entry.eventFingerprint),
      owner: owner,
      kind: kind,
      amountMinor: entry.amountMinor,
      currency: entry.currency,
      occurredAt: entry.occurredAt,
      holdingId: entry.investmentId,
    );
  }

  String _collectionOf(CounterTarget target) => switch (target) {
    CounterTarget.account => _collections.accounts,
    CounterTarget.creditCard => _collections.creditCards,
    CounterTarget.statement => _collections.creditCardStatements,
    CounterTarget.goal => _collections.goals,
    CounterTarget.goalBudgetItem => _collections.goalBudgetItems,
    CounterTarget.savingsAllocation => _collections.savingsAllocations,
  };

  /// A payment can be reported twice: by the bank (debit) and by the issuer
  /// (payment received). The second leg joins the first leg's group and
  /// leaves the liability alone. A first leg settles the oldest unpaid
  /// statement of the card.
  Future<FinancialEventIndexEntry> _reconcileCardPayment(
    StoreTransaction tx,
    FinancialEventIndexEntry entry,
  ) async {
    if (entry.creditCardId == null) return entry;
    final partner = await _findPaymentPartner(tx, entry);
    if (partner != null) {
      final groupId = 'grp-${partner.eventFingerprint}';
      put(tx, partner.copyWith(reconciliationGroupId: groupId));
      return entry.copyWith(
        reconciliationGroupId: groupId,
        appliesToLiability: false,
        statementId: null,
      );
    }
    if (entry.statementId != null) return entry;
    final statements = await tx.list(
      _collections.creditCardStatements,
      where: (document) =>
          document['creditCardId'] == entry.creditCardId &&
          (document['paidMinor'] as int? ?? 0) <
              (document['totalDueMinor'] as int),
    );
    final eligible =
        statements
            .where(
              (document) => !dateFromJson(
                document['statementDate'],
              )!.isAfter(entry.occurredAt.add(const Duration(days: 1))),
            )
            .toList()
          ..sort(
            (a, b) => (a['statementDate'] as String).compareTo(
              b['statementDate'] as String,
            ),
          );
    return eligible.isEmpty
        ? entry
        : entry.copyWith(statementId: eligible.first['id'] as String);
  }

  Future<FinancialEventIndexEntry?> _findPaymentPartner(
    StoreTransaction tx,
    FinancialEventIndexEntry entry,
  ) async {
    final candidates = await tx.list(
      _collections.financialEventIndex,
      where: (document) =>
          document['id'] != entry.eventFingerprint &&
          document['eventType'] ==
              FinancialEventType.creditCardBillPayment.name &&
          document['processingStatus'] == ProcessingStatus.applied.name &&
          document['creditCardId'] == entry.creditCardId &&
          document['amountMinor'] == entry.amountMinor &&
          document['currency'] == entry.currency &&
          document['reconciliationGroupId'] == null &&
          (document['accountId'] == null) != (entry.accountId == null),
    );
    FinancialEventIndexEntry? best;
    Duration? bestGap;
    for (final document in candidates) {
      final candidate = FinancialEventIndexEntry.fromJson(document);
      final gap = candidate.occurredAt.difference(entry.occurredAt).abs();
      if (gap > cardPaymentMatchWindow) continue;
      if (bestGap == null || gap < bestGap) {
        best = candidate;
        bestGap = gap;
      }
    }
    return best;
  }

  /// When the leg that reduced the liability is reversed, the remaining leg
  /// of the group takes over so the settlement is still counted once.
  Future<void> _promotePaymentPartner(
    StoreTransaction tx,
    FinancialEventIndexEntry reversed,
  ) async {
    final groupId = reversed.reconciliationGroupId;
    if (groupId == null) return;
    final partners = await tx.list(
      _collections.financialEventIndex,
      where: (document) =>
          document['reconciliationGroupId'] == groupId &&
          document['id'] != reversed.eventFingerprint,
    );
    for (final document in partners) {
      final partner = FinancialEventIndexEntry.fromJson(document);
      if (!partner.isApplied) continue;
      if (partner.appliesToLiability) {
        put(tx, partner.copyWith(reconciliationGroupId: null));
        continue;
      }
      await _write(tx, partner, -1);
      final promoted = partner.copyWith(
        reconciliationGroupId: null,
        appliesToLiability: true,
        statementId: reversed.statementId,
      );
      await _write(tx, promoted, 1);
      put(tx, promoted);
    }
  }
}
