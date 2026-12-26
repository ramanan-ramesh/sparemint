import '../message_source.dart';
import 'classification_result.dart';
import 'direction_detector.dart';
import 'financial_indicators.dart';
import 'institution_matcher.dart';
import 'instrument_resolver.dart';
import 'merchant_extractor.dart';
import 'message_date_extractor.dart';
import 'message_normalizer.dart';
import 'primary_amount_resolver.dart';
import 'transaction_nature_detector.dart';

/// Classifies a financial message in stages: normalise, extract indicators,
/// identify the instrument, find the direction of the action on it, decide
/// the nature, pick the transaction amount, then weigh the evidence. Every
/// stage is a rule; nothing is learned or guessed, and a message that the
/// evidence does not settle keeps a low confidence instead of a forced type.
class MessageClassifier {
  const MessageClassifier({
    this.localOffset = const Duration(hours: 5, minutes: 30),
    this.normalizer = const MessageNormalizer(),
    this.institutions = const InstitutionMatcher(),
    this.directions = const DirectionDetector(),
    this.natures = const TransactionNatureDetector(),
    this.amounts = const PrimaryAmountResolver(),
  });

  /// Offset from UTC of the dates and times printed in messages.
  final Duration localOffset;
  final MessageNormalizer normalizer;
  final InstitutionMatcher institutions;
  final DirectionDetector directions;
  final TransactionNatureDetector natures;
  final PrimaryAmountResolver amounts;

  MessageDateExtractor get dates =>
      MessageDateExtractor(localOffset: localOffset);

