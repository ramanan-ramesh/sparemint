import 'package:sparemint/core/clock.dart';
import 'package:sparemint/core/id_generator.dart';
import 'package:sparemint/core/storage/collections.dart';
import 'package:sparemint/core/storage/document_store.dart';
import 'package:sparemint/core/storage/in_memory_document_store.dart';
import 'package:sparemint/features/accounts/data/accounts_repository.dart';
import 'package:sparemint/features/accounts/domain/bank_account.dart';
import 'package:sparemint/features/accounts/domain/credit_card.dart';
import 'package:sparemint/features/events/application/financial_event_processor.dart';
import 'package:sparemint/features/events/data/aggregate_repository.dart';
import 'package:sparemint/features/events/domain/financial_aggregate.dart';
import 'package:sparemint/features/events/domain/financial_event_index_entry.dart';
import 'package:sparemint/features/events/domain/financial_event_type.dart';
import 'package:sparemint/features/goals/application/goal_service.dart';
import 'package:sparemint/features/goals/data/goal_repository.dart';
import 'package:sparemint/features/goals/domain/goal_funding_records.dart';

/// Wires the accounting core against an in-memory store with one bank
/// account (`bank`, ••1234), a second own account (`bank2`, ••5678) and one
/// credit card (`card`, ••4321).
class AccountingHarness {
  AccountingHarness({DocumentStore? store, DateTime? now})
    : store = store ?? InMemoryDocumentStore(),
      clock = FixedClock(now ?? DateTime.utc(2026, 12, 20, 10)) {
    accounts = AccountsRepository(this.store, collections);
    aggregates = AggregateRepository(this.store, collections);
    processor = FinancialEventProcessor(collections, aggregates);
    goalRepository = GoalRepository(this.store, collections);
    goals = GoalService(
      store: this.store,
      repository: goalRepository,
      processor: processor,
      clock: clock,
      ids: ids,
      holdings: holdings,
    );
  }

  final DocumentStore store;
  final FixedClock clock;
  final Collections collections = const Collections('test');
  late final AccountsRepository accounts;
  late final AggregateRepository aggregates;
  late final FinancialEventProcessor processor;
  late final GoalRepository goalRepository;
  late final GoalService goals;
  final IdGenerator ids = IdGenerator();
  final FakeHoldings holdings = FakeHoldings();
  int _sequence = 0;

  Future<void> seedInstruments() async {
    final created = DateTime.utc(2026);
    await accounts.saveAccount(
      BankAccount(
        id: 'bank',
        name: 'HDFC Savings',
        institution: 'HDFC',
        last4: '1234',
        currency: 'INR',
        balanceMinor: 10000000,
        createdAt: created,
      ),
    );
    await accounts.saveAccount(
      BankAccount(
        id: 'bank2',
        name: 'ICICI Savings',
        institution: 'ICICI',
        last4: '5678',
        currency: 'INR',
        balanceMinor: 5000000,
        createdAt: created.add(const Duration(days: 1)),
      ),
    );
    await accounts.saveCard(
      CreditCard(
        id: 'card',
        name: 'Axis Ace',
        issuer: 'AXIS',
        last4: '4321',
        currency: 'INR',
        createdAt: created,
      ),
    );
  }

  FinancialEventIndexEntry entry(
    FinancialEventType type,
    int amountMinor, {
    String? fingerprint,
    DateTime? at,
    String currency = 'INR',
    String? accountId,
    String? counterAccountId,
    String? creditCardId,
    String? categoryId,
    String? merchantId,
    String? goalId,
    String? goalBudgetItemId,
    String? savingsAllocationId,
    bool dividendReinvested = false,
  }) => FinancialEventIndexEntry(
    eventFingerprint: fingerprint ?? 'evt-${_sequence++}',
    occurredAt: at ?? clock.nowUtc(),
    amountMinor: amountMinor,
    currency: currency,
    eventType: type,
    accountId: accountId,
    counterAccountId: counterAccountId,
    creditCardId: creditCardId,
    categoryId: categoryId,
    merchantId: merchantId,
    goalId: goalId,
    goalBudgetItemId: goalBudgetItemId,
    savingsAllocationId: savingsAllocationId,
    dividendReinvested: dividendReinvested,
  );

  Future<FinancialEventIndexEntry> apply(FinancialEventIndexEntry entry) =>
      store.runTransaction((tx) => processor.apply(tx, entry));

  Future<FinancialAggregate> month([
    String key = '2026-12',
    String currency = 'INR',
  ]) => aggregates.month(key, currency);

  Future<int> balance(String accountId) async =>
      (await store.get(collections.accounts, accountId))!['balanceMinor']
          as int;

  Future<int> outstanding([String cardId = 'card']) async =>
      (await store.get(collections.creditCards, cardId))!['outstandingMinor']
          as int;
}

/// Stands in for the investment feature when valuing goal allocations.
class FakeHoldings implements HoldingValueSource {
  final Map<String, HoldingValue> values = {};

  void put(
    String id, {
    required int valueMinor,
    required int costMinor,
    double units = 100,
    String currency = 'INR',
  }) => values[id] = HoldingValue(
    holdingId: id,
    name: id,
    currency: currency,
    units: units,
    currentValueMinor: valueMinor,
    costBasisMinor: costMinor,
  );

  @override
  Future<Map<String, HoldingValue>> holdingValues(StoreReader reader) async =>
      values;
}
