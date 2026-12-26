import '../../../core/json.dart';

/// A merchant the app has seen. Only the display name and its category are
/// kept, so that merchant aggregates can be shown by name.
class Merchant {
  const Merchant({
    required this.id,
    required this.name,
    this.categoryId,
    this.aliases = const [],
  });

  factory Merchant.fromJson(Json json) => Merchant(
    id: json['id'] as String,
    name: json['name'] as String,
    categoryId: json['categoryId'] as String?,
    aliases: stringListFromJson(json['aliases']),
  );

  final String id;
  final String name;
  final String? categoryId;

  /// Normalised keys that also identify this merchant.
  final List<String> aliases;

  /// Upper-case letters and digits only: `Swiggy*Order 12` -> `SWIGGYORDER12`.
  static String keyOf(String raw) =>
      raw.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');

  static String idForKey(String key) {
    final lower = key.toLowerCase();
    return 'm-${lower.length > 40 ? lower.substring(0, 40) : lower}';
  }

  static String displayName(String raw) {
    final words = raw
        .replaceAll(RegExp(r'[._*\-]+'), ' ')
        .trim()
        .split(RegExp(r'\s+'))
        .where((word) => word.isNotEmpty);
    final name = words
        .map(
          (word) => word.length <= 3 && word == word.toUpperCase()
              ? word
              : '${word[0].toUpperCase()}${word.substring(1).toLowerCase()}',
        )
        .join(' ');
    return name.length > 40 ? name.substring(0, 40) : name;
  }

  Json toJson() => {
    'id': id,
    'name': name,
    'categoryId': categoryId,
    'aliases': aliases,
  };
}

enum RuleKind {
  /// Matches the normalised merchant key.
  merchant,

  /// Matches a word or phrase in the merchant or payee text.
  pattern,

  /// Applies to everything paid from one account or card.
  account,
}

/// A user-defined rule, usually created by categorising or skipping an item
/// in the inbox. A rule either names the category of a payee or says that
/// the payee is never counted.
class CategoryRule {
  const CategoryRule({
    required this.id,
    required this.kind,
    required this.createdAt,
    this.pattern = '',
    this.accountId,
    this.creditCardId,
    this.categoryId,
    this.skip = false,
  });

  factory CategoryRule.fromJson(Json json) => CategoryRule(
    id: json['id'] as String,
    kind: enumFromJson(RuleKind.values, json['kind'], RuleKind.merchant),
    pattern: json['pattern'] as String? ?? '',
    accountId: json['accountId'] as String?,
    creditCardId: json['creditCardId'] as String?,
    categoryId: json['categoryId'] as String?,
    // Earlier versions remembered a type such as a transfer or a card
    // payment instead of a category. Such a payee is not spending.
    skip:
        json['skip'] as bool? ??
        (json['categoryId'] == null && json['eventType'] != null),
    createdAt: dateFromJson(json['createdAt'])!,
  );

  final String id;
  final RuleKind kind;

  /// Merchant key for [RuleKind.merchant], upper-case text for
  /// [RuleKind.pattern], unused for [RuleKind.account].
  final String pattern;

  /// Instrument of an account rule.
  final String? accountId;
  final String? creditCardId;
  final String? categoryId;

  /// The payee is never counted and never asked about.
  final bool skip;
  final DateTime createdAt;

  static String idForMerchantKey(String key) =>
      'rule-${Merchant.idForKey(key)}';

  String get description => switch (kind) {
    RuleKind.merchant => 'Merchant "$pattern"',
    RuleKind.pattern => 'Text contains "$pattern"',
    RuleKind.account => 'Everything from one account or card',
  };

  Json toJson() => {
    'id': id,
    'kind': kind.name,
    'pattern': pattern,
    'accountId': accountId,
    'creditCardId': creditCardId,
    'categoryId': categoryId,
    'skip': skip,
    'createdAt': dateToJson(createdAt),
  };
}

/// Built-in merchant knowledge: canonical name, category and aliases.
class MerchantCatalog {
  const MerchantCatalog._();

