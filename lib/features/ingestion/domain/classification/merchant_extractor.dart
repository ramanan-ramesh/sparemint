import 'institution_matcher.dart';

/// Finds the merchant or counterparty of a message. Payment rails,
/// references, bank names, the user's own instruments, phone numbers and
/// links are never a merchant; when nothing reliable is left the merchant
/// stays unresolved.
class MerchantExtractor {
  const MerchantExtractor({this.institutions = const InstitutionMatcher()});

  final InstitutionMatcher institutions;

  static RegExp _rx(String pattern, {bool caseSensitive = false}) =>
      RegExp(pattern, caseSensitive: caseSensitive);

  static const String _date = r'\d{1,2}[-\/][A-Za-z]{3}[-\/]\d{2,4}';

  static final List<RegExp> _patterns = [
    _rx(r'\bVPA\s+([\w.\-]+)@\w+'),
    _rx(
      r"\bpayment\s+to\s+([A-Za-z0-9][\w &*.'\-\/]{1,40}?)"
      r'(?=\s+(?:from|via|on|using|ref|through)\b|\s*[.,;(]\s|\s*\n|$)',
    ),
    _rx(
      r'\bfor\s+((?:UPI|NEFT|IMPS|POS|ECOM)[-\/]\d{5,}[-\/]'
      r"[A-Za-z0-9][\w &*'\-]{1,40}?)(?=\s*[.,;(]|\s*\n|$)",
    ),
    _rx(
      r"\bat\s+([A-Za-z0-9][\w &*+.'\-\/]{1,40}?)"
      r'(?=\s+on\b|\s+dated\b|\s*[.,;(]|\s+avl\b|\s+ref\b|\s+txn\b|\s*\n|$)',
    ),
    _rx(
      '\\bon\\s+$_date\\s+(?:on|for|at)\\s+'
      r"([A-Za-z0-9][\w &*'\-]{1,40}?)(?=\s*[.,;(]|\s*\n|$)",
    ),
    _rx(r"\bIST\s+([A-Za-z0-9][\w &*.'\-]{1,40}?)\s+Avl\b"),
    _rx(r'\btrf to\s+([A-Za-z][A-Za-z .]{1,40}?)(?=\s+Ref|\s*[.,;(]|$)'),
    _rx(
      r"\b(?:refunded|refund)\s+(?:by|from)\s+([A-Za-z0-9][\w &*'\-]{1,40}?)"
      r'(?=\s+on\b|\s+has\b|\s+is\b|\s*[.,;(&]|\s*\n|$)',
    ),
    _rx(
      r"\btowards\s+([A-Za-z0-9][\w &*'\-\/]{1,60}?)"
      r'(?=\s+via\b|\s+ref\b|\s+from\b|\s+for\b|\s*[.,;(]|\s*\n|$)',
    ),
    _rx(
      r"\bfrom\s+([A-Z][A-Z0-9 &.']{1,40}?)\s+(?:has been|is|was)\s+credited",
    ),
    _rx(r"(?:^|[.!?]\s+)([A-Za-z][\w &*'\-]{1,40}?)\s+refund\s+of\b"),
    _rx(r"[;,]\s*([A-Z][\w .&']{2,40}?)\s+credited\b", caseSensitive: true),
    _rx(r"\s-\s+([A-Za-z][\w &*'\-]{2,50}?)(?=\s*[.,;(]|$)"),
    _rx(r"\bInfo[:\s]+([A-Za-z0-9][\w &*'\-\/]{1,40}?)(?=\s*[.,;(]|$)"),
    _rx(
      r"\bto\s+([A-Z][A-Z0-9 &.']{2,40}?)(?=\s+on\b|\s+ref\b|\s*[.,;(]|$)",
      caseSensitive: true,
    ),
    _rx(
      r"\bfrom\s+([A-Z][\w &'\-]{1,40}?)"
      r'(?=\s+on\b|\s+via\b|\s+ref\b|\s*[.,;(]|\s*\n|$)',
      caseSensitive: true,
    ),
  ];

  static final RegExp _rail = _rx(
    r'^(upi|neft|imps|rtgs|pos|ecom|ach|nach|bbps|mandate|autopay)$',
  );
  static final RegExp _railPrefix = _rx(
    r'^(?:upi|neft|imps|rtgs|pos|ecom|ach|nach)\s*[-\/:]',
  );
  static final RegExp _referenceLike = _rx(r'^[A-Za-z]{0,6}\d{5,}\w*$');

  /// Wording that describes the transaction or the user's own instrument.
  static final RegExp _notAMerchant = _rx(
    r'^(?:your|ur)\b|\b(?:refund|trxn|txn|transaction|a\/c|acct|account|'
    r'https?|www)\b',
  );

  /// [text] is the message with payment handles, [masked] the same text
  /// with handles and links blanked out.
  String? extract(String text, {String? masked}) {
    for (final pattern in _patterns) {
      final source = identical(pattern, _patterns.first)
          ? text
          : masked ?? text;
      for (final match in pattern.allMatches(source)) {
        final merchant = clean(match.group(1)!);
        if (merchant != null) return merchant;
      }
    }
    return null;
  }

  /// Strips rails and references from a candidate such as
  /// `UPI-672194422020-NoBroker`. Null when no name is left.
  String? clean(String candidate) {
    var value = candidate.trim();
    if (_railPrefix.hasMatch(value) || value.contains(RegExp(r'\d{6,}'))) {
      value = value
          .split(RegExp(r'[-\/|]'))
          .map((part) => part.trim())
          .where(
            (part) =>
                part.isNotEmpty &&
                !_rail.hasMatch(part) &&
                !_referenceLike.hasMatch(part),
          )
          .join(' ');
    }
    if (!value.contains(RegExp(r'[A-Za-z]{2}'))) return null;
    if (_notAMerchant.hasMatch(value)) return null;
    final named = institutions.mentions(value);
    final onlyBank =
        named.isNotEmpty &&
        value
            .replaceRange(named.first.start, named.last.end, '')
            .replaceAll(
              RegExp(r'\b(bank|ltd|limited)\b', caseSensitive: false),
              '',
            )
            .trim()
            .isEmpty;
    return onlyBank ? null : value;
  }
}
