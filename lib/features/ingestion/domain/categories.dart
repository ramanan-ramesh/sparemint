import '../../events/domain/financial_aggregate.dart';

class SpendingCategory {
  const SpendingCategory(this.id, this.label);

  final String id;
  final String label;
}

class Categories {
  const Categories._();

  static const String fees = 'fees';
  static const String cash = 'cash';
  static const String unclassified = Metrics.unclassifiedCategory;

  static const List<SpendingCategory> all = [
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

  static String label(String? id) {
    for (final category in all) {
      if (category.id == id) return category.label;
    }
    return 'Unclassified';
  }
}
