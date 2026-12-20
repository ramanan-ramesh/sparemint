import '../../../core/hashing.dart';
import '../../../core/money.dart';
import '../domain/financial_message_parser.dart';
import '../domain/message_source.dart';
import '../domain/parsed_event.dart';
import '../domain/source_checkpoint.dart';

/// Imports a bank or card statement exported as CSV.
///
/// The checkpoint cursor is the list of file fingerprints that were already
/// imported, so the same file is recognised at once. Each row also has its
/// own fingerprint, which makes overlapping statements safe to import.
class StatementImportSource extends MessageSource {
  StatementImportSource({
    required this.providerAccountId,
    required this.last4,
    required this.isCreditCard,
    required this._csv,
    required this._importedAtUtc,
    this.currency = Money.defaultCurrency,
    this.parser = const FinancialMessageParser(),
  });

  static const int _rememberedFiles = 24;

  /// Id of the bank account or credit card the statement belongs to.
  @override
  final String providerAccountId;
  final String last4;
  final bool isCreditCard;
  final String currency;
  final FinancialMessageParser parser;
  final String _csv;
  final DateTime _importedAtUtc;

  @override
  String get sourceId => 'statement:$providerAccountId';

  @override
  SourceType get sourceType => SourceType.statementImport;

  @override
  CursorType get cursorType => CursorType.fileFingerprint;

  String get fileFingerprint =>
      sha256Hex(_csv.replaceAll('\r\n', '\n').trim()).substring(0, 32);

  @override
  Future<FetchResult> fetch(FetchRequest request) async {
    final imported = (request.cursorValue ?? '')
        .split(',')
        .where((value) => value.isNotEmpty)
        .toList();
    if (imported.contains(fileFingerprint)) {
      return FetchResult(const [], nextCursorValue: request.cursorValue);
    }
    final remembered = [...imported, fileFingerprint];
    return FetchResult(
      _rows(),
      nextCursorValue: remembered
          .skip(
            remembered.length > _rememberedFiles
                ? remembered.length - _rememberedFiles
                : 0,
          )
          .join(','),
    );
  }

  List<SourceMessage> _rows() {
    final table = parseCsv(_csv);
    final headerIndex = table.indexWhere(
      (row) =>
          _column(row, _dateNames) >= 0 &&
          (_column(row, _amountNames) >= 0 || _column(row, _debitNames) >= 0),
    );
    if (headerIndex < 0) {
      throw const FormatException(
        'No header row with a date and an amount column was found',
      );
    }
    final header = table[headerIndex];
    final dateColumn = _column(header, _dateNames);
    final descriptionColumn = _column(header, _descriptionNames);
    final debitColumn = _column(header, _debitNames);
    final creditColumn = _column(header, _creditNames);
    final amountColumn = _column(header, _amountNames);
    final typeColumn = _column(header, _typeNames);
    final referenceColumn = _column(header, _referenceNames);

    String cell(List<String> row, int column) =>
        column >= 0 && column < row.length ? row[column].trim() : '';

    final messages = <SourceMessage>[];
    final seen = <String, int>{};
    for (final row in table.skip(headerIndex + 1)) {
      if (row.every((value) => value.trim().isEmpty)) continue;
      final description = cell(row, descriptionColumn);
      final date = parser.parseLocalDate(cell(row, dateColumn));
      final debit = Money.tryParseMinor(
        cell(row, debitColumn),
        currency: currency,
      );
      final credit = Money.tryParseMinor(
        cell(row, creditColumn),
        currency: currency,
      );
      final signed = Money.tryParseMinor(
        cell(row, amountColumn),
        currency: currency,
      );
      final type = cell(row, typeColumn).toLowerCase();

      int? amount;
      bool? isDebit;
      if (debit != null && debit != 0) {
        amount = debit.abs();
        isDebit = true;
      } else if (credit != null && credit != 0) {
        amount = credit.abs();
        isDebit = false;
      } else if (signed != null && signed != 0) {
        amount = signed.abs();
        isDebit = type.isNotEmpty
            ? type.startsWith('d') || type.contains('debit')
            : (isCreditCard ? signed > 0 : signed < 0);
      }

      final identity = hashParts([
        cell(row, dateColumn),
        amount,
        isDebit,
        description.toUpperCase().replaceAll(RegExp(r'\s+'), ' '),
        cell(row, referenceColumn),
      ]);
      final occurrence = seen.update(
        identity,
        (count) => count + 1,
        ifAbsent: () => 0,
      );
      final nativeId = hashParts([identity, occurrence]).substring(0, 40);

      final ParseOutcome outcome;
      if (date == null || amount == null || isDebit == null) {
        outcome = const ParseFailure('invalid_row');
      } else {
        final reference = cell(row, referenceColumn);
        outcome = ParsedEventOutcome(
          parser.fromStatementRow(
            description: description,
            amountMinor: amount,
            isDebit: isDebit,
            localDate: date,
            currency: currency,
            accountLast4: isCreditCard ? null : last4,
            cardLast4: isCreditCard ? last4 : null,
            reference: reference.contains(RegExp(r'\d{6,}')) ? reference : null,
          ),
        );
      }
      messages.add(
        SourceMessage(
          nativeId: nativeId,
          receivedAtUtc: outcome is ParsedEventOutcome
              ? outcome.event.occurredAtUtc
              : _importedAtUtc,
          preParsed: outcome,
        ),
      );
    }
    return messages;
  }

  static const _dateNames = [
    'date',
    'txn date',
    'transaction date',
    'value date',
    'posting date',
  ];
  static const _descriptionNames = [
    'description',
    'narration',
    'particulars',
    'details',
    'transaction details',
    'remarks',
  ];
  static const _debitNames = [
    'debit',
    'withdrawal',
    'withdrawal amt',
    'withdrawal amount',
    'debit amount',
    'dr',
  ];
  static const _creditNames = [
    'credit',
    'deposit',
    'deposit amt',
    'deposit amount',
    'credit amount',
    'cr',
  ];
  static const _amountNames = ['amount', 'transaction amount', 'amount (inr)'];
  static const _typeNames = ['type', 'dr/cr', 'cr/dr', 'debit/credit'];
  static const _referenceNames = [
    'ref',
    'reference',
    'ref no',
    'ref no.',
    'reference no',
    'chq/ref no',
    'chq/ref no.',
    'transaction id',
    'utr',
  ];

  static int _column(List<String> header, List<String> names) =>
      header.indexWhere((value) => names.contains(value.trim().toLowerCase()));

  /// Minimal RFC 4180 reader: quoted fields, escaped quotes, CRLF or LF.
  static List<List<String>> parseCsv(String text) {
    final rows = <List<String>>[];
    var row = <String>[];
    final field = StringBuffer();
    var quoted = false;
    void endField() {
      row.add(field.toString());
      field.clear();
    }

    for (var i = 0; i < text.length; i++) {
      final char = text[i];
      if (quoted) {
        if (char == '"') {
          if (i + 1 < text.length && text[i + 1] == '"') {
            field.write('"');
            i++;
          } else {
            quoted = false;
          }
        } else {
          field.write(char);
        }
      } else if (char == '"') {
        quoted = true;
      } else if (char == ',') {
        endField();
      } else if (char == '\n') {
        endField();
        rows.add(row);
        row = <String>[];
      } else if (char != '\r') {
        field.write(char);
      }
    }
    if (field.isNotEmpty || row.isNotEmpty) {
      endField();
      rows.add(row);
    }
    return rows;
  }
}
