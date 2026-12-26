import '../../../core/clock.dart';
import '../../../core/hashing.dart';
import '../domain/message_source.dart';
import '../domain/source_checkpoint.dart';

/// A source that is fed by the app instead of being polled: text the user
/// pastes or shares, or notifications handed over by a platform listener.
///
/// Messages wait in memory until a sync has processed them and advanced the
/// checkpoint past them. Nothing is written to disk.
///
/// When used for Android notifications the usual listener limits apply:
/// only notifications posted while the listener is connected are seen and
/// there is no way to replay missed ones.
class PushMessageSource extends MessageSource {
  PushMessageSource({
    required this.sourceId,
    required this.sourceType,
    required this._clock,
    this.providerAccountId = 'device',
  });

  static const int _rereadCacheSize = 50;

  @override
  final String sourceId;

  @override
  final SourceType sourceType;

  @override
  final String providerAccountId;

  final Clock _clock;
  final List<SourceMessage> _queue = [];
  List<SourceMessage> _inFlight = const [];
  final Map<String, SourceMessage> _recent = {};

  @override
  CursorType get cursorType => sourceType == SourceType.androidNotification
      ? CursorType.notificationEventId
      : CursorType.timestampNativeId;

  int get queued => _queue.length;

  /// Queues pasted text. Paragraphs separated by a blank line are separate
  /// messages. The native id is a hash of the text, so pasting the same
  /// message again is recognised as a duplicate.
  int addText(String text, {DateTime? receivedAtUtc, String sender = ''}) {
    final parts = text
        .split(RegExp(r'\n\s*\n'))
        .map((part) => part.trim())
        .where((part) => part.isNotEmpty);
    var added = 0;
    for (final part in parts) {
      add(
        SourceMessage(
          nativeId: sha256Hex(part.replaceAll(RegExp(r'\s+'), ' ')),
          receivedAtUtc: receivedAtUtc ?? _clock.nowUtc(),
          sender: sender,
          body: part,
        ),
      );
      added++;
    }
    return added;
  }

  /// Queues one event that carries its own provider-native id.
  void add(SourceMessage message) {
    if (_queue.any((queued) => queued.nativeId == message.nativeId)) return;
    _queue.add(message);
  }

  @override
  Future<FetchResult> fetch(FetchRequest request) async {
    // The checkpoint reached the cursor of the previous fetch, so the
    // outcomes of everything handed out then are durable.
    if (_inFlight.isNotEmpty &&
        request.cursorValue == _inFlight.last.nativeId) {
      for (final message in _inFlight) {
        _recent[message.nativeId] = message;
        _queue.remove(message);
      }
      while (_recent.length > _rereadCacheSize) {
        _recent.remove(_recent.keys.first);
      }
    }
    _inFlight = List.of(_queue);
    return FetchResult(
      _inFlight,
      nextCursorValue: _inFlight.isEmpty ? null : _inFlight.last.nativeId,
    );
  }

  /// Only processed messages still held in memory can be read again.
  @override
  Future<List<SourceMessage>> reread(DateTime sinceUtc) async =>
      _recent.values
          .where((message) => !message.receivedAtUtc.isBefore(sinceUtc))
          .toList()
        ..sort((a, b) => a.receivedAtUtc.compareTo(b.receivedAtUtc));
}
