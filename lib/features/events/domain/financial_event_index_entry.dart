import '../../../core/json.dart';
import 'financial_event_type.dart';

const Object _keep = Object();

/// Compact per-event metadata used for dedupe, correction and reversal. It
/// deliberately holds no message text or description and is not a
/// transaction history.
class FinancialEventIndexEntry {
  FinancialEventIndexEntry({
    required this.eventFingerprint,
    required this.occurredAt,
    required this.amountMinor,
    required this.currency,
    required this.eventType,
    EventDirection? direction,
    this.sourceReferenceHashes = const [],
    this.sourceIds = const [],
    this.referenceHash,
    this.accountId,
    this.creditCardId,
    this.merchantId,
    this.categoryId,
    this.categorySplits = const {},
    this.tags = const [],
    this.investmentId,
    this.investmentType,
    this.dividendReinvested = false,
    this.gainMinor,
    this.processingStatus = ProcessingStatus.pendingReview,
    this.appliedAggregatePeriod,
  }) : assert(amountMinor >= 0),
       direction = direction ?? eventType.defaultDirection;

  factory FinancialEventIndexEntry.fromJson(Json json) =>
      FinancialEventIndexEntry(
        eventFingerprint: json['id'] as String,
        sourceReferenceHashes: stringListFromJson(
          json['sourceReferenceHashes'],
        ),
        sourceIds: stringListFromJson(json['sourceIds']),
        referenceHash: json['referenceHash'] as String?,
        occurredAt: dateFromJson(json['occurredAt'])!,
        amountMinor: json['amountMinor'] as int,
        currency: json['currency'] as String,
        eventType: enumFromJson(
          FinancialEventType.values,
          json['eventType'],
          FinancialEventType.unknown,
        ),
        direction: enumFromJson(
          EventDirection.values,
          json['direction'],
          EventDirection.outflow,
        ),
        accountId: json['accountId'] as String?,
        creditCardId: json['creditCardId'] as String?,
        merchantId: json['merchantId'] as String?,
        categoryId: json['categoryId'] as String?,
        categorySplits: intMapFromJson(json['categorySplits']),
        tags: stringListFromJson(json['tags']),
        investmentId: json['investmentId'] as String?,
        investmentType: json['investmentType'] as String?,
        dividendReinvested: json['dividendReinvested'] as bool? ?? false,
        gainMinor: json['gainMinor'] as int?,
        processingStatus: enumFromJson(
          ProcessingStatus.values,
          json['processingStatus'],
          ProcessingStatus.pendingReview,
        ),
        appliedAggregatePeriod: json['appliedAggregatePeriod'] as String?,
      );

  final String eventFingerprint;

  /// Hashes of every source message known to describe this event.
  final List<String> sourceReferenceHashes;
  final List<String> sourceIds;

  /// Hash of the bank or network transaction reference, when one was found.
  final String? referenceHash;
  final DateTime occurredAt;
  final int amountMinor;
  final String currency;
  final FinancialEventType eventType;
  final EventDirection direction;

  /// The account or card the event was paid with, when it is one of the
  /// user's own.
  final String? accountId;
  final String? creditCardId;
  final String? merchantId;
  final String? categoryId;

  /// Amount per category when one expense is divided between categories.
  /// Empty when the whole amount belongs to [categoryId]; otherwise the parts
  /// add up to [amountMinor].
  final Map<String, int> categorySplits;

  /// Free-form labels, such as a trip or a project, added next to the
  /// category. They never change what counts in a category.
  final List<String> tags;
  final String? investmentId;
  final String? investmentType;
  final bool dividendReinvested;

  /// Realised gain or loss carried by an investment withdrawal.
  final int? gainMinor;
  final ProcessingStatus processingStatus;

  /// Day key (`yyyy-MM-dd`) of the aggregates this entry was applied to.
  final String? appliedAggregatePeriod;

  bool get isApplied => processingStatus == ProcessingStatus.applied;

  FinancialEventIndexEntry copyWith({
    List<String>? sourceReferenceHashes,
    List<String>? sourceIds,
    DateTime? occurredAt,
    int? amountMinor,
    String? currency,
    FinancialEventType? eventType,
    EventDirection? direction,
    Object? accountId = _keep,
    Object? creditCardId = _keep,
    Object? merchantId = _keep,
    Object? categoryId = _keep,
    Map<String, int>? categorySplits,
    List<String>? tags,
    Object? investmentId = _keep,
    Object? investmentType = _keep,
    bool? dividendReinvested,
    Object? gainMinor = _keep,
    ProcessingStatus? processingStatus,
    Object? appliedAggregatePeriod = _keep,
  }) {
    T? pick<T>(Object? value, T? current) =>
        identical(value, _keep) ? current : value as T?;
    final type = eventType ?? this.eventType;
    return FinancialEventIndexEntry(
      eventFingerprint: eventFingerprint,
      sourceReferenceHashes:
          sourceReferenceHashes ?? this.sourceReferenceHashes,
      sourceIds: sourceIds ?? this.sourceIds,
      referenceHash: referenceHash,
      occurredAt: occurredAt ?? this.occurredAt,
      amountMinor: amountMinor ?? this.amountMinor,
      currency: currency ?? this.currency,
      eventType: type,
      direction:
          direction ??
          (eventType == null ? this.direction : type.defaultDirection),
      accountId: pick(accountId, this.accountId),
      creditCardId: pick(creditCardId, this.creditCardId),
      merchantId: pick(merchantId, this.merchantId),
      categoryId: pick(categoryId, this.categoryId),
      categorySplits: categorySplits ?? this.categorySplits,
      tags: tags ?? this.tags,
      investmentId: pick(investmentId, this.investmentId),
      investmentType: pick(investmentType, this.investmentType),
      dividendReinvested: dividendReinvested ?? this.dividendReinvested,
      gainMinor: pick(gainMinor, this.gainMinor),
      processingStatus: processingStatus ?? this.processingStatus,
      appliedAggregatePeriod: pick(
        appliedAggregatePeriod,
        this.appliedAggregatePeriod,
      ),
    );
  }

  Json toJson() => {
    'id': eventFingerprint,
    'sourceReferenceHashes': sourceReferenceHashes,
    'sourceIds': sourceIds,
    'referenceHash': referenceHash,
    'occurredAt': dateToJson(occurredAt),
    'amountMinor': amountMinor,
    'currency': currency,
    'eventType': eventType.name,
    'direction': direction.name,
    'accountId': accountId,
    'creditCardId': creditCardId,
    'merchantId': merchantId,
    'categoryId': categoryId,
    'categorySplits': categorySplits.isEmpty ? null : categorySplits,
    'tags': tags.isEmpty ? null : tags,
    'investmentId': investmentId,
    'investmentType': investmentType,
    'dividendReinvested': dividendReinvested,
    'gainMinor': gainMinor,
    'processingStatus': processingStatus.name,
    'appliedAggregatePeriod': appliedAggregatePeriod,
  }..removeWhere((key, value) => value == null);
}
