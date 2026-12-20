import 'package:flutter_test/flutter_test.dart';
import 'package:sparemint/core/storage/in_memory_document_store.dart';
import 'package:sparemint/core/storage/journaled_document_store.dart';
import 'package:sparemint/core/storage/key_value_backend.dart';
import 'package:sparemint/features/ingestion/application/ingestion_pipeline.dart';
import 'package:sparemint/features/ingestion/data/push_message_source.dart';
import 'package:sparemint/features/ingestion/data/statement_import_source.dart';
import 'package:sparemint/features/ingestion/domain/source_checkpoint.dart';

import '../support/accounting_harness.dart';

final DateTime t0 = DateTime.utc(2026, 12, 20, 8);

String purchase(int rupees, String merchant) =>
    'Rs.$rupees.00 spent on Axis Bank Card XX4321 at $merchant. Avl Lmt '
    'Rs.50,000';

void main() {
  late AccountingHarness h;

  setUp(() async {
    h = AccountingHarness();
    await h.seedInstruments();
  });

  test('resumes from the stored cursor after a successful sync', () async {
    final source = FakeSource('gmail')
      ..deliver('m1', purchase(500, 'SWIGGY'), t0)
      ..deliver(
        'm2',
        purchase(300, 'ZOMATO'),
        t0.add(const Duration(hours: 1)),
      );

    final first = await h.sync.sync(source);
    expect(first.applied, 2);
    final checkpoint = (await h.ingestion.checkpoint('gmail'))!;
    expect(checkpoint.syncStatus, SyncStatus.succeeded);
    expect(checkpoint.cursorValue, '2');
    expect(checkpoint.lastProcessedNativeId, 'm2');
    expect(
      checkpoint.lastProcessedTimestampUtc,
      t0.add(const Duration(hours: 1)),
    );
    expect(checkpoint.lastSuccessfulSyncAt, h.clock.nowUtc());

    source.deliver(
      'm3',
      purchase(200, 'UBER'),
      t0.add(const Duration(hours: 2)),
    );
    final second = await h.sync.sync(source);
    expect(source.requests.last.cursorValue, '2');
    expect(second.fetched, 1);
    expect(second.applied, 1);
    expect((await h.month()).expense, 100000);
  });

  test('resumes after an application restart', () async {
    final backend = MemoryKeyValueBackend();
    final source = FakeSource('gmail')
      ..deliver('m1', purchase(500, 'SWIGGY'), t0);

    final beforeRestart = AccountingHarness(
      store: await JournaledDocumentStore.open(backend),
    );
    await beforeRestart.seedInstruments();
    await beforeRestart.sync.sync(source);

    final afterRestart = AccountingHarness(
      store: await JournaledDocumentStore.open(backend),
    );
    expect(
      (await afterRestart.ingestion.checkpoint('gmail'))!.cursorValue,
      '1',
    );
    final idle = await afterRestart.sync.sync(source);
    expect(idle.fetched, 0);

    source.deliver(
      'm2',
      purchase(300, 'ZOMATO'),
      t0.add(const Duration(hours: 1)),
    );
    final resumed = await afterRestart.sync.sync(source);
    expect(resumed.applied, 1);
    expect((await afterRestart.month()).expense, 80000);
    expect(await afterRestart.outstanding(), 80000);
  });

  test('a failure in the middle of a sync never double counts', () async {
    final flaky = FlakyStore(InMemoryDocumentStore());
    h = AccountingHarness(store: flaky);
    await h.seedInstruments();
    final source = FakeSource('gmail')
      ..deliver('m1', purchase(500, 'SWIGGY'), t0)
      ..deliver('m2', purchase(300, 'ZOMATO'), t0.add(const Duration(hours: 1)))
      ..deliver('m3', purchase(200, 'UBER'), t0.add(const Duration(hours: 2)));

    // One transaction marks the attempt, one records m1, the next one fails.
    flaky.failAfter = 2;
    final failed = await h.sync.sync(source);
    expect(failed.status, SyncStatus.failed);
    var checkpoint = (await h.ingestion.checkpoint('gmail'))!;
    expect(checkpoint.syncStatus, SyncStatus.failed);
    expect(checkpoint.cursorValue, isNull, reason: 'cursor must not advance');
    expect(checkpoint.lastError, contains('Simulated storage failure'));
    expect((await h.month()).expense, 50000);

    final retried = await h.sync.sync(source);
    expect(retried.status, SyncStatus.succeeded);
    expect(retried.count(IngestionOutcome.duplicate), 1);
    expect(retried.applied, 2);
    checkpoint = (await h.ingestion.checkpoint('gmail'))!;
    expect(checkpoint.cursorValue, '3');
    expect(checkpoint.lastError, isNull);
    expect((await h.month()).expense, 100000);
    expect(await h.outstanding(), 100000);
  });

  test(
    'overlapping polling windows catch late messages without duplicates',
    () async {
      final source =
          FakeSource(
              'sms',
              cursorType: CursorType.timestampNativeId,
              sourceType: SourceType.sms,
              overlapWindow: const Duration(minutes: 10),
            )
            ..deliver('s1', purchase(500, 'SWIGGY'), t0)
            ..deliver(
              's2',
              purchase(300, 'ZOMATO'),
              t0.add(const Duration(minutes: 5)),
            );
      await h.sync.sync(source);

      // s3 was sent before s2 but delivered late; s4 is new.
      source
        ..deliver(
          's3',
          purchase(200, 'UBER'),
          t0.add(const Duration(minutes: 2)),
        )
        ..deliver(
          's4',
          purchase(100, 'OLA'),
          t0.add(const Duration(minutes: 8)),
        );
      final second = await h.sync.sync(source);

      expect(
        source.requests.last.sinceUtc,
        t0.subtract(const Duration(minutes: 5)),
        reason: 'last processed timestamp minus the overlap window',
      );
      expect(source.requests.last.afterNativeId, 's2');
      expect(second.fetched, 4);
      expect(second.count(IngestionOutcome.duplicate), 2);
      expect(second.applied, 2);
      expect((await h.month()).expense, 110000);
    },
  );

  test('the same pasted message or statement file is imported once', () async {
    final paste = PushMessageSource(
      sourceId: 'paste',
      sourceType: SourceType.manual,
      clock: h.clock,
    );
    paste.addText(purchase(500, 'SWIGGY'));
    expect((await h.sync.sync(paste)).applied, 1);
    expect(paste.queued, 1, reason: 'kept until the checkpoint moved past it');
    expect((await h.sync.sync(paste)).fetched, 0);
    expect(paste.queued, 0);
    paste.addText(purchase(500, 'SWIGGY'));
    final again = await h.sync.sync(paste);
    expect(again.count(IngestionOutcome.duplicate), 1);

    StatementImportSource statement() => StatementImportSource(
      providerAccountId: 'card',
      last4: '4321',
      isCreditCard: true,
      importedAtUtc: h.clock.nowUtc(),
      csv:
          'Date,Description,Amount,Type\n'
          '19/12/2026,ZOMATO ONLINE ORDER,300.00,DR\n',
    );
    expect((await h.sync.sync(statement())).applied, 1);
    final reimport = await h.sync.sync(statement());
    expect(reimport.fetched, 0);
    expect(reimport.summary, 'Nothing new to import');
    expect(
      (await h.ingestion.checkpoint('statement:card'))!.cursorValue,
      statement().fileFingerprint,
    );
    expect((await h.month()).expense, 80000);
  });

  test(
    'an expired history cursor triggers a bounded, deduplicated resync',
    () async {
      final source = FakeSource('gmail', resyncWindow: const Duration(days: 7))
        ..deliver('m1', purchase(500, 'SWIGGY'), t0)
        ..deliver(
          'm2',
          purchase(300, 'ZOMATO'),
          t0.add(const Duration(hours: 1)),
        );
      await h.sync.sync(source);

      source
        ..oldestValidHistory = 5
        ..deliver(
          'm3',
          purchase(200, 'UBER'),
          t0.add(const Duration(hours: 2)),
        );
      final report = await h.sync.sync(source);

      expect(report.resynced, isTrue);
      expect(report.status, SyncStatus.succeeded);
      final resync = source.requests.last;
      expect(resync.isResync, isTrue);
      expect(resync.cursorValue, isNull);
      expect(
        resync.sinceUtc,
        t0.add(const Duration(hours: 1)).subtract(const Duration(days: 7)),
        reason: 'bounded window, not a full re-import',
      );
      expect(report.count(IngestionOutcome.duplicate), 2);
      expect(report.applied, 1);
      expect((await h.ingestion.checkpoint('gmail'))!.cursorValue, '3');
      expect((await h.month()).expense, 100000);
    },
  );

  test('a changed IMAP UIDVALIDITY is recovered the same way', () async {
    final source = FakeSource(
      'imap',
      cursorType: CursorType.imapUid,
      sourceType: SourceType.imap,
    )..deliver('1', purchase(500, 'SWIGGY'), t0);
    await h.sync.sync(source);
    expect((await h.ingestion.checkpoint('imap'))!.cursorValue, '1:1');

    source
      ..uidValidity = 2
      ..deliver('2', purchase(300, 'ZOMATO'), t0.add(const Duration(hours: 1)));
    final report = await h.sync.sync(source);

    expect(report.resynced, isTrue);
    expect(report.count(IngestionOutcome.duplicate), 1);
    expect(report.applied, 1);
    expect((await h.ingestion.checkpoint('imap'))!.cursorValue, '2:2');
    expect((await h.month()).expense, 80000);
  });

  group('one event reported by several sources', () {
    test('is merged when no reference is available', () async {
      final sms = FakeSource(
        'sms',
        cursorType: CursorType.timestampNativeId,
        sourceType: SourceType.sms,
      )..deliver('s1', purchase(500, 'SWIGGY'), t0);
      final mail = FakeSource('gmail')
        ..deliver(
          'm1',
          purchase(500, 'SWIGGY'),
          t0.add(const Duration(minutes: 2)),
        );

      expect((await h.sync.sync(sms)).applied, 1);
      final second = await h.sync.sync(mail);
      expect(second.count(IngestionOutcome.mergedAcrossSources), 1);

      expect((await h.month()).expense, 50000);
      expect(await h.outstanding(), 50000);
      final entry = (await h.indexEntries()).single;
      expect(entry.sourceIds, ['sms', 'gmail']);
      expect(entry.sourceReferenceHashes, hasLength(2));
    });

    test('is merged by transaction reference even hours apart', () async {
      String upi(String handle) =>
          'Rs.250.00 debited from A/c XX1234 to VPA $handle@icici (UPI Ref '
          'No 634512345678).';
      final sms = FakeSource(
        'sms',
        cursorType: CursorType.timestampNativeId,
        sourceType: SourceType.sms,
      )..deliver('s1', upi('swiggy'), t0);
      final mail = FakeSource('gmail')
        ..deliver('m1', upi('swiggy'), t0.add(const Duration(hours: 5)));

      await h.sync.sync(sms);
      final second = await h.sync.sync(mail);
      expect(second.count(IngestionOutcome.mergedAcrossSources), 1);
      expect((await h.month()).expense, 25000);
      expect(await h.balance('bank'), 10000000 - 25000);
    });

    test('two equal purchases from one source stay two events', () async {
      final sms =
          FakeSource(
              'sms',
              cursorType: CursorType.timestampNativeId,
              sourceType: SourceType.sms,
            )
            ..deliver('s1', purchase(120, 'STARBUCKS'), t0)
            ..deliver(
              's2',
              purchase(120, 'STARBUCKS'),
              t0.add(const Duration(minutes: 3)),
            );
      expect((await h.sync.sync(sms)).applied, 2);
      expect((await h.month()).expense, 24000);
    });
  });
}
