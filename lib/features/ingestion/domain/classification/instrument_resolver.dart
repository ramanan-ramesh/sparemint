import '../../../accounts/domain/bank_account.dart';
import '../../../accounts/domain/credit_card.dart';
import 'institution_matcher.dart';

/// The user's accounts and cards, used as evidence while classifying.
class RegisteredInstruments {
  const RegisteredInstruments({
    this.accounts = const [],
    this.cards = const [],
  });

  static const RegisteredInstruments none = RegisteredInstruments();

  final List<BankAccount> accounts;
  final List<CreditCard> cards;
}

/// Matches what a message shows of an instrument to a registered account or
/// card. The trailing digits alone never decide: the instrument type must
/// fit, the institution must not contradict, and the match must be unique.
class InstrumentResolver {
  const InstrumentResolver(
    this.registered, {
    this.institutions = const InstitutionMatcher(),
  });

  final RegisteredInstruments registered;
  final InstitutionMatcher institutions;

  String? institutionOfAccount(BankAccount account) =>
      account.institutionCode.isNotEmpty
      ? account.institutionCode.toLowerCase()
      : institutions.codeOf('${account.institution} ${account.name}');

  String? institutionOfCard(CreditCard card) => card.issuerCode.isNotEmpty
      ? card.issuerCode.toLowerCase()
      : institutions.codeOf('${card.issuer} ${card.name}');

  BankAccount? account(String? digits, {String? institution}) => _pick(
    registered.accounts.where(
      (account) => account.kind != AccountKind.cashWallet && account.isActive,
    ),
    (account) => account.last4,
    institutionOfAccount,
    digits,
    institution,
  );

  CreditCard? card(String? digits, {String? institution}) => _pick(
    registered.cards.where((card) => card.isActive),
    (card) => card.last4,
    institutionOfCard,
    digits,
    institution,
  );

  T? _pick<T>(
    Iterable<T> instruments,
    String Function(T) last4Of,
    String? Function(T) institutionOf,
    String? digits,
    String? institution,
  ) {
    if (digits == null && institution == null) return null;
    final matching = [
      for (final instrument in instruments)
        if (_digitsMatch(last4Of(instrument), digits) &&
            !_contradicts(institutionOf(instrument), institution))
          instrument,
    ];
    final agreeing = institution == null
        ? <T>[]
        : [
            for (final instrument in matching)
              if (institutionOf(instrument) == institution) instrument,
          ];
    if (agreeing.isNotEmpty) {
      return agreeing.length == 1 ? agreeing.single : null;
    }
    // Without digits only an institution that agrees can identify it.
    if (digits == null) return null;
    return matching.length == 1 ? matching.single : null;
  }

  static bool _digitsMatch(String last4, String? digits) {
    if (digits == null) return true;
    if (last4.isEmpty) return false;
    return digits.length >= 4
        ? last4 == digits.substring(digits.length - 4)
        : last4.endsWith(digits);
  }

  static bool _contradicts(String? registered, String? named) =>
      registered != null && named != null && registered != named;
}
