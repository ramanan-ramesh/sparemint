import '../../../core/json.dart';
import '../../events/domain/financial_event_type.dart';

/// Why an event waits for the user, in the order the inbox shows them:
/// new events, events needing a category, ambiguous transfers, possible
/// card payments. Parsing failures follow in their own section.
enum ReviewReason {
  newEvent('New event'),
  needsCategory('Needs a category'),
  ambiguousTransfer('Transfer or spending?'),
  possibleCardPayment('Possible card payment');

  const ReviewReason(this.label);

  final String label;
}

/// The minimum a user needs to confirm or correct an event. Deleted as soon
/// as the event is reviewed; never a transaction history.
class PendingReviewItem {
  const PendingReviewItem({
    required this.id,
    required this.amountMinor,
    required this.currency,
    required this.occurredAt,
    required this.suggestedType,
    required this.confidence,
    required this.reason,
    required this.sourceReference,
    required this.paymentSource,
    required this.createdAt,
    this.outflow = true,
    this.cardSide = false,
    this.merchantName,
    this.merchantId,
    this.merchantKey,
    this.accountId,
    this.creditCardId,
    this.suggestedCategoryId,
    this.suggestedCreditCardId,
    this.suggestedCounterAccountId,
    this.counterpartFingerprint,
    this.explanation = '',
  });

  factory PendingReviewItem.fromJson(Json json) => PendingReviewItem(
    id: json['id'] as String,
    amountMinor: json['amountMinor'] as int,
    currency: json['currency'] as String,
    occurredAt: dateFromJson(json['occurredAt'])!,
    suggestedType: enumFromJson(
      FinancialEventType.values,
      json['suggestedType'],
      FinancialEventType.unknown,
    ),
    confidence: (json['confidence'] as num).toDouble(),
    reason: enumFromJson(
      ReviewReason.values,
      json['reason'],
      ReviewReason.newEvent,
    ),
    sourceReference: json['sourceReference'] as String,
    paymentSource: json['paymentSource'] as String,
    createdAt: dateFromJson(json['createdAt'])!,
    outflow: json['outflow'] as bool? ?? true,
    cardSide: json['cardSide'] as bool? ?? false,
    merchantName: json['merchantName'] as String?,
    merchantId: json['merchantId'] as String?,
    merchantKey: json['merchantKey'] as String?,
    accountId: json['accountId'] as String?,
    creditCardId: json['creditCardId'] as String?,
    suggestedCategoryId: json['suggestedCategoryId'] as String?,
    suggestedCreditCardId: json['suggestedCreditCardId'] as String?,
    suggestedCounterAccountId: json['suggestedCounterAccountId'] as String?,
    counterpartFingerprint: json['counterpartFingerprint'] as String?,
    explanation: json['explanation'] as String? ?? '',
  );

  /// Fingerprint of the index entry this item belongs to.
  final String id;
  final int amountMinor;
  final String currency;
  final DateTime occurredAt;
  final FinancialEventType suggestedType;

  /// 0 to 1, computed from which rules did and did not match.
  final double confidence;
  final ReviewReason reason;

  /// Short label of where the event came from, for example `sms`.
  final String sourceReference;

  /// Label of the paying instrument, for example `HDFC Savings ••1234`.
  final String paymentSource;
  final DateTime createdAt;

  /// Whether money left the instrument, and whether the event was seen
  /// from a credit card. Together they decide which types are possible.
  final bool outflow;
  final bool cardSide;
  final String? merchantName;
  final String? merchantId;
  final String? merchantKey;
  final String? accountId;
  final String? creditCardId;
  final String? suggestedCategoryId;
  final String? suggestedCreditCardId;
  final String? suggestedCounterAccountId;

  /// The opposite leg when this looks like half of an own-account transfer.
  final String? counterpartFingerprint;

  /// The rule that produced the suggestion.
  final String explanation;

  Json toJson() => {
    'id': id,
    'amountMinor': amountMinor,
    'currency': currency,
    'occurredAt': dateToJson(occurredAt),
    'suggestedType': suggestedType.name,
    'confidence': confidence,
    'reason': reason.name,
    'sourceReference': sourceReference,
    'paymentSource': paymentSource,
    'createdAt': dateToJson(createdAt),
    'outflow': outflow,
    'cardSide': cardSide,
    'merchantName': merchantName,
    'merchantId': merchantId,
    'merchantKey': merchantKey,
    'accountId': accountId,
    'creditCardId': creditCardId,
    'suggestedCategoryId': suggestedCategoryId,
    'suggestedCreditCardId': suggestedCreditCardId,
    'suggestedCounterAccountId': suggestedCounterAccountId,
    'counterpartFingerprint': counterpartFingerprint,
    'explanation': explanation,
  }..removeWhere((key, value) => value == null);
}

