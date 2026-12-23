import 'package:equatable/equatable.dart';

import 'institutions.dart';

/// How the user identified an account or card.
enum AccountNumberEntryMode { lastFour, fullNumber }

/// Whether a balance or an amount owed can be relied upon.
enum BalanceStatus { known, estimated, unknown }

/// What is kept of an account or card number: the last four digits, how
/// they were entered and a masked rendering. The complete number is never
/// part of it.
class InstrumentIdentifier extends Equatable {
  const InstrumentIdentifier({
    required this.last4,
    required this.entryMode,
    required this.masked,
  });

  /// The canonical identity suffix that alerts are matched against.
  final String last4;
  final AccountNumberEntryMode entryMode;

  /// For display only, for example `XXXX XXXX XXXX 1234`.
  final String masked;

  @override
  List<Object?> get props => [last4, entryMode, masked];
}

/// The outcome of checking what the user typed. [error] never contains the
/// input.
class IdentifierValidation {
  const IdentifierValidation.valid(InstrumentIdentifier this.identifier)
    : error = null;

  const IdentifierValidation.invalid(String this.error) : identifier = null;

  final InstrumentIdentifier? identifier;
  final String? error;

  bool get isValid => identifier != null;
}

final RegExp _digits = RegExp(r'^[0-9]+$');
final RegExp _separators = RegExp(r'[\s\-]');

/// Bank account numbers. Formats differ between banks, so a complete number
/// is only checked for its structure, never for existence or ownership.
class BankAccountNumber {
  const BankAccountNumber._();

  /// Lengths accepted when the bank has no rule of its own.
  static const int minLength = 6;
  static const int maxLength = 20;

  static String maskLastFour(String last4) => 'XXXXXX$last4';

  static IdentifierValidation validateLastFour(String input) =>
      _lastFour(input, maskLastFour);

  static IdentifierValidation validateFull(String input, {String? bankName}) {
    final number = input.replaceAll(_separators, '');
    if (number.isEmpty) {
      return const IdentifierValidation.invalid('Enter the account number.');
    }
    if (!_digits.hasMatch(number)) {
      return const IdentifierValidation.invalid(
        'Use digits only. Spaces and hyphens are fine.',
      );
    }
    final lengths = Institutions.accountNumberLengths(bankName);
    if (lengths != null) {
      if (!lengths.contains(number.length)) {
        return IdentifierValidation.invalid(
          '$bankName account numbers have ${_oneOf(lengths)} digits. '
          'Use the last 4 digits if yours is different.',
        );
      }
    } else if (number.length < minLength || number.length > maxLength) {
      return const IdentifierValidation.invalid(
        'An account number has $minLength to $maxLength digits.',
      );
    }
    final last4 = number.substring(number.length - 4);
    return IdentifierValidation.valid(
      InstrumentIdentifier(
        last4: last4,
        entryMode: AccountNumberEntryMode.fullNumber,
        masked: '${'X' * (number.length - 4)}$last4',
      ),
    );
  }

  static String _oneOf(List<int> lengths) => lengths.length == 1
      ? '${lengths.single}'
      : '${lengths.take(lengths.length - 1).join(', ')} or ${lengths.last}';
}

/// Payment card numbers. A complete number is checked for length and the
/// Luhn checksum, which proves neither that the card is active nor whose
/// it is.
class CardNumber {
  const CardNumber._();

  /// Number lengths in use by card networks.
  static const Set<int> supportedLengths = {13, 14, 15, 16, 19};

  static String maskLastFour(String last4) => 'XXXX XXXX XXXX $last4';

  static IdentifierValidation validateLastFour(String input) =>
      _lastFour(input, maskLastFour);

  static IdentifierValidation validateFull(
    String input, {
    Set<int> lengths = supportedLengths,
  }) {
    final number = input.replaceAll(_separators, '');
    if (number.isEmpty) {
      return const IdentifierValidation.invalid('Enter the card number.');
    }
    if (!_digits.hasMatch(number)) {
      return const IdentifierValidation.invalid(
        'Use digits only. Spaces and hyphens are fine.',
      );
    }
    if (!lengths.contains(number.length)) {
      return const IdentifierValidation.invalid(
        'That is not a complete card number.',
      );
    }
    if (!passesLuhn(number)) {
      return const IdentifierValidation.invalid(
        'That card number does not look right. Check the digits.',
      );
    }
    final last4 = number.substring(number.length - 4);
    return IdentifierValidation.valid(
      InstrumentIdentifier(
        last4: last4,
        entryMode: AccountNumberEntryMode.fullNumber,
        masked: _mask(number.length, last4),
      ),
    );
  }

  static bool passesLuhn(String digits) {
    var sum = 0;
    var doubleIt = false;
    for (var i = digits.length - 1; i >= 0; i--) {
      var digit = digits.codeUnitAt(i) - 0x30;
      if (doubleIt) {
        digit *= 2;
        if (digit > 9) digit -= 9;
      }
      sum += digit;
      doubleIt = !doubleIt;
    }
    return sum % 10 == 0;
  }

  /// How a number of [length] digits is grouped on the card.
  static List<int> grouping(int length) => switch (length) {
    14 => const [4, 6, 4],
    15 => const [4, 6, 5],
    _ => [for (var left = length; left > 0; left -= 4) left >= 4 ? 4 : left],
  };

  static String _mask(int length, String last4) {
    final characters = '${'X' * (length - 4)}$last4';
    final groups = <String>[];
    var start = 0;
    for (final size in grouping(length)) {
      groups.add(characters.substring(start, start + size));
      start += size;
    }
    return groups.join(' ');
  }
}

IdentifierValidation _lastFour(String input, String Function(String) mask) {
  final text = input.trim();
  if (text.isEmpty) {
    return const IdentifierValidation.invalid('Enter the last 4 digits.');
  }
  if (!_digits.hasMatch(text)) {
    return const IdentifierValidation.invalid('Use digits only.');
  }
  if (text.length != 4) {
    return const IdentifierValidation.invalid('Enter exactly 4 digits.');
  }
  return IdentifierValidation.valid(
    InstrumentIdentifier(
      last4: text,
      entryMode: AccountNumberEntryMode.lastFour,
      masked: mask(text),
    ),
  );
}
