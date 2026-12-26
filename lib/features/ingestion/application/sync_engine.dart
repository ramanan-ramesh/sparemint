import '../../../core/clock.dart';
import '../data/ingestion_repository.dart';
import '../domain/financial_message_parser.dart';
import '../domain/message_source.dart';
import '../domain/source_checkpoint.dart';
import 'ingestion_pipeline.dart';

class SyncReport {
  SyncReport(this.sourceId);

  final String sourceId;
  final Map<IngestionOutcome, int> counts = {};
  SyncStatus status = SyncStatus.succeeded;
  String? error;

  /// True when the stored cursor was rejected and a bounded window was
  /// re-read instead.
  bool resynced = false;

  int get fetched => counts.values.fold(0, (sum, count) => sum + count);

  int count(IngestionOutcome outcome) => counts[outcome] ?? 0;

  int get applied => count(IngestionOutcome.applied);
  int get queuedForReview => count(IngestionOutcome.queuedForReview);
  int get notSpending => count(IngestionOutcome.notSpending);
  int get failed => count(IngestionOutcome.failed);
  int get skipped =>
      count(IngestionOutcome.duplicate) +
      count(IngestionOutcome.mergedAcrossSources);
  int get excluded =>
      count(IngestionOutcome.excludedOtp) +
      count(IngestionOutcome.excludedNonFinancial);

  String get summary {
    if (status == SyncStatus.failed) return 'Sync failed: $error';
    if (fetched == 0) return 'Nothing new to import';
    final parts = [
      if (applied > 0) '$applied categorised',
      if (queuedForReview > 0) '$queuedForReview to categorise',
      if (notSpending > 0) '$notSpending not spending',
      if (skipped > 0) '$skipped already known',
      if (excluded > 0) '$excluded not financial',
      if (failed > 0) '$failed could not be read',
    ];
    return parts.isEmpty ? 'Nothing new to import' : parts.join(', ');
  }
}

/// Incremental, checkpoint-driven synchronisation of one source.
///
/// 1. Load the last successful checkpoint.
/// 2. Ask the source only for new or possibly unprocessed content.
/// 3. Process each message through the pipeline, which records its outcome
///    durably and idempotently.
/// 4. Advance the checkpoint, and only then.
///
/// If anything fails before step 4 the cursor stays where it was. The next
/// run sees the same messages again and the pipeline skips what it already
/// recorded.
class SyncEngine {
  SyncEngine({
    required this._repository,
    required this._pipeline,
    required this._clock,
    required this._userId,
  });

  final IngestionRepository _repository;
  final IngestionPipeline _pipeline;
  final Clock _clock;
  final String _userId;
  final Map<String, MessageSource> _sources = {};

  void register(MessageSource source) => _sources[source.sourceId] = source;

  MessageSource? source(String sourceId) => _sources[sourceId];

  Iterable<MessageSource> get sources => _sources.values;

  /// Classifies again the events still waiting for a category whose
  /// messages any source can still read, received at or after [sinceUtc].
  /// Nothing new is imported and no checkpoint moves.
  Future<Map<IngestionOutcome, int>> recheck(DateTime sinceUtc) async {
    final counts = <IngestionOutcome, int>{};
    for (final source in _sources.values.toList()) {
      final messages = [...await source.reread(sinceUtc)]
        ..sort((a, b) => a.receivedAtUtc.compareTo(b.receivedAtUtc));
      for (final message in messages) {
        final outcome = await _pipeline.recheck(source, message);
        counts[outcome] = (counts[outcome] ?? 0) + 1;
      }
    }
    return counts;
  }

  /// Whether the source has been synchronised before.
  Future<bool> hasCheckpoint(String sourceId) async =>
      await _repository.checkpoint(sourceId) != null;

  Future<SyncReport> sync(MessageSource source) async {
    final report = SyncReport(source.sourceId);
    final now = _clock.nowUtc();
    final stored = await _repository.checkpoint(source.sourceId);
    final checkpoint =
        (stored ??
                SourceCheckpoint(
                  id: source.sourceId,
                  userId: _userId,
                  sourceType: source.sourceType,
                  providerAccountId: source.providerAccountId,
                  cursorType: source.cursorType,
                ))
            .attempt(now);
    await _repository.saveCheckpoint(checkpoint);

    try {
      FetchResult result;
      try {
        result = await source.fetch(_requestFor(source, checkpoint));
      } on InvalidCursorException {
        // Never re-import everything: re-read a bounded window and let
        // deduplication absorb what was already processed.
        report.resynced = true;
        result = await source.fetch(
          FetchRequest(
            sinceUtc: (checkpoint.lastProcessedTimestampUtc ?? now).subtract(
              source.resyncWindow,
            ),
            isResync: true,
          ),
        );
      }

      final messages = [...result.messages]
        ..sort((a, b) {
          final byTime = a.receivedAtUtc.compareTo(b.receivedAtUtc);
          return byTime != 0 ? byTime : a.nativeId.compareTo(b.nativeId);
        });
      var lastTimestamp = checkpoint.lastProcessedTimestampUtc;
      var lastNativeId = checkpoint.lastProcessedNativeId;
      for (final message in messages) {
        final outcome = await _pipeline.process(source, message);
        report.counts[outcome] = report.count(outcome) + 1;
        if (lastTimestamp == null ||
            !message.receivedAtUtc.isBefore(lastTimestamp)) {
          lastTimestamp = message.receivedAtUtc;
          lastNativeId = message.nativeId;
        }
      }

      await _repository.saveCheckpoint(
        checkpoint.advance(
          nowUtc: now,
          parserVersion: FinancialMessageParser.version,
          cursorValue: result.nextCursorValue,
          lastProcessedTimestampUtc: lastTimestamp,
          lastProcessedNativeId: lastNativeId,
        ),
      );
    } on Object catch (error) {
      report.status = SyncStatus.failed;
      report.error = _describe(error);
      await _repository.saveCheckpoint(checkpoint.fail(report.error!));
    }
    return report;
  }

  FetchRequest _requestFor(MessageSource source, SourceCheckpoint checkpoint) {
    switch (source.cursorType) {
      case CursorType.providerHistoryId:
      case CursorType.imapUid:
      case CursorType.fileFingerprint:
        return FetchRequest(cursorValue: checkpoint.cursorValue);
      case CursorType.timestampNativeId:
        return FetchRequest(
          cursorValue: checkpoint.cursorValue,
          sinceUtc: checkpoint.lastProcessedTimestampUtc?.subtract(
            source.overlapWindow,
          ),
          afterNativeId: checkpoint.lastProcessedNativeId,
        );
      case CursorType.notificationEventId:
        return FetchRequest(
          cursorValue: checkpoint.cursorValue,
          afterNativeId: checkpoint.lastProcessedNativeId,
        );
    }
  }

  /// Error text for the checkpoint. Capped so it can never carry more than
  /// a short technical reason.
  String _describe(Object error) {
    final text = error.toString();
    return text.length > 160 ? text.substring(0, 160) : text;
  }
}