  static const List<Merchant> builtIn = [
    Merchant(
      id: 'swiggy',
      name: 'Swiggy',
      categoryId: 'food',
      aliases: ['SWIGGY', 'BUNDLTECH'],
    ),
    Merchant(
      id: 'zomato',
      name: 'Zomato',
      categoryId: 'food',
      aliases: ['ZOMATO', 'ETERNAL'],
    ),
    Merchant(
      id: 'dominos',
      name: "Domino's",
      categoryId: 'food',
      aliases: ['DOMINOS', 'JUBILANTFOOD'],
    ),
    Merchant(
      id: 'mcdonalds',
      name: "McDonald's",
      categoryId: 'food',
      aliases: ['MCDONALDS', 'HARDCASTLE'],
    ),
    Merchant(
      id: 'starbucks',
      name: 'Starbucks',
      categoryId: 'food',
      aliases: ['STARBUCKS', 'TATASTARBUCKS'],
    ),
    Merchant(
      id: 'bigbasket',
      name: 'BigBasket',
      categoryId: 'groceries',
      aliases: ['BIGBASKET', 'SUPERMARKETGROCERY'],
    ),
    Merchant(
      id: 'blinkit',
      name: 'Blinkit',
      categoryId: 'groceries',
      aliases: ['BLINKIT', 'GROFERS'],
    ),
    Merchant(
      id: 'zepto',
      name: 'Zepto',
      categoryId: 'groceries',
      aliases: ['ZEPTO', 'KIRANAKART'],
    ),
    Merchant(
      id: 'dmart',
      name: 'DMart',
      categoryId: 'groceries',
      aliases: ['DMART', 'AVENUESUPERMARTS'],
    ),
    Merchant(
      id: 'amazon',
      name: 'Amazon',
      categoryId: 'shopping',
      aliases: ['AMAZON', 'AMAZONPAY', 'AMAZONPAYINDIA', 'AMZN'],
    ),
    Merchant(
      id: 'flipkart',
      name: 'Flipkart',
      categoryId: 'shopping',
      aliases: ['FLIPKART'],
    ),
    Merchant(
      id: 'myntra',
      name: 'Myntra',
      categoryId: 'shopping',
      aliases: ['MYNTRA'],
    ),
    Merchant(
      id: 'ajio',
      name: 'AJIO',
      categoryId: 'shopping',
      aliases: ['AJIO'],
    ),
    Merchant(
      id: 'uber',
      name: 'Uber',
      categoryId: 'transport',
      aliases: ['UBER', 'UBERINDIA'],
    ),
    Merchant(
      id: 'ola',
      name: 'Ola',
      categoryId: 'transport',
      aliases: ['OLA', 'OLACABS', 'ANITECHNOLOGIES'],
    ),
    Merchant(
      id: 'rapido',
      name: 'Rapido',
      categoryId: 'transport',
      aliases: ['RAPIDO', 'ROPPEN'],
    ),
    Merchant(
      id: 'irctc',
      name: 'IRCTC',
      categoryId: 'travel',
      aliases: ['IRCTC'],
    ),
    Merchant(
      id: 'makemytrip',
      name: 'MakeMyTrip',
      categoryId: 'travel',
      aliases: ['MAKEMYTRIP'],
    ),
    Merchant(
      id: 'indigo',
      name: 'IndiGo',
      categoryId: 'travel',
      aliases: ['INDIGO', 'INTERGLOBE'],
    ),
    Merchant(
      id: 'netflix',
      name: 'Netflix',
      categoryId: 'subscriptions',
      aliases: ['NETFLIX'],
    ),
    Merchant(
      id: 'spotify',
      name: 'Spotify',
      categoryId: 'subscriptions',
      aliases: ['SPOTIFY'],
    ),
    Merchant(
      id: 'hotstar',
      name: 'Disney+ Hotstar',
      categoryId: 'subscriptions',
      aliases: ['HOTSTAR', 'JIOHOTSTAR'],
    ),
    Merchant(
      id: 'youtube',
      name: 'YouTube',
      categoryId: 'subscriptions',
      aliases: ['YOUTUBE', 'GOOGLEYOUTUBE'],
    ),
    Merchant(
      id: 'bookmyshow',
      name: 'BookMyShow',
      categoryId: 'entertainment',
      aliases: ['BOOKMYSHOW', 'BIGTREE'],
    ),
    Merchant(
      id: 'pvr',
      name: 'PVR INOX',
      categoryId: 'entertainment',
      aliases: ['PVR', 'PVRINOX', 'PVRCINEMAS'],
    ),
    Merchant(
      id: 'airtel',
      name: 'Airtel',
      categoryId: 'bills',
      aliases: ['AIRTEL', 'BHARTIAIRTEL'],
    ),
    Merchant(
      id: 'jio',
      name: 'Jio',
      categoryId: 'bills',
      aliases: ['JIO', 'RELIANCEJIO'],
    ),
    Merchant(
      id: 'bescom',
      name: 'BESCOM',
      categoryId: 'bills',
      aliases: ['BESCOM'],
    ),
    Merchant(
      id: 'hpcl',
      name: 'HP Petrol',
      categoryId: 'fuel',
      aliases: ['HPCL', 'HINDUSTANPETROLEUM'],
    ),
    Merchant(
      id: 'iocl',
      name: 'IndianOil',
      categoryId: 'fuel',
      aliases: ['IOCL', 'INDIANOIL'],
    ),
    Merchant(
      id: 'bpcl',
      name: 'Bharat Petroleum',
      categoryId: 'fuel',
      aliases: ['BPCL', 'BHARATPETROLEUM'],
    ),
    Merchant(
      id: 'apollo',
      name: 'Apollo Pharmacy',
      categoryId: 'health',
      aliases: ['APOLLO', 'APOLLOPHARMACY'],
    ),
    Merchant(
      id: 'pharmeasy',
      name: 'PharmEasy',
      categoryId: 'health',
      aliases: ['PHARMEASY'],
    ),
    Merchant(
      id: 'tata1mg',
      name: 'Tata 1mg',
      categoryId: 'health',
      aliases: ['TATA1MG', '1MG'],
    ),
    Merchant(
      id: 'udemy',
      name: 'Udemy',
      categoryId: 'education',
      aliases: ['UDEMY'],
    ),
    Merchant(
      id: 'coursera',
      name: 'Coursera',
      categoryId: 'education',
      aliases: ['COURSERA'],
    ),
  ];

