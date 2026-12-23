import '../../events/domain/financial_aggregate.dart';

class SpendingCategory {
  const SpendingCategory(this.id, this.label, {this.custom = false});

  factory SpendingCategory.fromJson(Map<String, dynamic> json) =>
      SpendingCategory(
        json['id'] as String,
        json['label'] as String,
        custom: true,
      );

  final String id;
  final String label;

  /// Created by the user rather than built in.
  final bool custom;

  Map<String, dynamic> toJson() => {'id': id, 'label': label};
}

class Categories {
  const Categories._();

  static const String fees = 'fees';
  static const String cash = 'cash';
  static const String unclassified = Metrics.unclassifiedCategory;

  static const List<SpendingCategory> builtIn = [
    SpendingCategory('food', 'Food & dining'),
    SpendingCategory('groceries', 'Groceries'),
    SpendingCategory('transport', 'Transport'),
    SpendingCategory('fuel', 'Fuel'),
    SpendingCategory('shopping', 'Shopping'),
    SpendingCategory('bills', 'Bills & utilities'),
    SpendingCategory('rent', 'Rent & housing'),
    SpendingCategory('entertainment', 'Entertainment'),
    SpendingCategory('subscriptions', 'Subscriptions'),
    SpendingCategory('health', 'Health'),
    SpendingCategory('travel', 'Travel'),
    SpendingCategory('education', 'Education'),
    SpendingCategory(fees, 'Fees & charges'),
    SpendingCategory(cash, 'Cash spending'),
    SpendingCategory('other', 'Other'),
  ];

  static List<SpendingCategory> _custom = const [];

  /// Built-in categories followed by the user's own.
  static List<SpendingCategory> get all => [...builtIn, ..._custom];

  /// Replaces the user's own categories, kept so that labels resolve
  /// everywhere without passing the list around.
  static void useCustom(Iterable<SpendingCategory> custom) =>
      _custom = List.unmodifiable(custom);

  static String label(String? id) {
    for (final category in all) {
      if (category.id == id) return category.label;
    }
    return 'Unclassified';
  }
}
