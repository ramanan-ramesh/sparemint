import 'package:flutter_test/flutter_test.dart';
import 'package:sparemint/features/ingestion/application/sms_auto_importer.dart';
import 'package:sparemint/features/ingestion/application/sync_engine.dart';
import 'package:sparemint/features/ingestion/data/sms_inbox_source.dart';
import 'package:sparemint/features/ingestion/domain/message_source.dart';

import '../support/accounting_harness.dart';
import '../support/test_store.dart';

class FakeSmsGateway implements SmsGateway {
  bool granted = true;
  final List<SourceMessage> inbox = [];
  final List<DateTime> requestedSince = [];

  @override
  Stream<void> get incoming => const Stream.empty();

  @override
  Future<bool> hasPermission() async => granted;

  @override
  Future<bool> requestPermission() async => granted;

  @override
  Future<List<SourceMessage>> readInbox({
    required DateTime sinceUtc,
    required int limit,
  }) async {
    requestedSince.add(sinceUtc);
    return inbox
        .where((m) => !m.receivedAtUtc.isBefore(sinceUtc))
        .take(limit)
        .toList();
  }
}

SourceMessage sms(String id, String body, DateTime at) => SourceMessage(
  nativeId: id,
  receivedAtUtc: at,
  sender: 'AX-HDFCBK',
  body: body,
);

void main() {
  late AccountingHarness h;
  late FakeSmsGateway gateway;
  late SmsAutoImporter importer;

  setUp(() async {
    h = AccountingHarness(await openTestStore());
    await h.seedInstruments();
    gateway = FakeSmsGateway();
    final source = SmsInboxSource(gateway: gateway, clock: h.clock);
    h.sync.register(source);
    importer = SmsAutoImporter(source: source, sync: h.sync);
  });

  final now = DateTime.utc(2026, 12, 20, 10);
  const spend =
      'Rs.500.00 spent on Axis Bank Card XX4321 at SWIGGY. Avl Lmt Rs.50,000';

  test('does nothing without permission', () async {
    gateway.granted = false;
    gateway.inbox.add(sms('1', spend, now));
    expect(await importer.syncNow(), isNull);
    expect(gateway.requestedSince, isEmpty);
  });

  test('asks how far back to look before reading anything', () async {
    gateway.inbox.add(sms('1', spend, now.subtract(const Duration(days: 40))));
    expect(await importer.needsHistoryChoice(), isTrue);
    expect(await importer.syncNow(), isNull);
    expect(gateway.requestedSince, isEmpty);

    final report = (await importer.chooseHistory(const Duration(days: 7)))!;
    expect(report.fetched, 0, reason: 'older than the chosen window');
    expect(gateway.requestedSince.first, now.subtract(const Duration(days: 7)));
    expect(await importer.needsHistoryChoice(), isFalse);
  });

  test('imports existing messages once and then only new ones', () async {
    importer.source.initialWindow = const Duration(days: 30);
    gateway.inbox.addAll([
      sms('1', spend, now.subtract(const Duration(days: 2))),
      sms('2', 'Your OTP is 123456', now.subtract(const Duration(days: 1))),
    ]);
    final first = (await importer.syncNow())!;
    expect(first.fetched, 2);
    expect(first.excluded, 1);

    gateway.inbox.add(sms('3', spend.replaceAll('500', '200'), now));
    final second = (await importer.syncNow())!;
    expect(second.fetched, greaterThanOrEqualTo(1));
    expect(second.applied + second.queuedForReview, 1);
    expect(
      (await h.ingestion.checkpoint('sms-inbox'))!.lastProcessedNativeId,
      '3',
    );
  });

  test('notifies after an import run so Review can be re-checked', () async {
    SyncReport? imported;
    importer = SmsAutoImporter(
      source: importer.source,
      sync: h.sync,
      onImported: (report) => imported = report,
    )..source.initialWindow = const Duration(days: 7);
    gateway.inbox.add(sms('1', spend, now));

    final report = await importer.syncNow();

    expect(report, same(imported));
    expect(imported!.applied, 1);
  });
}
