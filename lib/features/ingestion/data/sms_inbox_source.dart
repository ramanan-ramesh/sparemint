import '../../../core/clock.dart';
import '../domain/message_source.dart';
import '../domain/source_checkpoint.dart';

/// Access to the phone's SMS inbox. Implemented natively on Android.
abstract class SmsGateway {
  Future<bool> hasPermission();

  /// Asks the user for read access. Returns whether it was granted.
  Future<bool> requestPermission();

  /// Inbox messages received at or after [sinceUtc], oldest first.
  Future<List<SourceMessage>> readInbox({
    required DateTime sinceUtc,
    required int limit,
  });

  /// Emits when a new message arrives while the app is running.
  Stream<void> get incoming;
}

/// Reads the device's SMS inbox, so existing and newly received messages
/// reach the inbox without being pasted.
///
/// The checkpoint timestamp makes every sync incremental. The first sync
/// reaches back [initialWindow], which the user picks.
class SmsInboxSource extends MessageSource {
  SmsInboxSource({
    required this.gateway,
    required this._clock,
    this.providerAccountId = 'device',
    this.initialWindow,
  });

  static const int batchSize = 500;

  final SmsGateway gateway;
  final Clock _clock;

  /// How far the first sync reaches back; chosen by the user. Zero imports
  /// only messages that arrive from now on.
  Duration? initialWindow;

  @override
  String get sourceId => 'sms-inbox';

  @override
  SourceType get sourceType => SourceType.sms;

  @override
  final String providerAccountId;

  @override
  CursorType get cursorType => CursorType.timestampNativeId;

  /// Covers messages that the telephony provider stamps slightly late.
  @override
  Duration get overlapWindow => const Duration(minutes: 5);

  @override
  Future<FetchResult> fetch(FetchRequest request) async {
    final since =
        request.sinceUtc ??
        _clock.nowUtc().subtract(initialWindow ?? Duration.zero);
    final messages = await gateway.readInbox(sinceUtc: since, limit: batchSize);
    return FetchResult(messages);
  }

  /// Upper bound of inbox pages read by [reread].
  static const int maxRereadPages = 20;

  @override
  Future<List<SourceMessage>> reread(DateTime sinceUtc) async {
    final seen = <String>{};
    final messages = <SourceMessage>[];
    var since = sinceUtc;
    for (var page = 0; page < maxRereadPages; page++) {
      final batch = await gateway.readInbox(sinceUtc: since, limit: batchSize);
      var added = 0;
      for (final message in batch) {
        if (seen.add(message.nativeId)) {
          messages.add(message);
          added++;
        }
      }
      if (batch.length < batchSize || added == 0) break;
      since = batch.last.receivedAtUtc;
    }
    return messages;
  }
}
