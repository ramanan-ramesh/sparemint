/// Account number formats of well-known banks and name helpers. The
/// selectable banks live in the bank catalogue.
class Institutions {
  const Institutions._();

  /// Account number lengths of banks whose format is known. Other banks get
  /// a structural check only.
  static const Map<String, List<int>> _accountNumberLengths = {
    'State Bank of India': [11, 17],
    'HDFC Bank': [14],
    'ICICI Bank': [12],
    'Axis Bank': [15],
    'Kotak Mahindra Bank': [10, 14],
    'Punjab National Bank': [16],
    'Bank of Baroda': [14],
    'Canara Bank': [13],
    'Yes Bank': [15],
    'IndusInd Bank': [12],
  };

  static List<int>? accountNumberLengths(String? bankName) {
    final wanted = bankName?.trim().toLowerCase();
    if (wanted == null || wanted.isEmpty) return null;
    for (final entry in _accountNumberLengths.entries) {
      // Catalogue names carry suffixes such as "Limited".
      if (wanted.startsWith(entry.key.toLowerCase())) return entry.value;
    }
    return null;
  }

  /// Up to two letters standing in for a logo.
  static String initials(String name) {
    final words = name
        .trim()
        .split(RegExp(r'\s+'))
        .where((word) => word.isNotEmpty && word.toLowerCase() != 'of')
        .toList();
    if (words.isEmpty) return '';
    if (words.length == 1) {
      final word = words.single;
      return word.substring(0, word.length < 2 ? word.length : 2).toUpperCase();
    }
    return '${words[0][0]}${words[1][0]}'.toUpperCase();
  }
}
