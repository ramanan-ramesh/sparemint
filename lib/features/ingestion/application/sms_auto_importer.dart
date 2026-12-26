import 'dart:async';

import '../data/sms_inbox_source.dart';
import '../domain/source_checkpoint.dart';
import 'sync_engine.dart';

/// Keeps the inbox fed from the phone's SMS: once at start, on demand (for
/// example when the app returns to the foreground) and whenever a message
/// arrives while the app runs.
class SmsAutoImporter {
  SmsAutoImporter({required this.source, required this.sync, this.onImported});

  static const int _maxBatches = 20;

  final SmsInboxSource source;
  final SyncEngine sync;

  /// Called after an import run that read at least one message.
  final void Function(SyncReport report)? onImported;
  StreamSubscription<void>? _subscription;
  Future<SyncReport?>? _running;
  bool _again = false;

  /// Starts listening for new messages. Does nothing without permission.
  Future<SyncReport?> start() async {
    _subscription ??= source.gateway.incoming.listen((_) => syncNow());
    return syncNow();
  }

  /// Asks for inbox access if needed, then imports. Null when denied.
  Future<SyncReport?> enable() async {
    if (!await source.gateway.hasPermission() &&
        !await source.gateway.requestPermission()) {
      return null;
    }
    return start();
  }

  /// True when there is nothing imported yet and the user has not said how
  /// far back to look. No message is read until [chooseHistory] is called.
  Future<bool> needsHistoryChoice() async =>
      source.initialWindow == null &&
      await source.gateway.hasPermission() &&
      !await sync.hasCheckpoint(source.sourceId);

  /// Imports the last [window] of existing messages. [Duration.zero] skips
  /// the history and imports only what arrives from now on.
  Future<SyncReport?> chooseHistory(Duration window) {
    source.initialWindow = window;
    return start();
  }

  /// Imports new messages. Calls made during a run lead to one more run.
  Future<SyncReport?> syncNow() {
    final running = _running;
    if (running != null) {
      _again = true;
      return running;
    }
    return _running = _run().whenComplete(() => _running = null);
  }

  Future<SyncReport?> _run() async {
    if (!await source.gateway.hasPermission() || await needsHistoryChoice()) {
      return null;
    }
    SyncReport? total;
    do {
      _again = false;
      for (var i = 0; i < _maxBatches; i++) {
        final report = await sync.sync(source);
        total = _merge(total, report);
        if (report.status == SyncStatus.failed ||
            report.fetched < SmsInboxSource.batchSize) {
          break;
        }
      }
    } while (_again);
    if (total != null && total.fetched > 0) onImported?.call(total);
    return total;
  }

  SyncReport _merge(SyncReport? total, SyncReport next) {
    if (total == null) return next;
    next.counts.forEach(
      (outcome, count) => total.counts[outcome] = total.count(outcome) + count,
    );
    total.status = next.status;
    total.error = next.error;
    return total;
  }

  Future<void> dispose() async {
    await _subscription?.cancel();
    _subscription = null;
  }
}
