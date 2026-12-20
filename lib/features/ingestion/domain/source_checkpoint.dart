import '../../../core/json.dart';

enum SourceType {
  gmail,
  imap,
  sms,
  androidNotification,
  statementImport,
  manual,
}

/// How a source remembers where it stopped.
enum CursorType {
  /// Provider-issued history cursor, for example the Gmail history id.
  providerHistoryId,

  /// IMAP `UIDVALIDITY:lastUid`. A changed UIDVALIDITY invalidates it.
  imapUid,

  /// UTC timestamp plus native message id, polled with an overlap window.
  timestampNativeId,

  /// Id of the last pushed notification event. There is no replay.
  notificationEventId,

  /// Fingerprints of the files that were already imported.
  fileFingerprint,
}

enum SyncStatus { idle, syncing, succeeded, failed }

/// Incremental processing state of one connected source and account.
class SourceCheckpoint {
  const SourceCheckpoint({
    required this.id,
    required this.userId,
    required this.sourceType,
    required this.providerAccountId,
    required this.cursorType,
    this.cursorValue,
    this.lastProcessedTimestampUtc,
    this.lastProcessedNativeId,
    this.lastSuccessfulSyncAt,
    this.lastAttemptAt,
    this.syncStatus = SyncStatus.idle,
    this.lastError,
    this.parserVersion = 0,
  });

  factory SourceCheckpoint.fromJson(Json json) => SourceCheckpoint(
    id: json['id'] as String,
    userId: json['userId'] as String,
    sourceType: enumFromJson(
      SourceType.values,
      json['sourceType'],
      SourceType.manual,
    ),
    providerAccountId: json['providerAccountId'] as String,
    cursorType: enumFromJson(
      CursorType.values,
      json['cursorType'],
      CursorType.timestampNativeId,
    ),
    cursorValue: json['cursorValue'] as String?,
    lastProcessedTimestampUtc: dateFromJson(json['lastProcessedTimestampUtc']),
    lastProcessedNativeId: json['lastProcessedNativeId'] as String?,
    lastSuccessfulSyncAt: dateFromJson(json['lastSuccessfulSyncAt']),
    lastAttemptAt: dateFromJson(json['lastAttemptAt']),
    syncStatus: enumFromJson(
      SyncStatus.values,
      json['syncStatus'],
      SyncStatus.idle,
    ),
    lastError: json['lastError'] as String?,
    parserVersion: json['parserVersion'] as int? ?? 0,
  );

  final String id;
  final String userId;
  final SourceType sourceType;
  final String providerAccountId;
  final CursorType cursorType;
  final String? cursorValue;
  final DateTime? lastProcessedTimestampUtc;
  final String? lastProcessedNativeId;
  final DateTime? lastSuccessfulSyncAt;
  final DateTime? lastAttemptAt;
  final SyncStatus syncStatus;
  final String? lastError;
  final int parserVersion;

  SourceCheckpoint attempt(DateTime nowUtc) => _copy(
    lastAttemptAt: nowUtc,
    syncStatus: SyncStatus.syncing,
    lastError: lastError,
  );

  /// The cursor moves only here, after every outcome was durably recorded.
  SourceCheckpoint advance({
    required DateTime nowUtc,
    required int parserVersion,
    String? cursorValue,
    DateTime? lastProcessedTimestampUtc,
    String? lastProcessedNativeId,
  }) => SourceCheckpoint(
    id: id,
    userId: userId,
    sourceType: sourceType,
    providerAccountId: providerAccountId,
    cursorType: cursorType,
    cursorValue: cursorValue ?? this.cursorValue,
    lastProcessedTimestampUtc:
        lastProcessedTimestampUtc ?? this.lastProcessedTimestampUtc,
    lastProcessedNativeId: lastProcessedNativeId ?? this.lastProcessedNativeId,
    lastSuccessfulSyncAt: nowUtc,
    lastAttemptAt: lastAttemptAt,
    syncStatus: SyncStatus.succeeded,
    parserVersion: parserVersion,
  );

  /// Records the failure and leaves the cursor where it was.
  SourceCheckpoint fail(String error) => _copy(
    lastAttemptAt: lastAttemptAt,
    syncStatus: SyncStatus.failed,
    lastError: error,
  );

  SourceCheckpoint _copy({
    required DateTime? lastAttemptAt,
    required SyncStatus syncStatus,
    required String? lastError,
  }) => SourceCheckpoint(
    id: id,
    userId: userId,
    sourceType: sourceType,
    providerAccountId: providerAccountId,
    cursorType: cursorType,
    cursorValue: cursorValue,
    lastProcessedTimestampUtc: lastProcessedTimestampUtc,
    lastProcessedNativeId: lastProcessedNativeId,
    lastSuccessfulSyncAt: lastSuccessfulSyncAt,
    lastAttemptAt: lastAttemptAt,
    syncStatus: syncStatus,
    lastError: lastError,
    parserVersion: parserVersion,
  );

  Json toJson() => {
    'id': id,
    'userId': userId,
    'sourceType': sourceType.name,
    'providerAccountId': providerAccountId,
    'cursorType': cursorType.name,
    'cursorValue': cursorValue,
    'lastProcessedTimestampUtc': dateToJson(lastProcessedTimestampUtc),
    'lastProcessedNativeId': lastProcessedNativeId,
    'lastSuccessfulSyncAt': dateToJson(lastSuccessfulSyncAt),
    'lastAttemptAt': dateToJson(lastAttemptAt),
    'syncStatus': syncStatus.name,
    'lastError': lastError,
    'parserVersion': parserVersion,
  };
}

/// Composite IMAP cursor. UIDs are only comparable within one UIDVALIDITY.
class ImapCursor {
  const ImapCursor(this.uidValidity, this.lastUid);

  final int uidValidity;
  final int lastUid;

  static ImapCursor? tryParse(String? value) {
    final parts = value?.split(':');
    if (parts == null || parts.length != 2) return null;
    final validity = int.tryParse(parts[0]);
    final uid = int.tryParse(parts[1]);
    return validity == null || uid == null ? null : ImapCursor(validity, uid);
  }

  @override
  String toString() => '$uidValidity:$lastUid';
}
