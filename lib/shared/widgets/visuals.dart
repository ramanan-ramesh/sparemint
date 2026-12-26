import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../features/events/domain/financial_event_type.dart';
import '../../features/investments/domain/investment_holding.dart';

/// Runs a user action and reports the outcome in a snack bar. Domain
/// exceptions carry a message that can be shown as it is.
Future<bool> runAction(
  BuildContext context,
  Future<void> Function() action, {
  String? success,
}) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  try {
    await action();
    if (success != null) {
      messenger
        ?..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(success)));
    }
    return true;
  } on Object catch (error) {
    messenger
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(error.toString())));
    return false;
  }
}

Future<bool> confirm(
  BuildContext context, {
  required String title,
  required String message,
  String action = 'Confirm',
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(action),
          ),
        ],
      ),
    ) ??
    false;

/// Formats a UTC instant in the user's local calendar.
String formatDay(DateTime utc, Duration localOffset) =>
    DateFormat.MMMd().format(utc.toUtc().add(localOffset));

String formatDate(DateTime utc, Duration localOffset) =>
    DateFormat.yMMMd().format(utc.toUtc().add(localOffset));

String formatDateTime(DateTime utc, Duration localOffset) =>
    DateFormat.yMMMd().add_jm().format(utc.toUtc().add(localOffset));

String formatMonth(String monthKey) => DateFormat.yMMMM().format(
  DateTime.utc(
    int.parse(monthKey.substring(0, 4)),
    int.parse(monthKey.substring(5, 7)),
  ),
);

class CategoryVisual {
  const CategoryVisual(this.icon, this.color);

  final IconData icon;
  final Color color;
}

class Visuals {
  const Visuals._();

  static const Map<String, CategoryVisual> _categories = {
    'food': CategoryVisual(Icons.restaurant_rounded, Color(0xFFEF6C00)),
    'groceries': CategoryVisual(
      Icons.local_grocery_store_rounded,
      Color(0xFF43A047),
    ),
    'transport': CategoryVisual(
      Icons.directions_car_rounded,
      Color(0xFF1E88E5),
    ),
    'fuel': CategoryVisual(Icons.local_gas_station_rounded, Color(0xFF6D4C41)),
    'shopping': CategoryVisual(Icons.shopping_bag_rounded, Color(0xFFD81B60)),
    'bills': CategoryVisual(Icons.receipt_long_rounded, Color(0xFF5E35B1)),
    'rent': CategoryVisual(Icons.home_rounded, Color(0xFF00897B)),
    'entertainment': CategoryVisual(Icons.movie_rounded, Color(0xFFF4511E)),
    'subscriptions': CategoryVisual(Icons.autorenew_rounded, Color(0xFF3949AB)),
    'health': CategoryVisual(Icons.favorite_rounded, Color(0xFFE53935)),
    'travel': CategoryVisual(Icons.flight_rounded, Color(0xFF039BE5)),
    'education': CategoryVisual(Icons.school_rounded, Color(0xFF7CB342)),
    'fees': CategoryVisual(Icons.percent_rounded, Color(0xFF757575)),
    'cash': CategoryVisual(Icons.payments_rounded, Color(0xFF8D6E63)),
    'other': CategoryVisual(Icons.category_rounded, Color(0xFF546E7A)),
  };

  static const List<Color> _customPalette = [
    Color(0xFF00ACC1),
    Color(0xFF8E24AA),
    Color(0xFFC0CA33),
    Color(0xFFFB8C00),
    Color(0xFF3949AB),
    Color(0xFF00897B),
    Color(0xFFD81B60),
    Color(0xFF6D4C41),
  ];

  static CategoryVisual category(String? id) {
    final known = _categories[id];
    if (known != null) return known;
    if (id != null && id.startsWith('c-')) {
      final hash = id.codeUnits.fold(0, (h, c) => (h * 31 + c) & 0x7fffffff);
      return CategoryVisual(
        Icons.sell_rounded,
        _customPalette[hash % _customPalette.length],
      );
    }
    return const CategoryVisual(Icons.help_outline_rounded, Color(0xFF90A4AE));
  }

  static IconData investment(InvestmentType type) => switch (type) {
    InvestmentType.mutualFund => Icons.pie_chart_rounded,
    InvestmentType.stock => Icons.show_chart_rounded,
    InvestmentType.fixedDeposit => Icons.lock_clock_rounded,
    InvestmentType.bond => Icons.article_rounded,
    InvestmentType.gold => Icons.diamond_rounded,
    InvestmentType.retirement => Icons.elderly_rounded,
    InvestmentType.other => Icons.savings_rounded,
  };

  static IconData event(FinancialEventType type) => switch (type) {
    FinancialEventType.bankDebit => Icons.north_east_rounded,
    FinancialEventType.creditCardPurchase => Icons.credit_card_rounded,
    FinancialEventType.creditCardRefund ||
    FinancialEventType.bankRefund => Icons.undo_rounded,
    FinancialEventType.creditCardFee ||
    FinancialEventType.creditCardInterest => Icons.percent_rounded,
    FinancialEventType.investmentContribution ||
    FinancialEventType.investmentWithdrawal => Icons.trending_up_rounded,
    FinancialEventType.dividend => Icons.paid_rounded,
    FinancialEventType.unknown => Icons.help_outline_rounded,
  };

  /// Green for gains, the error colour for losses.
  static Color gain(int amountMinor, ColorScheme scheme) =>
      amountMinor < 0 ? scheme.error : const Color(0xFF2E7D32);
}
