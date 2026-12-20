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
import 'package:sparemint/features/ingestion/application/ingestion_pipeline.dart';
import 'package:sparemint/features/ingestion/application/review_service.dart';
import 'package:sparemint/features/ingestion/application/sync_engine.dart';
import 'package:sparemint/features/ingestion/data/ingestion_repository.dart';
import 'package:sparemint/features/ingestion/domain/financial_message_parser.dart';
import 'package:sparemint/features/ingestion/domain/message_source.dart';
import 'package:sparemint/features/ingestion/domain/source_checkpoint.dart';
import 'package:sparemint/features/investments/application/investment_service.dart';
import 'package:sparemint/features/investments/data/investment_repository.dart';

/// Wires the application services against an in-memory store with one bank
/// account (`bank`, ••1234), a second own account (`bank2`, ••5678) and one
/// credit card (`card`, ••4321). Message dates are read as UTC.
class AccountingHarness {
  AccountingHarness({DocumentStore? store, DateTime? now})
    : store = store ?? InMemoryDocumentStore(),
      clock = FixedClock(now ?? DateTime.utc(2026, 12, 20, 10)) {
    accounts = AccountsRepository(this.store, collections);
    aggregates = AggregateRepository(this.store, collections);
    processor = FinancialEventProcessor(collections, aggregates);
    goalRepository = GoalRepository(this.store, collections);
    investmentRepository = InvestmentRepository(this.store, collections);
    holdings.fallback = investmentRepository;
    investments = InvestmentService(
      store: this.store,
      repository: investmentRepository,
      goals: goalRepository,
      aggregates: aggregates,
      processor: processor,
      clock: clock,
      ids: ids,
    );
    goals = GoalService(
      store: this.store,
      repository: goalRepository,
      processor: processor,
      clock: clock,
      ids: ids,
      holdings: holdings,
    );
    ingestion = IngestionRepository(this.store, collections);
    pipeline = IngestionPipeline(
      store: this.store,
      accounts: accounts,
      repository: ingestion,
      processor: processor,
      clock: clock,
      parser: const FinancialMessageParser(localOffset: Duration.zero),
    );
    sync = SyncEngine(
      repository: ingestion,
      pipeline: pipeline,
      clock: clock,
      userId: collections.userId,
    );
    review = ReviewService(
      store: this.store,
      repository: ingestion,
      accounts: accounts,
      processor: processor,
      pipeline: pipeline,
      clock: clock,
      ids: ids,
      sourceLookup: sync.source,
      investments: investments,
    );
  }

  final DocumentStore store;
  final FixedClock clock;
  final Collections collections = const Collections('test');
  final IdGenerator ids = IdGenerator();
  final FakeHoldings holdings = FakeHoldings();
  late final AccountsRepository accounts;
  late final AggregateRepository aggregates;
  late final FinancialEventProcessor processor;
  late final GoalRepository goalRepository;
  late final GoalService goals;
  late final InvestmentRepository investmentRepository;
  late final InvestmentService investments;
  late final IngestionRepository ingestion;
  late final IngestionPipeline pipeline;
  late final SyncEngine sync;
  late final ReviewService review;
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

  Future<List<FinancialEventIndexEntry>> indexEntries() async =>
      (await store.list(
        collections.financialEventIndex,
      )).map(FinancialEventIndexEntry.fromJson).toList();
}

/// Holding values for goals: real holdings from [fallback], overridden by
/// the fixed [values] a test puts in.
class FakeHoldings implements HoldingValueSource {
  final Map<String, HoldingValue> values = {};
  HoldingValueSource? fallback;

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
  Future<Map<String, HoldingValue>> holdingValues(StoreReader reader) async => {
    ...?await fallback?.holdingValues(reader),
    ...values,
  };
}

/// A scriptable source. Depending on [cursorType] it behaves like a
/// provider with history cursors, an IMAP mailbox or a timestamp-polled
/// inbox.
class FakeSource extends MessageSource {
  FakeSource(
    this.sourceId, {
    this.cursorType = CursorType.providerHistoryId,
    this.sourceType = SourceType.gmail,
    this.overlapWindow = Duration.zero,
    this.resyncWindow = const Duration(days: 30),
  });

  @override
  final String sourceId;

  @override
  final CursorType cursorType;

  @override
  final SourceType sourceType;

  @override
  final Duration overlapWindow;

  @override
  final Duration resyncWindow;

  @override
  String get providerAccountId => 'me@example.com';

  final List<SourceMessage> mailbox = [];
  final List<FetchRequest> requests = [];

  /// History cursors older than this are rejected by the provider.
  int oldestValidHistory = 0;
  int uidValidity = 1;

  void deliver(String nativeId, String body, DateTime at) => mailbox.add(
    SourceMessage(nativeId: nativeId, receivedAtUtc: at, body: body),
  );

  List<SourceMessage> _since(DateTime? since) => [
    for (final message in mailbox)
      if (since == null || !message.receivedAtUtc.isBefore(since)) message,
  ];

  @override
  Future<FetchResult> fetch(FetchRequest request) async {
    requests.add(request);
    switch (cursorType) {
      case CursorType.providerHistoryId:
        final next = mailbox.length.toString();
        if (request.isResync) {
          return FetchResult(_since(request.sinceUtc), nextCursorValue: next);
        }
        final cursor = int.tryParse(request.cursorValue ?? '');
        if (cursor != null && cursor < oldestValidHistory) {
          throw const InvalidCursorException('History id expired');
        }
        return FetchResult(
          mailbox.skip(cursor ?? 0).toList(),
          nextCursorValue: next,
        );
      case CursorType.imapUid:
        final next = ImapCursor(uidValidity, mailbox.length).toString();
        if (request.isResync) {
          return FetchResult(_since(request.sinceUtc), nextCursorValue: next);
        }
        final cursor = ImapCursor.tryParse(request.cursorValue);
        if (cursor != null && cursor.uidValidity != uidValidity) {
          throw const InvalidCursorException('UIDVALIDITY changed');
        }
        return FetchResult(
          mailbox.skip(cursor?.lastUid ?? 0).toList(),
          nextCursorValue: next,
        );
      default:
        return FetchResult(_since(request.sinceUtc));
    }
  }

  @override
  Future<SourceMessage?> fetchByNativeId(String nativeId) async =>
      mailbox.where((message) => message.nativeId == nativeId).firstOrNull;
}

/// Fails one transaction after [failAfter] successful ones, like a crash
/// or a lost connection in the middle of a sync.
class FlakyStore implements DocumentStore {
  FlakyStore(this.inner);

  final InMemoryDocumentStore inner;
  int? failAfter;

  @override
  Stream<Set<String>> get changes => inner.changes;

  @override
  Future<Map<String, dynamic>?> get(String collection, String id) =>
      inner.get(collection, id);

  @override
  Future<List<Map<String, dynamic>>> list(
    String collection, {
    bool Function(Map<String, dynamic> document)? where,
  }) => inner.list(collection, where: where);

  @override
  Future<T> runTransaction<T>(
    Future<T> Function(StoreTransaction transaction) body,
  ) {
    final remaining = failAfter;
    if (remaining != null) {
      if (remaining == 0) {
        failAfter = null;
        return Future.error(StateError('Simulated storage failure'));
      }
      failAfter = remaining - 1;
    }
    return inner.runTransaction(body);
  }
}
