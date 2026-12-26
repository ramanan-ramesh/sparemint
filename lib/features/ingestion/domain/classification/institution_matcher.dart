/// A bank or card issuer and the names messages use for it.
class Institution {
  const Institution(this.code, this.aliases, {this.senders = const []});

  /// The bank catalogue's code (lowercase IFSC prefix) where the institution
  /// is in the catalogue, so that it matches a registered account or card.
  final String code;

  /// Names as written in message bodies, lowercase.
  final List<String> aliases;

  /// Fragments of SMS sender ids, uppercase, such as `HDFCBK`.
  final List<String> senders;
}

class InstitutionMention {
  const InstitutionMention(this.code, this.start, this.end);

  final String code;
  final int start;
  final int end;
}

/// Resolves bank and issuer names, their aliases and SMS sender ids to one
/// stable institution code.
class InstitutionMatcher {
  const InstitutionMatcher();

  static const List<Institution> known = [
    Institution('icic', ['icici bank', 'icici'], senders: ['ICICI']),
    Institution('hdfc', ['hdfc bank', 'hdfc'], senders: ['HDFC']),
    Institution(
      'sbin',
      ['state bank of india', 'sbi card', 'sbi'],
      senders: ['SBI', 'CBSSBI', 'ATMSBI'],
    ),
    Institution('utib', ['axis bank', 'axis'], senders: ['AXIS']),
    Institution(
      'kkbk',
      ['kotak mahindra bank', 'kotak bank', 'kotak'],
      senders: ['KOTAK'],
    ),
    Institution(
      'fdrl',
      ['federal bank', 'federal', 'scapia'],
      senders: ['FEDBNK', 'FEDBK', 'FEDERAL', 'SCAPIA'],
    ),
    Institution('yesb', ['yes bank'], senders: ['YESB']),
    Institution('indb', ['indusind bank', 'indusind'], senders: ['INDUS']),
    Institution('punb', ['punjab national bank', 'pnb'], senders: ['PNB']),
    Institution('barb', ['bank of baroda'], senders: ['BOB']),
    Institution('cnrb', ['canara bank', 'canara'], senders: ['CANBNK']),
    Institution(
      'idfb',
      ['idfc first bank', 'idfc first', 'idfc'],
      senders: ['IDFC'],
    ),
    Institution('ratn', ['rbl bank', 'rbl'], senders: ['RBL']),
    Institution(
      'aubl',
      ['au small finance bank', 'au bank'],
      senders: ['AUBANK'],
    ),
    Institution(
      'scbl',
      ['standard chartered bank', 'standard chartered', 'stanchart'],
      senders: ['STANCH', 'SCBANK'],
    ),
    Institution('hsbc', ['hsbc'], senders: ['HSBC']),
    Institution('citi', ['citibank', 'citi bank', 'citi'], senders: ['CITI']),
    Institution(
      'ubin',
      ['union bank of india', 'union bank'],
      senders: ['UNIONB'],
    ),
    Institution('ibkl', ['idbi bank', 'idbi'], senders: ['IDBI']),
    Institution('cbin', ['central bank of india'], senders: ['CENTBK']),
    Institution('ioba', ['indian overseas bank'], senders: ['IOB']),
    Institution('mahb', ['bank of maharashtra'], senders: ['MAHABK']),
    Institution('bkid', ['bank of india'], senders: ['BOI']),
    Institution('idib', ['indian bank'], senders: ['INDBNK']),
    Institution('ucba', ['uco bank'], senders: ['UCO']),
    Institution('bdbl', ['bandhan bank', 'bandhan'], senders: ['BANDHN']),
    Institution('sibl', ['south indian bank'], senders: ['SIB']),
    Institution('karb', ['karnataka bank'], senders: ['KBL']),
    Institution('kvbl', ['karur vysya bank'], senders: ['KVB']),
    Institution('dbss', ['dbs bank', 'dbs'], senders: ['DBS']),
    Institution('pytm', ['paytm payments bank'], senders: ['PAYTMB']),
    Institution('airp', ['airtel payments bank'], senders: ['AIRBNK']),
    Institution('amex', ['american express', 'amex'], senders: ['AMEX']),
  ];

  /// Longest alias first, so that `state bank of india` wins over
  /// `bank of india`.
  static final List<({RegExp pattern, String code})> _patterns = [
    for (final institution in known)
      for (final alias in institution.aliases)
        (
          pattern: RegExp(
            '(?<![A-Za-z0-9])${alias.replaceAll(' ', r'\s+')}(?![A-Za-z0-9])',
            caseSensitive: false,
          ),
          code: institution.code,
        ),
  ]..sort((a, b) => b.pattern.pattern.length.compareTo(a.pattern.pattern.length));

  /// Every institution named in [text], in the order they appear.
  List<InstitutionMention> mentions(String text) {
    final found = <InstitutionMention>[];
    for (final entry in _patterns) {
      for (final match in entry.pattern.allMatches(text)) {
        final overlaps = found.any(
          (other) => match.start < other.end && other.start < match.end,
        );
        if (!overlaps) {
          found.add(InstitutionMention(entry.code, match.start, match.end));
        }
      }
    }
    return found..sort((a, b) => a.start.compareTo(b.start));
  }

  /// The institution a free text such as an account name stands for.
  String? codeOf(String? text) =>
      text == null ? null : mentions(text).firstOrNull?.code;

  /// The institution behind an SMS sender id such as `AX-HDFCBK`.
  String? fromSender(String sender) {
    final id = sender.toUpperCase().replaceAll(RegExp(r'[^A-Z]'), '');
    if (id.isEmpty) return null;
    String? best;
    var bestLength = 0;
    for (final institution in known) {
      for (final fragment in institution.senders) {
        if (fragment.length > bestLength && id.contains(fragment)) {
          best = institution.code;
          bestLength = fragment.length;
        }
      }
    }
    return best;
  }
}
