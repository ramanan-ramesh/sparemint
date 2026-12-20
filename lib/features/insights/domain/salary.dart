import '../../../core/clock.dart';
import '../../../core/id_generator.dart';
import '../../../core/json.dart';
import '../../../core/storage/collections.dart';
import '../../../core/storage/document_store.dart';

/// One entry of the salary history. Revisions are immutable: a change of
/// salary is recorded as a new revision, never by editing an old one.
class SalaryRevision {
  const SalaryRevision({
    required this.id,
    required this.effectiveFrom,
    required this.monthlyAmountMinor,
    required this.currency,
    required this.createdAt,
    this.employer = '',
    this.note = '',
  });

  factory SalaryRevision.fromJson(Json json) => SalaryRevision(
    id: json['id'] as String,
    effectiveFrom: dateFromJson(json['effectiveFrom'])!,
    monthlyAmountMinor: json['monthlyAmountMinor'] as int,
    currency: json['currency'] as String,
    employer: json['employer'] as String? ?? '',
    note: json['note'] as String? ?? '',
    createdAt: dateFromJson(json['createdAt'])!,
  );

  final String id;
  final DateTime effectiveFrom;
  final int monthlyAmountMinor;
  final String currency;
  final String employer;
  final String note;
  final DateTime createdAt;

  Json toJson() => {
    'id': id,
    'effectiveFrom': dateToJson(effectiveFrom),
    'monthlyAmountMinor': monthlyAmountMinor,
    'currency': currency,
    'employer': employer,
    'note': note,
    'createdAt': dateToJson(createdAt),
  };
}

class SalaryStep {
  const SalaryStep(this.revision, this.previous);

  final SalaryRevision revision;
  final SalaryRevision? previous;

  /// Change against the previous revision in the same currency, in percent.
  double? get changePercent {
    final before = previous;
    if (before == null ||
        before.currency != revision.currency ||
        before.monthlyAmountMinor <= 0) {
      return null;
    }
    return (revision.monthlyAmountMinor - before.monthlyAmountMinor) /
        before.monthlyAmountMinor *
        100;
  }
}

class SalaryException implements Exception {
  const SalaryException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Append-only salary history.
class SalaryService {
  SalaryService({
    required this._store,
    required this._collections,
    required this._clock,
    required this._ids,
  });

  final DocumentStore _store;
  final Collections _collections;
  final Clock _clock;
  final IdGenerator _ids;

  Future<SalaryRevision> addRevision({
    required DateTime effectiveFrom,
    required int monthlyAmountMinor,
    required String currency,
    String employer = '',
    String note = '',
  }) => _store.runTransaction((tx) async {
    if (monthlyAmountMinor <= 0) {
      throw const SalaryException('Enter a salary above zero.');
    }
    final day = DateTime.utc(
      effectiveFrom.year,
      effectiveFrom.month,
      effectiveFrom.day,
    );
    final existing = await tx.list(_collections.salaryRevisions);
    if (existing.any((item) => dateFromJson(item['effectiveFrom']) == day)) {
      throw const SalaryException(
        'There is already a revision effective on that date.',
      );
    }
    final revision = SalaryRevision(
      id: _ids.newId('sal-'),
      effectiveFrom: day,
      monthlyAmountMinor: monthlyAmountMinor,
      currency: currency,
      employer: employer.trim(),
      note: note.trim(),
      createdAt: _clock.nowUtc(),
    );
    tx.set(_collections.salaryRevisions, revision.id, revision.toJson());
    return revision;
  });

  /// Revisions oldest first, each with the one before it.
  Future<List<SalaryStep>> history() async {
    final revisions =
        (await _store.list(
            _collections.salaryRevisions,
          )).map(SalaryRevision.fromJson).toList()
          ..sort((a, b) => a.effectiveFrom.compareTo(b.effectiveFrom));
    return [
      for (var i = 0; i < revisions.length; i++)
        SalaryStep(revisions[i], i == 0 ? null : revisions[i - 1]),
    ];
  }
}