  /// Keyword patterns applied to the merchant or payee text when no
  /// merchant is recognised. The first match wins.
  static final List<(RegExp, String)> descriptionPatterns = [
    (
      RegExp(
        r'ELECTRIC|WATER BILL|GAS BILL|BROADBAND|RECHARGE|\bDTH\b|POSTPAID|PREPAID|INSURANCE',
      ),
      'bills',
    ),
    (RegExp(r'PETROL|FUEL|DIESEL|FILLING STATION'), 'fuel'),
    (RegExp(r'PHARMA|MEDICAL|HOSPITAL|CLINIC|DIAGNOSTIC'), 'health'),
    (
      RegExp(r'RESTAURANT|CAFE|KITCHEN|BAKERY|DHABA|BIRYANI|PIZZA|\bFOODS?\b'),
      'food',
    ),
    (RegExp(r'SUPERMARKET|GROCER|KIRANA|PROVISION|\bMART\b'), 'groceries'),
    (RegExp(r'\bRENT\b|HOUSING SOCIETY|MAINTENANCE'), 'rent'),
    (RegExp(r'SCHOOL|COLLEGE|TUITION|UNIVERSITY|ACADEMY'), 'education'),
    (RegExp(r'CINEMA|MOVIE|THEATRE|GAMING'), 'entertainment'),
    (RegExp(r'AIRLINE|AIRWAYS|HOTEL|RESORT|RAILWAY|\bTRAVELS?\b'), 'travel'),
    (RegExp(r'METRO|\bCAB\b|TAXI|PARKING|\bTOLL\b|FASTAG'), 'transport'),
  ];
}