  ClassificationResult classify(
    SourceMessage message, {
    RegisteredInstruments instruments = RegisteredInstruments.none,
  }) {
    final normalized = normalizer.normalize(
      message.body,
      sender: message.sender,
    );
    final extracted = FinancialIndicatorExtractor(
      institutions: institutions,
    ).extract(normalized);
    final resolver = InstrumentResolver(
      instruments,
      institutions: institutions,
    );
    // A bare masked number is an account when only an account of the user's
    // fits it, and stays an unspecified card otherwise.
    final indicators = extracted.withInstruments([
      for (final mention in extracted.instruments)
        mention.bare &&
                resolver.account(
                      mention.digits,
                      institution: mention.institution,
                    ) !=
                    null &&
                resolver.card(
                      mention.digits,
                      institution: mention.institution,
                    ) ==
                    null
            ? InstrumentMention(
                kind: MentionKind.account,
                digits: mention.digits,
                institution: mention.institution,
                start: mention.start,
                end: mention.end,
                clause: mention.clause,
              )
            : mention,
    ]);
    final date = dates.extract(normalized.masked, message.receivedAtUtc);
    final text = indicators.text;

    String? institutionOf(InstrumentMention mention) =>
        mention.institution ?? indicators.messageInstitution;
    bool isRegistered(InstrumentMention mention) =>
        mention.kind == MentionKind.account
        ? resolver.account(
                mention.digits,
                institution: institutionOf(mention),
              ) !=
              null
        : mention.kind != MentionKind.debitCard &&
              resolver.card(
                    mention.digits,
                    institution: institutionOf(mention),
                  ) !=
                  null;

    final finding = directions.detect(indicators, isRegistered: isRegistered);
    final amount = amounts.resolve(indicators, action: finding.action);

    ClassificationResult rejected(Rejection rejection) => ClassificationResult(
      instrument: FinancialInstrument.unknown,
      direction: finding.direction,
      nature: TransactionNature.unknown,
      confidence: ConfidenceLevel.low,
      date: date,
      amounts: indicators.amounts,
      rejection: rejection,
    );

    if (amount.amount == null) return rejected(Rejection.amountNotFound);
    if (finding.direction == MoneyDirection.unknown) {
      return rejected(Rejection.unrecognised);
    }

    final primary = finding.instrument;
    final institution = primary == null
        ? indicators.messageInstitution
        : institutionOf(primary);
    final debit = finding.direction == MoneyDirection.debit;
    final evidence = <String>[];
    final issues = <String>[];
    var level = ConfidenceLevel.high;
    void lower(ConfidenceLevel to, String issue) {
      if (to.index > level.index) level = to;
      issues.add(issue);
    }

    // Identify the instrument.
    var instrument = FinancialInstrument.unknown;
    var instrumentUncertain = false;
    String? accountId;
    String? creditCardId;
    final name = institution == null ? '' : '${institution.toUpperCase()} ';
    final digits = primary?.digits == null ? '' : ' ••${primary!.digits}';
    switch (primary?.kind) {
      case null:
        lower(ConfidenceLevel.low, 'No account or card is named');
      case MentionKind.account:
        instrument = FinancialInstrument.bankAccount;
        evidence.add('${name}bank account$digits is named');
        accountId = resolver
            .account(primary!.digits, institution: institution)
            ?.id;
        if (accountId != null) evidence.add('It matches a registered account');
      case MentionKind.debitCard:
        instrument = FinancialInstrument.bankAccount;
        evidence.add('${name}debit card$digits is named');
      case MentionKind.creditCard:
        instrument = FinancialInstrument.creditCard;
        evidence.add('${name}credit card$digits is named');
        creditCardId = resolver
            .card(primary!.digits, institution: institution)
            ?.id;
        if (creditCardId != null) evidence.add('It matches a registered card');
      case MentionKind.card:
        creditCardId = resolver
            .card(primary!.digits, institution: institution)
            ?.id;
        final corroboration = [
          if (creditCardId != null) 'it matches a registered credit card',
          if (indicators.creditCardDigits.contains(primary.digits))
            'the message blocks it as a credit card',
          if (indicators.mentionsCreditLimit) 'an available limit is shown',
          if (indicators.addressesCardmember) 'it addresses a cardmember',
          if (indicators.mentionsCardDues) 'card dues are shown',
          if (!debit && natures.isCardPayment(text))
            'a payment was credited to it',
          if (debit && natures.isInterestOrFee(text))
            'interest or a fee was charged to it',
        ];
        if (corroboration.isNotEmpty) {
          instrument = FinancialInstrument.creditCard;
          evidence.add(
            '${name}card$digits is a credit card: ${corroboration.join(', ')}',
          );
        } else if (indicators.mentionsBalance) {
          instrument = FinancialInstrument.bankAccount;
          evidence.add(
            '${name}card$digits shows an account balance, so it is a debit '
            'card',
          );
        } else {
          instrument = FinancialInstrument.creditCard;
          instrumentUncertain = true;
          lower(
            primary.digits != null && institution != null
                ? ConfidenceLevel.medium
                : ConfidenceLevel.low,
            'The card may be a credit card or a debit card',
          );
        }
    }

    // Direction of the action on that instrument.
    final word = finding.action?.word;
    if (word != null) {
      evidence.add(
        primary == null
            ? "'$word' is reported"
            : "'$word' applies to that instrument",
      );
    }
    if (finding.conflict) {
      lower(
        ConfidenceLevel.low,
        'The message reports both a debit and a credit of the same instrument',
      );
    } else if (finding.loose) {
      lower(
        ConfidenceLevel.medium,
        'The wording does not tie the action to the instrument',
      );
    }

    // Nature.
    final nature = natures.detect(
      indicators,
      instrument: instrument,
      direction: finding.direction,
    );
    MessageClass? alternative;
    if (nature.nature != TransactionNature.unknown) {
      evidence.add('${_natureLabel(nature.nature)} wording');
    }
    if (instrument == FinancialInstrument.creditCard &&
        !debit &&
        nature.nature == TransactionNature.unknown) {
      alternative = MessageClass.creditCardBillPayment;
      lower(
        ConfidenceLevel.low,
        'The card was credited without refund or payment wording',
      );
    }
    if (instrumentUncertain) {
      alternative = debit
          ? MessageClass.bankAccountDebit
          : MessageClass.bankAccountCredit;
    }

    // Amount and date.
    if (amount.ambiguous) {
      lower(
        ConfidenceLevel.low,
        'Several amounts could be the transaction amount',
      );
    }
    if (date.implausible) {
      issues.add('The date could not be read; the time of arrival is used');
    } else if (date.yearInferred) {
      issues.add('The year was taken from when the message arrived');
    }

    final bankSide = instrument != FinancialInstrument.creditCard;
    final others = [
      ...finding.otherInstruments,
      for (final mention in indicators.instruments)
        if (primary == null || !mention.sameInstrument(primary)) mention,
    ];
    return ClassificationResult(
      instrument: instrument,
      direction: finding.direction,
      nature: nature.nature,
      confidence: level,
      evidence: evidence,
      issues: issues,
      alternative: alternative,
      amount: amount.amount,
      amounts: indicators.amounts,
      primary: primary,
      institution: institution,
      counterpartAccount: others
          .where(
            (mention) =>
                mention.kind == MentionKind.account && mention.digits != null,
          )
          .firstOrNull,
      namedCard: bankSide
          ? others
                .where(
                  (mention) =>
                      mention.kind == MentionKind.creditCard ||
                      (mention.kind == MentionKind.card &&
                          mention.digits != null),
                )
                .firstOrNull
          : null,
      date: date,
      merchant: MerchantExtractor(
        institutions: institutions,
      ).extract(normalized.text, masked: normalized.masked),
      reference: indicators.reference,
      accountId: accountId,
      creditCardId: creditCardId,
      instrumentUncertain: instrumentUncertain,
      transferLike: nature.transferLike,
    );
  }

  static String _natureLabel(TransactionNature nature) => switch (nature) {
    TransactionNature.purchase => 'Purchase',
    TransactionNature.refund => 'Refund',
    TransactionNature.billPayment => 'Card bill payment',
    TransactionNature.transfer => 'Transfer',
    TransactionNature.salary => 'Salary',
    TransactionNature.dividend => 'Dividend',
    TransactionNature.investment => 'Investment',
    TransactionNature.interest => 'Interest',
    TransactionNature.fee => 'Fee',
    TransactionNature.cashWithdrawal => 'Cash withdrawal',
    TransactionNature.unknown => 'No specific',
  };
}
