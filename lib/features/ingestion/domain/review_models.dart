import '../../../core/json.dart';
import '../../events/domain/financial_event_type.dart';

/// A transaction that waits for the user to give it a category, or to skip
/// it. Nothing about it is counted until then. Deleted as soon as it is
/// decided; never a transaction history.
class PendingReviewItem {
  const PendingReviewItem({
    required this.id,
    required this.amountMinor,
    required this.currency,
    required this.occurredAt,
    required this.suggestedType,
    required this.sourceReference,
    required this.paymentSource,
    required this.createdAt,
    this.outflow = true,
    this.merchantName,
    this.merchantId,
    this.merchantKey,
    this.accountId,
    this.creditCardId,
    this.suggestedCategoryId,
    this.explanation = '',
    this.settlementCurrency,
    this.unclear = false,
    this.eitherSide = false,
    this.alternativeType,
    this.alternativeIsNotSpending = false,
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
    sourceReference: json['sourceReference'] as String,
    paymentSource: json['paymentSource'] as String,
    createdAt: dateFromJson(json['createdAt'])!,
    outflow: json['outflow'] as bool? ?? true,
    merchantName: json['merchantName'] as String?,
    merchantId: json['merchantId'] as String?,
    merchantKey: json['merchantKey'] as String?,
    accountId: json['accountId'] as String?,
    creditCardId: json['creditCardId'] as String?,
    suggestedCategoryId: json['suggestedCategoryId'] as String?,
    explanation: json['explanation'] as String? ?? '',
    settlementCurrency: json['settlementCurrency'] as String?,
    unclear: json['unclear'] as bool? ?? false,
    eitherSide: json['eitherSide'] as bool? ?? false,
    alternativeType: json['alternativeType'] == null
        ? null
        : enumFromJson(
            FinancialEventType.values,
            json['alternativeType'],
            FinancialEventType.unknown,
          ),
    alternativeIsNotSpending:
        json['alternativeIsNotSpending'] as bool? ?? false,
  );

  /// Fingerprint of the index entry this item belongs to.
  final String id;

  /// The amount as the message states it, in [currency].
  final int amountMinor;
  final String currency;
  final DateTime occurredAt;

  /// A purchase, fee or interest when money went out, a refund when it came
  /// back.
  final FinancialEventType suggestedType;

  /// Short label of where the event came from, for example `sms`.
  final String sourceReference;

  /// Label of the paying instrument, for example `HDFC Savings ••1234`.
  final String paymentSource;
  final DateTime createdAt;

  /// Whether money left the instrument.
  final bool outflow;
  final String? merchantName;
  final String? merchantId;
  final String? merchantKey;
  final String? accountId;
  final String? creditCardId;

  /// The category a rule found, offered as a one-tap answer.
  final String? suggestedCategoryId;

  /// What the user should know before deciding, when there is anything.
  final String explanation;

  /// The currency of the account or card when [currency] is a different
  /// one. The user must then enter the amount that was actually debited or
  /// credited in this currency; the stated amount is never converted.
  final String? settlementCurrency;

  /// The parser found missing, contradictory or insufficient evidence.
  final bool unclear;

  /// The transaction may belong to either a bank account or a credit card.
  final bool eitherSide;

  /// The other categorisable reading of the event.
  final FinancialEventType? alternativeType;

  /// The other reading is not spending and should be skipped.
  final bool alternativeIsNotSpending;

  bool get needsSettledAmount => settlementCurrency != null;

  bool get needsInterpretation =>
      unclear ||
      eitherSide ||
      alternativeType != null ||
      alternativeIsNotSpending;

  /// False for items of earlier versions that are not spending or refunds,
  /// such as transfers and income.
  bool get isCategorisable => suggestedType.usesCategory;

  Json toJson() => {
    'id': id,
    'amountMinor': amountMinor,
    'currency': currency,
    'occurredAt': dateToJson(occurredAt),
    'suggestedType': suggestedType.name,
    'sourceReference': sourceReference,
    'paymentSource': paymentSource,
    'createdAt': dateToJson(createdAt),
    'outflow': outflow,
    'merchantName': merchantName,
    'merchantId': merchantId,
    'merchantKey': merchantKey,
    'accountId': accountId,
    'creditCardId': creditCardId,
    'suggestedCategoryId': suggestedCategoryId,
    'explanation': explanation,
    'settlementCurrency': settlementCurrency,
    'unclear': unclear ? true : null,
    'eitherSide': eitherSide ? true : null,
    'alternativeType': alternativeType?.name,
    'alternativeIsNotSpending': alternativeIsNotSpending ? true : null,
  }..removeWhere((key, value) => value == null);
}

/// Convenience cache of recently counted expenses so that a category can be
/// corrected or an expense taken out again. Capped, and never read by any
/// calculation.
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
    this.tags = const [],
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
    tags: stringListFromJson(json['tags']),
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

  /// Labels added next to the category.
  final List<String> tags;
  final String? merchantKey;

  /// Categorised by a rule rather than by the user.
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
    'tags': tags.isEmpty ? null : tags,
    'merchantKey': merchantKey,
    'autoApplied': autoApplied,
  };
}
