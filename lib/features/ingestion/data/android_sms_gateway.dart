import 'dart:async';

import 'package:flutter/services.dart';

import '../domain/message_source.dart';
import 'sms_inbox_source.dart';

/// [SmsGateway] backed by the Android `ContentResolver` through a platform
/// channel implemented in `MainActivity`.
class AndroidSmsGateway implements SmsGateway {
  AndroidSmsGateway({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('sparemint/sms') {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'incoming') _incoming.add(null);
    });
  }

  final MethodChannel _channel;
  final StreamController<void> _incoming = StreamController<void>.broadcast();

  @override
  Stream<void> get incoming => _incoming.stream;

  @override
  Future<bool> hasPermission() async =>
      await _channel.invokeMethod<bool>('hasPermission') ?? false;

  @override
  Future<bool> requestPermission() async =>
      await _channel.invokeMethod<bool>('requestPermission') ?? false;

  @override
  Future<List<SourceMessage>> readInbox({
    required DateTime sinceUtc,
    required int limit,
  }) async {
    final rows =
        await _channel.invokeListMethod<Map<Object?, Object?>>('readInbox', {
          'sinceMs': sinceUtc.millisecondsSinceEpoch,
          'limit': limit,
        }) ??
        const [];
    return [
      for (final row in rows)
        SourceMessage(
          nativeId: '${row['id']}',
          receivedAtUtc: DateTime.fromMillisecondsSinceEpoch(
            row['date']! as int,
            isUtc: true,
          ),
          sender: row['address'] as String? ?? '',
          body: row['body'] as String? ?? '',
        ),
    ];
  }
}
