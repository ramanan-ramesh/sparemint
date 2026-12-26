import '../../../core/json.dart';
import 'instrument_identifier.dart';

enum AccountKind {
  savings('Savings'),
  current('Current'),
  salary('Salary'),
  cashWallet('Cash');

  const AccountKind(this.label);

  final String label;
}

/// A bank account, or cash on hand, that expenses are paid from. It names
/// where money was spent; what the account holds is not tracked.
class BankAccount {
  const BankAccount({
    required this.id,
    required this.name,
    required this.currency,
    required this.createdAt,
    this.institution = '',
    this.institutionCode = '',
    this.last4 = '',
    this.maskedNumber = '',
    this.numberEntryMode = AccountNumberEntryMode.lastFour,
    this.kind = AccountKind.savings,
    this.updatedAt,
    this.isActive = true,
  });

  factory BankAccount.fromJson(Json json) => BankAccount(
    id: json['id'] as String,
    name: json['name'] as String,
    institution: json['institution'] as String? ?? '',
    institutionCode: json['institutionCode'] as String? ?? '',
    last4: json['last4'] as String? ?? '',
    maskedNumber: json['maskedNumber'] as String? ?? '',
    numberEntryMode: enumFromJson(
      AccountNumberEntryMode.values,
      json['numberEntryMode'],
      AccountNumberEntryMode.lastFour,
    ),
    kind: enumFromJson(AccountKind.values, json['kind'], AccountKind.savings),
    currency: json['currency'] as String,
    createdAt: dateFromJson(json['createdAt'])!,
    updatedAt: dateFromJson(json['updatedAt']),
    isActive: json['isActive'] as bool? ?? true,
  );

  /// The name given to an account that the user has not named.
  static String defaultName(String institution, AccountKind kind) =>
      institution.trim().isEmpty
      ? kind.label
      : '${institution.trim()} ${kind.label}';

  final String id;
  final String name;
  final String institution;

  /// Stable bank code (lowercase IFSC prefix) from the bank catalogue; empty
  /// for a bank typed in by hand.
  final String institutionCode;

  /// The identity suffix alerts are matched by. The complete number is
  /// never stored.
  final String last4;

  /// For display only, for example `XXXXXX1234`.
  final String maskedNumber;
  final AccountNumberEntryMode numberEntryMode;
  final AccountKind kind;
  final String currency;
  final DateTime createdAt;
  final DateTime? updatedAt;

  /// Inactive accounts are kept for history but no longer matched to alerts.
  final bool isActive;

  String get label => last4.isEmpty ? name : '$name ••$last4';

  InstrumentIdentifier? get identifier => last4.isEmpty
      ? null
      : InstrumentIdentifier(
          last4: last4,
          entryMode: numberEntryMode,
          masked: maskedNumber.isEmpty
              ? BankAccountNumber.maskLastFour(last4)
              : maskedNumber,
        );

  BankAccount copyWith({
    String? name,
    String? institution,
    String? institutionCode,
    InstrumentIdentifier? identifier,
    AccountKind? kind,
    DateTime? updatedAt,
    bool? isActive,
  }) => BankAccount(
    id: id,
    name: name ?? this.name,
    institution: institution ?? this.institution,
    institutionCode: institutionCode ?? this.institutionCode,
    last4: identifier?.last4 ?? last4,
    maskedNumber: identifier?.masked ?? maskedNumber,
    numberEntryMode: identifier?.entryMode ?? numberEntryMode,
    kind: kind ?? this.kind,
    currency: currency,
    createdAt: createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
    isActive: isActive ?? this.isActive,
  );

  Json toJson() => {
    'id': id,
    'name': name,
    'institution': institution,
    'institutionCode': institutionCode,
    'last4': last4,
    'maskedNumber': maskedNumber,
    'numberEntryMode': numberEntryMode.name,
    'kind': kind.name,
    'currency': currency,
    'createdAt': dateToJson(createdAt),
    'updatedAt': dateToJson(updatedAt),
    'isActive': isActive,
  };
}
