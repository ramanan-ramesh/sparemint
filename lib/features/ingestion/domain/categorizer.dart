import 'merchant_rules.dart';

/// Which step of the precedence chain produced a categorisation.
enum CategorizationLevel {
  userRule('Your rule'),
  knownMerchant('Known merchant'),
  merchantAlias('Merchant alias'),
  descriptionPattern('Description keyword'),
  accountRule('Account rule'),
  unclassified('No rule matched');

  const CategorizationLevel(this.label);

  final String label;

  bool get isResolved => this != unclassified;
}

class RuleBook {
  const RuleBook({this.rules = const [], this.merchants = const []});

  /// User rules, oldest first.
  final List<CategoryRule> rules;

  /// Merchants learned from the user's own events.
  final List<Merchant> merchants;
}

class CategorizationResult {
  const CategorizationResult({
    required this.level,
    required this.explanation,
    this.categoryId,
    this.merchantId,
    this.merchantName,
    this.skip = false,
  });

  final CategorizationLevel level;

  /// Human-readable reason, shown wherever the suggestion is shown.
  final String explanation;
  final String? categoryId;
  final String? merchantId;
  final String? merchantName;

  /// A user rule says this payee is never counted.
  final bool skip;
}

/// Deterministic categorisation. Precedence:
///
/// 1. explicit user-defined rules
/// 2. known merchant mappings
/// 3. merchant aliases
/// 4. known description patterns
/// 5. account-specific rules
/// 6. unclassified fallback
class Categorizer {
  const Categorizer(this.book);

  final RuleBook book;

  static const int _minimumAliasLength = 5;

  CategorizationResult categorize({
    String? merchantRaw,
    String? accountId,
    String? creditCardId,
  }) {
    final text = (merchantRaw ?? '').toUpperCase();
    final key = Merchant.keyOf(text);
    final merchant = _resolveMerchant(key, merchantRaw);

    CategorizationResult result(
      CategorizationLevel level,
      String explanation, {
      String? categoryId,
      bool skip = false,
    }) => CategorizationResult(
      level: level,
      explanation: explanation,
      categoryId: categoryId,
      merchantId: merchant?.merchant.id,
      merchantName: merchant?.merchant.name,
      skip: skip,
    );

    // 1. User rules: exact merchant first, then text patterns.
    if (key.isNotEmpty) {
      for (final rule in book.rules.reversed) {
        final matches = switch (rule.kind) {
          RuleKind.merchant => rule.pattern == key,
          RuleKind.pattern =>
            rule.pattern.isNotEmpty && text.contains(rule.pattern),
          RuleKind.account => false,
        };
        if (matches) {
          return result(
            CategorizationLevel.userRule,
            rule.skip
                ? 'Your rule skips "${rule.pattern}"'
                : 'Your rule for "${rule.pattern}"',
            categoryId: rule.skip ? null : rule.categoryId,
            skip: rule.skip,
          );
        }
      }
    }

    // 2 and 3. Known merchants, by exact name or by alias.
    if (merchant != null && merchant.merchant.categoryId != null) {
      return result(
        merchant.exact
            ? CategorizationLevel.knownMerchant
            : CategorizationLevel.merchantAlias,
        merchant.exact
            ? 'Known merchant ${merchant.merchant.name}'
            : 'Alias of ${merchant.merchant.name}',
        categoryId: merchant.merchant.categoryId,
      );
    }

    // 4. Description keywords.
    for (final (pattern, categoryId) in MerchantCatalog.descriptionPatterns) {
      final match = pattern.firstMatch(text);
      if (match != null) {
        return result(
          CategorizationLevel.descriptionPattern,
          'Description contains "${match.group(0)!.trim()}"',
          categoryId: categoryId,
        );
      }
    }

    // 5. Account-specific rules.
    for (final rule in book.rules.reversed) {
      if (rule.kind != RuleKind.account) continue;
      final matchesAccount =
          rule.accountId != null && rule.accountId == accountId;
      final matchesCard =
          rule.creditCardId != null && rule.creditCardId == creditCardId;
      if (matchesAccount || matchesCard) {
        return result(
          CategorizationLevel.accountRule,
          'Your rule for this account',
          categoryId: rule.categoryId,
        );
      }
    }

    // 6. Fallback.
    return result(CategorizationLevel.unclassified, 'No rule matched');
  }

  ({Merchant merchant, bool exact})? _resolveMerchant(
    String key,
    String? merchantRaw,
  ) {
    if (key.isEmpty) return null;
    final known = [...book.merchants, ...MerchantCatalog.builtIn];
    for (final merchant in known) {
      if (Merchant.keyOf(merchant.name) == key ||
          merchant.aliases.contains(key)) {
        return (merchant: merchant, exact: true);
      }
    }
    for (final merchant in known) {
      for (final alias in merchant.aliases) {
        if (alias.length >= _minimumAliasLength && key.contains(alias)) {
          return (merchant: merchant, exact: false);
        }
      }
    }
    return (
      merchant: Merchant(
        id: Merchant.idForKey(key),
        name: Merchant.displayName(merchantRaw ?? key),
      ),
      exact: true,
    );
  }
}
