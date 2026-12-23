import 'dart:convert';

import 'package:flutter/services.dart';

import 'institutions.dart';

/// A bank from the bundled catalogue. [code] is the lowercase IFSC prefix
/// and is the stable identifier to persist.
class Bank {
  const Bank({required this.code, required this.name, this.symbolAsset});

  final String code;
  final String name;

  /// The bundled SVG symbol, or null when the bank has none.
  final String? symbolAsset;

  String get initials => Institutions.initials(name);
}

/// The banks bundled under `assets/banks`, searchable by name or IFSC code.
class BankCatalogue {
  BankCatalogue(Iterable<Bank> banks) : banks = List.unmodifiable(banks);

  static const String _banksAsset = 'assets/banks/banks.json';
  static const String _symbolDirectory = 'assets/banks/symbols/';

  /// Parses the `banks.json` document. [symbols] are the bundled asset paths;
  /// banks whose `<code>.svg` is among them get a [Bank.symbolAsset].
  factory BankCatalogue.parse(
    String banksJson, {
    Set<String> symbols = const {},
  }) {
    final names = (jsonDecode(banksJson) as Map).cast<String, String>();
    return BankCatalogue(
      [
        for (final entry in names.entries)
          Bank(
            code: entry.key.toLowerCase(),
            name: entry.value,
            symbolAsset:
                symbols.contains(
                  '$_symbolDirectory${entry.key.toLowerCase()}.svg',
                )
                ? '$_symbolDirectory${entry.key.toLowerCase()}.svg'
                : null,
          ),
      ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase())),
    );
  }

  static Future<BankCatalogue>? _bundled;
  static BankCatalogue? _bundledNow;

  /// The bundled catalogue once [load] has finished, so that screens can
  /// show it without waiting a frame.
  static BankCatalogue? get loaded => _bundledNow;

  /// Loads the catalogue once from [bundle] (the root bundle by default).
  static Future<BankCatalogue> load([AssetBundle? bundle]) {
    if (bundle != null) return _read(bundle);
    return _bundled ??= _read(rootBundle).then(
      (catalogue) {
        _bundledNow = catalogue;
        return catalogue;
      },
      onError: (Object error) {
        _bundled = null;
        throw error;
      },
    );
  }

  static Future<BankCatalogue> _read(AssetBundle bundle) async {
    final manifest = await AssetManifest.loadFromAssetBundle(bundle);
    return BankCatalogue.parse(
      await bundle.loadString(_banksAsset),
      symbols: manifest
          .listAssets()
          .where((asset) => asset.startsWith(_symbolDirectory))
          .toSet(),
    );
  }

  final List<Bank> banks;

  Bank? byCode(String? code) {
    final wanted = code?.trim().toLowerCase();
    if (wanted == null || wanted.isEmpty) return null;
    for (final bank in banks) {
      if (bank.code == wanted) return bank;
    }
    return null;
  }

  Bank? byName(String? name) {
    final wanted = name?.trim().toLowerCase();
    if (wanted == null || wanted.isEmpty) return null;
    for (final bank in banks) {
      if (bank.name.toLowerCase() == wanted) return bank;
    }
    return null;
  }

  /// Banks whose name contains [query], or whose code is a prefix of it
  /// (`HDFC0001234`) or starts with it (`HD`). Exact codes come first, then
  /// names starting with the query. An empty query returns every bank.
  List<Bank> search(String query) {
    final wanted = query.trim().toLowerCase();
    if (wanted.isEmpty) return banks;
    final exact = <Bank>[];
    final prefixed = <Bank>[];
    final others = <Bank>[];
    for (final bank in banks) {
      final name = bank.name.toLowerCase();
      if (bank.code == wanted) {
        exact.add(bank);
      } else if (name.startsWith(wanted)) {
        prefixed.add(bank);
      } else if (name.contains(wanted) ||
          bank.code.startsWith(wanted) ||
          // A longer entry such as "icici" or "hdfc0001234" still finds the
          // four-letter code.
          (wanted.length > bank.code.length &&
              !wanted.contains(' ') &&
              wanted.startsWith(bank.code))) {
        others.add(bank);
      }
    }
    return [...exact, ...prefixed, ...others];
  }
}
