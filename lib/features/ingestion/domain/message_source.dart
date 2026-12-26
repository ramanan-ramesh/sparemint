import 'parsed_event.dart';
import 'source_checkpoint.dart';

/// A message as delivered by a source. It only lives in memory while it is
/// processed; the body is never persisted.
class SourceMessage {
  const SourceMessage({
    required this.nativeId,
    required this.receivedAtUtc,
    this.body = '',
    this.sender = '',
    this.preParsed,
  });

  /// Provider-native identifier: message id, IMAP UID, SMS id, event id or
  /// statement row fingerprint.
  final String nativeId;
  final DateTime receivedAtUtc;
  final String sender;
  final String body;

  /// Set by structured sources such as statement imports that do not need
  /// the text parser.
  final ParseOutcome? preParsed;
}

class FetchRequest {
  const FetchRequest({
    this.cursorValue,
    this.sinceUtc,
    this.afterNativeId,
    this.isResync = false,
  });

  final String? cursorValue;

  /// Lower time bound, already widened by the source's overlap window.
  final DateTime? sinceUtc;
  final String? afterNativeId;

  /// True for the bounded resynchronisation after an invalid cursor.
  final bool isResync;
}

class FetchResult {
  const FetchResult(this.messages, {this.nextCursorValue});

  final List<SourceMessage> messages;
  final String? nextCursorValue;
}

/// Thrown by a source when the provider rejects the stored cursor, for
/// example an expired history id or a changed IMAP UIDVALIDITY.
class InvalidCursorException implements Exception {
  const InvalidCursorException([this.message = 'The sync cursor is invalid']);

  final String message;

  @override
  String toString() => message;
}

/// A connected source of financial messages for one provider account.
abstract class MessageSource {
  /// Stable id, also the id of the source's checkpoint.
  String get sourceId;

  SourceType get sourceType;

  String get providerAccountId;

  CursorType get cursorType;

  /// How far timestamp polling reaches back to catch delayed messages.
  Duration get overlapWindow => Duration.zero;

  /// Upper bound of the window that is re-read after an invalid cursor.
  Duration get resyncWindow => const Duration(days: 30);

  Future<FetchResult> fetch(FetchRequest request);

  /// Messages received at or after [sinceUtc] that are still available,
  /// oldest first, so that events waiting to be categorised can be
  /// classified again. Must not advance the checkpoint or consume queued
  /// messages.
  Future<List<SourceMessage>> reread(DateTime sinceUtc) async => const [];
}
