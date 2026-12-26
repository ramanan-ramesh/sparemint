import 'financial_indicators.dart';

class AmountFinding {
  const AmountFinding(this.amount, {this.ambiguous = false});

  final MoneyMention? amount;

  /// Several amounts could be the transaction amount and the wording does
  /// not single one out.
  final bool ambiguous;
}

/// Picks the amount of the reported action. Balances, limits, dues and
/// rewards are never candidates, and neither the first nor the largest
/// amount wins by itself: the amount worded closest to the action does.
class PrimaryAmountResolver {
  const PrimaryAmountResolver();

  static final RegExp _keyword = RegExp(
    r'\b(refund(ed)?|payment|txn|trxn|transaction|purchase)\b',
    caseSensitive: false,
  );

  /// Words that may stand between an action and its amount.
  static final RegExp _joiner = RegExp(
    r'^[\s:]*(?:(?:of|for|with|by|is|was|has been|have been|received)[\s:]*)*$',
    caseSensitive: false,
  );

  AmountFinding resolve(
    FinancialIndicators indicators, {
    ActionMention? action,
  }) {
    final candidates = [
      for (final amount in indicators.amounts)
        if (amount.role == AmountRole.transaction && amount.minor > 0) amount,
    ];
    if (candidates.isEmpty) return const AmountFinding(null);
    final distinct = {
      for (final amount in candidates) '${amount.currency}${amount.minor}',
    };
    if (distinct.length == 1) return AmountFinding(candidates.first);

    final text = indicators.text;
    final anchors = [
      if (action != null) (start: action.start, end: action.end),
      for (final match in _keyword.allMatches(text))
        (start: match.start, end: match.end),
    ];
    if (anchors.isEmpty) {
      return AmountFinding(candidates.first, ambiguous: true);
    }
    int gapOf(MoneyMention amount) => anchors
        .map(
          (anchor) => amount.start >= anchor.end
              ? amount.start - anchor.end
              : anchor.start >= amount.end
              ? anchor.start - amount.end
              : 0,
        )
        .reduce((a, b) => a < b ? a : b);
    bool adjacent(MoneyMention amount) => anchors.any(
      (anchor) => amount.start >= anchor.end
          ? _joiner.hasMatch(text.substring(anchor.end, amount.start))
          : anchor.start >= amount.end &&
                _joiner.hasMatch(text.substring(amount.end, anchor.start)),
    );

    candidates.sort((a, b) => gapOf(a).compareTo(gapOf(b)));
    final worded = candidates.where(adjacent).toList();
    final clear =
        worded.isNotEmpty &&
        worded
                .map((amount) => '${amount.currency}${amount.minor}')
                .toSet()
                .length ==
            1;
    return AmountFinding(
      clear ? worded.first : candidates.first,
      ambiguous: !clear,
    );
  }
}
