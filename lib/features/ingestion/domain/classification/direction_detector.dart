import 'classification_result.dart';
import 'financial_indicators.dart';

/// An action and the instrument it is said about, if any.
class ActionLink {
  const ActionLink(this.action, this.instrument, {this.loose = false});

  final ActionMention action;
  final InstrumentMention? instrument;

  /// The instrument is only the nearest one, not the grammatical subject or
  /// object of the action.
  final bool loose;
}

class DirectionFinding {
  const DirectionFinding({
    required this.direction,
    this.instrument,
    this.action,
    this.conflict = false,
    this.loose = false,
    this.links = const [],
  });

  final MoneyDirection direction;

  /// The instrument the deciding action applies to.
  final InstrumentMention? instrument;
  final ActionMention? action;

  /// The same instrument is said to be both debited and credited.
  final bool conflict;

  /// The action could not be tied to the instrument by its wording.
  final bool loose;
  final List<ActionLink> links;

  /// Instruments other than [instrument] that an action applies to.
  Iterable<InstrumentMention> get otherInstruments sync* {
    for (final link in links) {
      final other = link.instrument;
      if (other != null &&
          instrument != null &&
          !other.sameInstrument(instrument!)) {
        yield other;
      }
    }
  }
}

/// Decides whether the user's instrument was debited or credited by finding
/// the subject of every action, instead of taking the first keyword. In
/// `Acct XX581 debited ...; G KARUNAKAR credited` only the debit is about
/// the account.
class DirectionDetector {
  const DirectionDetector();

  static final RegExp _linkingWords = RegExp(
    r'^\s*(?:(?:is|was|has been|have been|is being|got|been|:)\s*)?$',
    caseSensitive: false,
  );

  DirectionFinding detect(
    FinancialIndicators indicators, {
    bool Function(InstrumentMention instrument)? isRegistered,
  }) {
    final strong = indicators.actions.where((a) => a.isStrong).toList();
    final actions = strong.isEmpty ? indicators.actions : strong;
    if (actions.isEmpty) {
      return const DirectionFinding(direction: MoneyDirection.unknown);
    }
    final links = _link(indicators, actions);
    final linked = links.where((link) => link.instrument != null).toList();
    if (linked.isEmpty) {
      final action = actions.first;
      return DirectionFinding(
        direction: _directionOf(action),
        instrument: indicators.instruments.firstOrNull,
        action: action,
        loose: indicators.instruments.isNotEmpty,
        links: links,
      );
    }
    var chosen = linked.first;
    if (isRegistered != null && !isRegistered(chosen.instrument!)) {
      chosen =
          linked
              .where(
                (link) =>
                    !link.instrument!.sameInstrument(chosen.instrument!) &&
                    isRegistered(link.instrument!),
              )
              .firstOrNull ??
          chosen;
    }
    return DirectionFinding(
      direction: _directionOf(chosen.action),
      instrument: chosen.instrument,
      action: chosen.action,
      loose: chosen.loose,
      conflict: linked.any(
        (link) =>
            link.action.isDebit != chosen.action.isDebit &&
            link.instrument!.sameInstrument(chosen.instrument!),
      ),
      links: links,
    );
  }

  MoneyDirection _directionOf(ActionMention action) =>
      action.isDebit ? MoneyDirection.debit : MoneyDirection.credit;

  List<ActionLink> _link(
    FinancialIndicators indicators,
    List<ActionMention> actions,
  ) {
    final text = indicators.text;
    final instruments = indicators.instruments;
    final links = <ActionLink>[];
    for (final action in actions) {
      // `Acct XX581 is credited`: the instrument is the subject.
      final subject = instruments
          .where(
            (instrument) =>
                instrument.end <= action.start &&
                instrument.clause == action.clause &&
                _linkingWords.hasMatch(
                  text.substring(instrument.end, action.start),
                ),
          )
          .lastOrNull;
      // `debited from Account XX581`: the next instrument in the clause,
      // unless another action stands in between.
      final object =
          subject ??
          instruments
              .where(
                (instrument) =>
                    instrument.start >= action.end &&
                    instrument.clause == action.clause &&
                    !actions.any(
                      (other) =>
                          other.start >= action.end &&
                          other.end <= instrument.start,
                    ),
              )
              .firstOrNull;
      links.add(ActionLink(action, object));
    }
    // `On your Card XX1234, Rs 500 was spent`: an instrument earlier in the
    // clause that no other action claimed.
    for (var i = 0; i < links.length; i++) {
      if (links[i].instrument != null) continue;
      final action = links[i].action;
      final earlier = instruments
          .where(
            (instrument) =>
                instrument.end <= action.start &&
                instrument.clause == action.clause &&
                !links.any(
                  (link) =>
                      link.instrument != null &&
                      link.instrument!.sameInstrument(instrument),
                ),
          )
          .lastOrNull;
      if (earlier != null) links[i] = ActionLink(action, earlier, loose: true);
    }
    return links;
  }
}
