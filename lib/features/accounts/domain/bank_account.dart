import '../../../core/json.dart';

enum AccountKind { savings, current, salary, cashWallet }

class BankAccount {
  const BankAccount({
    required this.id,
    required this.name,
    required this.currency,
    required this.createdAt,
    this.institution = '',
    this.last4 = '',
    this.kind = AccountKind.savings,
    this.balanceMinor = 0,
  });

  factory BankAccount.fromJson(Json json) => BankAccount(
    id: json['id'] as String,
    name: json['name'] as String,
    institution: json['institution'] as String? ?? '',
    last4: json['last4'] as String? ?? '',
    kind: enumFromJson(AccountKind.values, json['kind'], AccountKind.savings),
    currency: json['currency'] as String,
    balanceMinor: json['balanceMinor'] as int? ?? 0,
    createdAt: dateFromJson(json['createdAt'])!,
  );

  /// Cash withdrawals move money into this built-in wallet.
  static const String cashWalletId = 'cash-wallet';

  final String id;
  final String name;
  final String institution;
  final String last4;
  final AccountKind kind;
  final String currency;
  final int balanceMinor;
  final DateTime createdAt;

  String get label => last4.isEmpty ? name : '$name ••$last4';

  BankAccount copyWith({
    String? name,
    String? institution,
    String? last4,
    AccountKind? kind,
    int? balanceMinor,
  }) => BankAccount(
    id: id,
    name: name ?? this.name,
    institution: institution ?? this.institution,
    last4: last4 ?? this.last4,
    kind: kind ?? this.kind,
    currency: currency,
    balanceMinor: balanceMinor ?? this.balanceMinor,
    createdAt: createdAt,
  );

  Json toJson() => {
    'id': id,
    'name': name,
    'institution': institution,
    'last4': last4,
    'kind': kind.name,
    'currency': currency,
    'balanceMinor': balanceMinor,
    'createdAt': dateToJson(createdAt),
  };
}
