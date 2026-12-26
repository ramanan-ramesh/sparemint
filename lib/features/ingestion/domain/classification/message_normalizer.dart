/// A message prepared for rule matching. [text] and [masked] have the same
/// length, so a position found in one is valid in the other.
class NormalizedMessage {
  const NormalizedMessage({
    required this.original,
    required this.text,
    required this.masked,
    required this.sender,
    required this.clauseEnds,
  });

  /// The message as delivered. Lives only as long as the message is parsed.
  final String original;

  /// Spaces collapsed, line breaks kept as a single `\n`.
  final String text;

  /// [text] with web addresses and payment handles blanked out, so that a
  /// bank name inside `shop@icici` or a link is not read as the institution.
  final String masked;
  final String sender;

  /// Positions where a clause ends, in ascending order.
  final List<int> clauseEnds;

  /// Index of the clause [position] belongs to. A debit and a credit in
  /// different clauses are about different parties.
  int clauseOf(int position) {
    var clause = 0;
    for (final end in clauseEnds) {
      if (end >= position) break;
      clause++;
    }
    return clause;
  }
}

/// First stage: tidies a message without destroying the line breaks and
/// punctuation that later stages use as delimiters.
class MessageNormalizer {
  const MessageNormalizer();

  static final RegExp _url = RegExp(
    r'(?:https?:\/\/|www\.)\S+|\b[\w\-]+(?:\.[\w\-]+)+\/\S*',
    caseSensitive: false,
  );
  static final RegExp _handle = RegExp(r'[\w.\-]+@[\w.\-]+');

  /// `;`, `!`, `?`, or a full stop that ends a sentence rather than a
  /// number.
  static final RegExp _clauseEnd = RegExp(r'[;!?]|(?<=[\w)])\.(?=\s|[A-Z]|$)');

  /// Abbreviations whose full stop does not end a sentence, such as `Rs.`.
  static final RegExp _abbreviation = RegExp(
    r'(?:^|[^a-z])(?:rs|inr|no|ref|dt|ltd|pvt|mr|mrs|ms)$',
    caseSensitive: false,
  );

  NormalizedMessage normalize(String body, {String sender = ''}) {
    final text = body
        .replaceAll(RegExp(r'\r\n?'), '\n')
        .replaceAll(RegExp(r'[\u2010-\u2015]'), '-')
        .replaceAll(RegExp(r'[\u2018\u2019]'), "'")
        .replaceAll(RegExp(r'[\u00A0\u2007\u202F\t ]+'), ' ')
        .replaceAll(RegExp(r' ?\n[ \n]*'), '\n')
        .trim();
    String blank(Match match) => ' ' * match.group(0)!.length;
    final masked = text
        .replaceAllMapped(_url, blank)
        .replaceAllMapped(_handle, blank);
    return NormalizedMessage(
      original: body,
      text: text,
      masked: masked,
      sender: sender.trim(),
      clauseEnds: [
        for (final match in _clauseEnd.allMatches(masked))
          if (masked[match.start] != '.' ||
              !_abbreviation.hasMatch(
                masked.substring(
                  match.start < 6 ? 0 : match.start - 6,
                  match.start,
                ),
              ))
            match.start,
      ],
    );
  }
}