enum FailureStatus { needsRetry, unsupported }

/// Marker for a financial message that could not be processed. It holds a
/// reference to the message, never its content.
class ProcessingFailure {
  const ProcessingFailure({
    required this.id,
    required this.sourceId,
    required this.nativeId,
    required this.receivedAtUtc,
    required this.reason,
    required this.parserVersion,
    this.attempts = 1,
    this.status = FailureStatus.needsRetry,
  });

  factory ProcessingFailure.fromJson(Json json) => ProcessingFailure(
    id: json['id'] as String,
    sourceId: json['sourceId'] as String,
    nativeId: json['nativeId'] as String,
    receivedAtUtc: dateFromJson(json['receivedAtUtc'])!,
    reason: json['reason'] as String,
    parserVersion: json['parserVersion'] as int? ?? 0,
    attempts: json['attempts'] as int? ?? 1,
    status: enumFromJson(
      FailureStatus.values,
      json['status'],
      FailureStatus.needsRetry,
    ),
  );

  /// Source reference hash of the message.
  final String id;
  final String sourceId;
  final String nativeId;
  final DateTime receivedAtUtc;

  /// Short reason code such as `amount_not_found`.
  final String reason;
  final int parserVersion;
  final int attempts;
  final FailureStatus status;

  String get reasonLabel => switch (reason) {
    'amount_not_found' => 'No amount could be read',
    'unrecognised_format' => 'Unrecognised message format',
    'statement_card_not_found' => 'Statement without a card number',
    'statement_incomplete' => 'Statement without total or due date',
    'invalid_row' => 'Statement row could not be read',
    _ => 'Could not be processed',
  };

  ProcessingFailure copyWith({
    String? reason,
    int? attempts,
    FailureStatus? status,
    int? parserVersion,
  }) => ProcessingFailure(
    id: id,
    sourceId: sourceId,
    nativeId: nativeId,
    receivedAtUtc: receivedAtUtc,
    reason: reason ?? this.reason,
    parserVersion: parserVersion ?? this.parserVersion,
    attempts: attempts ?? this.attempts,
    status: status ?? this.status,
  );

  Json toJson() => {
    'id': id,
    'sourceId': sourceId,
    'nativeId': nativeId,
    'receivedAtUtc': dateToJson(receivedAtUtc),
    'reason': reason,
    'parserVersion': parserVersion,
    'attempts': attempts,
    'status': status.name,
  };
}

/// Convenience cache of recently processed events so that a wrong
/// categorisation can be corrected. Local only, capped, and never read by
/// any financial calculation.
class RecentActivity {
  const RecentActivity({
    required this.id,
    required this.title,
    required this.amountMinor,
    required this.currency,
    required this.occurredAt,
    required this.eventType,
    required this.processedAt,
    this.categoryId,
    this.splits = const {},
    this.merchantKey,
    this.autoApplied = false,
  });

  factory RecentActivity.fromJson(Json json) => RecentActivity(
    id: json['id'] as String,
    title: json['title'] as String,
    amountMinor: json['amountMinor'] as int,
    currency: json['currency'] as String,
    occurredAt: dateFromJson(json['occurredAt'])!,
    eventType: enumFromJson(
      FinancialEventType.values,
      json['eventType'],
      FinancialEventType.unknown,
    ),
    processedAt: dateFromJson(json['processedAt'])!,
    categoryId: json['categoryId'] as String?,
    splits: intMapFromJson(json['splits']),
    merchantKey: json['merchantKey'] as String?,
    autoApplied: json['autoApplied'] as bool? ?? false,
  );

  static const int capacity = 30;

  /// Fingerprint of the index entry.
  final String id;
  final String title;
  final int amountMinor;
  final String currency;
  final DateTime occurredAt;
  final FinancialEventType eventType;
  final DateTime processedAt;
  final String? categoryId;

  /// Amount per category when the expense is split; empty otherwise.
  final Map<String, int> splits;
  final String? merchantKey;
  final bool autoApplied;

  Json toJson() => {
    'id': id,
    'title': title,
    'amountMinor': amountMinor,
    'currency': currency,
    'occurredAt': dateToJson(occurredAt),
    'eventType': eventType.name,
    'processedAt': dateToJson(processedAt),
    'categoryId': categoryId,
    'splits': splits.isEmpty ? null : splits,
    'merchantKey': merchantKey,
    'autoApplied': autoApplied,
  };
}
