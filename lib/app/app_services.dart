import 'dart:async';

import '../core/clock.dart';
import '../core/id_generator.dart';
import '../core/storage/collections.dart';
import '../core/storage/document_store.dart';
import '../features/accounts/data/accounts_repository.dart';
import '../features/events/application/aggregate_auditor.dart';
import '../features/events/application/financial_event_processor.dart';
import '../features/events/data/aggregate_repository.dart';
import '../features/events/domain/accounting_rules.dart';
import '../features/ingestion/application/event_classifier.dart';
import '../features/ingestion/application/ingestion_pipeline.dart';
import '../features/ingestion/application/review_service.dart';
import '../features/ingestion/application/sms_auto_importer.dart';
import '../features/ingestion/application/sync_engine.dart';
import '../features/ingestion/data/category_repository.dart';
import '../features/ingestion/data/ingestion_repository.dart';
import '../features/ingestion/data/push_message_source.dart';
import '../features/ingestion/data/sms_inbox_source.dart';
import '../features/ingestion/domain/financial_message_parser.dart';
import '../features/ingestion/domain/source_checkpoint.dart';
import '../features/insights/application/analytics_service.dart';
import '../features/insights/application/insights_service.dart';
import '../features/insights/application/saved_views_service.dart';
import '../features/insights/data/analytics_repository.dart';
import '../features/insights/data/saved_view_repository.dart';
import '../features/insights/domain/salary.dart';
import '../features/investments/application/investment_service.dart';
import '../features/investments/data/investment_repository.dart';

/// Composition root: builds every repository and service once and wires
/// them to the same store, clock and user.
class AppServices {
  AppServices({
    required this.store,
    this.clock = const SystemClock(),
    String userId = 'local',
    Duration? localOffset,
    SmsGateway? smsGateway,
    bool countBuiltInRules = true,
  }) : collections = Collections(userId),
       localOffset = localOffset ?? DateTime.now().timeZoneOffset {
    accounts = AccountsRepository(store, collections);
    aggregates = AggregateRepository(store, collections);
    processor = FinancialEventProcessor(
      collections,
      aggregates,
      rules: AccountingRules(reportingOffset: this.localOffset),
    );
    auditor = AggregateAuditor(store, collections, processor.rules);
    investmentRepository = InvestmentRepository(store, collections);
    investments = InvestmentService(
      store: store,
      repository: investmentRepository,
      processor: processor,
      clock: clock,
      ids: ids,
    );
    ingestion = IngestionRepository(store, collections);
    categories = CategoryRepository(store, collections, ids);
    pipeline = IngestionPipeline(
      store: store,
      accounts: accounts,
      repository: ingestion,
      processor: processor,
      clock: clock,
      parser: FinancialMessageParser(localOffset: this.localOffset),
      classifier: EventClassifier(countBuiltInRules: countBuiltInRules),
    );
    sync = SyncEngine(
      repository: ingestion,
      pipeline: pipeline,
      clock: clock,
      userId: userId,
    );
    pasteSource = PushMessageSource(
      sourceId: 'pasted-messages',
      sourceType: SourceType.manual,
      clock: clock,
    );
    sync.register(pasteSource);
    if (smsGateway != null) {
      final smsSource = SmsInboxSource(gateway: smsGateway, clock: clock);
      sync.register(smsSource);
      smsImporter = SmsAutoImporter(
        source: smsSource,
        sync: sync,
        onImported: (report) {
          if (report.applied > 0 || report.queuedForReview > 0) {
            unawaited(recheckReview());
          }
        },
      );
    }
    review = ReviewService(
      store: store,
      repository: ingestion,
      accounts: accounts,
      processor: processor,
      clock: clock,
      ids: ids,
      rereader: sync.recheck,
    );
    // New accounts, cards or rules can settle what waits for a category.
    // Rules are only written by the user; commits that record events are
    // left out.
    store.changes.listen((paths) {
      if (paths.contains(collections.categoryRules) ||
          (!paths.contains(collections.financialEventIndex) &&
              (paths.contains(collections.accounts) ||
                  paths.contains(collections.creditCards)))) {
        unawaited(recheckReview());
      }
    });
    salary = SalaryService(
      store: store,
      collections: collections,
      clock: clock,
      ids: ids,
    );
    analytics = AnalyticsService(
      repository: AnalyticsRepository(store, collections),
      ingestion: ingestion,
      clock: clock,
      reportingOffset: this.localOffset,
    );
    savedViews = SavedViewService(
      store: store,
      repository: SavedViewRepository(store, collections),
      clock: clock,
      ids: ids,
    );
    insights = InsightsService(
      aggregates: aggregates,
      salary: salary,
      investments: investments,
      ingestion: ingestion,
      clock: clock,
      analytics: analytics,
      reportingOffset: this.localOffset,
    );
  }

  final DocumentStore store;
  final Clock clock;
  final Collections collections;

  /// Offset from UTC of the user's calendar and of message timestamps.
  final Duration localOffset;
  final IdGenerator ids = IdGenerator();

  late final AccountsRepository accounts;
  late final AggregateRepository aggregates;
  late final FinancialEventProcessor processor;
  late final AggregateAuditor auditor;
  late final InvestmentRepository investmentRepository;
  late final InvestmentService investments;
  late final IngestionRepository ingestion;
  late final CategoryRepository categories;
  late final IngestionPipeline pipeline;
  late final SyncEngine sync;
  late final PushMessageSource pasteSource;

  /// Imports the phone's SMS inbox; null where there is no inbox to read.
  SmsAutoImporter? smsImporter;
  late final ReviewService review;
  late final SalaryService salary;
  late final AnalyticsService analytics;
  late final SavedViewService savedViews;
  late final InsightsService insights;

  Future<RecheckResult>? _recheck;
  bool _recheckAgain = false;

  /// Classifies what waits for a category again, for example after
  /// accounts, cards or rules changed. Calls made during a run lead to one
  /// more run.
  Future<RecheckResult> recheckReview() {
    final running = _recheck;
    if (running != null) {
      _recheckAgain = true;
      return running;
    }
    return _recheck = _runRecheck().whenComplete(() => _recheck = null);
  }

  Future<RecheckResult> _runRecheck() async {
    var resolved = 0;
    var refreshed = 0;
    do {
      _recheckAgain = false;
      final result = await review.recheckPending();
      resolved += result.resolved;
      refreshed = result.refreshed;
    } while (_recheckAgain);
    return RecheckResult(resolved: resolved, refreshed: refreshed);
  }

  /// The user's local date and time.
  DateTime get localNow => clock.nowUtc().add(localOffset);

  /// The instant to record for something that happened on [localDay]: now
  /// when it is today or unset, otherwise noon of that day.
  DateTime instantFor(DateTime? localDay) {
    final today = localNow;
    if (localDay == null ||
        (localDay.year == today.year &&
            localDay.month == today.month &&
            localDay.day == today.day)) {
      return clock.nowUtc();
    }
    return DateTime.utc(
      localDay.year,
      localDay.month,
      localDay.day,
      12,
    ).subtract(localOffset);
  }
}
