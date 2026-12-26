import '../../../core/json.dart';
import 'instrument_identifier.dart';

/// A credit card that purchases are made with. It names where money was
/// spent; what is owed on the card is not tracked.
class CreditCard {
  const CreditCard({
    required this.id,
    required this.name,
    required this.currency,
    required this.createdAt,
    this.issuer = '',
    this.issuerCode = '',
    this.last4 = '',
    this.maskedNumber = '',
    this.numberEntryMode = AccountNumberEntryMode.lastFour,
    this.updatedAt,
    this.isActive = true,
  });

  factory CreditCard.fromJson(Json json) => CreditCard(
    id: json['id'] as String,
    name: json['name'] as String,
    issuer: json['issuer'] as String? ?? '',
    issuerCode: json['issuerCode'] as String? ?? '',
    last4: json['last4'] as String? ?? '',
    maskedNumber: json['maskedNumber'] as String? ?? '',
    numberEntryMode: enumFromJson(
      AccountNumberEntryMode.values,
      json['numberEntryMode'],
      AccountNumberEntryMode.lastFour,
    ),
    currency: json['currency'] as String,
    createdAt: dateFromJson(json['createdAt'])!,
    updatedAt: dateFromJson(json['updatedAt']),
    isActive: json['isActive'] as bool? ?? true,
  );

  final String id;
  final String name;
  final String issuer;

  /// Stable bank code (lowercase IFSC prefix) from the bank catalogue; empty
  /// for an issuer typed in by hand.
  final String issuerCode;

  /// The identity suffix alerts are matched by. The complete number is
  /// never stored.
  final String last4;

  /// For display only, for example `XXXX XXXX XXXX 1234`.
  final String maskedNumber;
  final AccountNumberEntryMode numberEntryMode;
  final String currency;
  final DateTime createdAt;
  final DateTime? updatedAt;

  /// Inactive cards are kept for history but no longer matched to alerts.
  final bool isActive;

  String get label => last4.isEmpty ? name : '$name ••$last4';

  InstrumentIdentifier? get identifier => last4.isEmpty
      ? null
      : InstrumentIdentifier(
          last4: last4,
          entryMode: numberEntryMode,
          masked: maskedNumber.isEmpty
              ? CardNumber.maskLastFour(last4)
              : maskedNumber,
        );

  CreditCard copyWith({
    String? name,
    String? issuer,
    String? issuerCode,
    InstrumentIdentifier? identifier,
    DateTime? updatedAt,
    bool? isActive,
  }) => CreditCard(
    id: id,
    name: name ?? this.name,
    issuer: issuer ?? this.issuer,
    issuerCode: issuerCode ?? this.issuerCode,
    last4: identifier?.last4 ?? last4,
    maskedNumber: identifier?.masked ?? maskedNumber,
    numberEntryMode: identifier?.entryMode ?? numberEntryMode,
    currency: currency,
    createdAt: createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
    isActive: isActive ?? this.isActive,
  );

  Json toJson() => {
    'id': id,
    'name': name,
    'issuer': issuer,
    'issuerCode': issuerCode,
    'last4': last4,
    'maskedNumber': maskedNumber,
    'numberEntryMode': numberEntryMode.name,
    'currency': currency,
    'createdAt': dateToJson(createdAt),
    'updatedAt': dateToJson(updatedAt),
    'isActive': isActive,
  };
}
