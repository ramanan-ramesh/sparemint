import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../app/app_services.dart';
import '../../../app/sample_data.dart';
import '../../../core/money.dart';
import '../../../core/period.dart';
import '../../../shared/widgets/components.dart';
import '../../../shared/widgets/store_cubit.dart';
import '../../../shared/widgets/visuals.dart';
import '../../events/domain/financial_aggregate.dart';
import '../../ingestion/domain/categories.dart';
import '../../insights/application/insights_service.dart';
import '../../insights/domain/insight_rules.dart';
import '../../insights/presentation/insights_screen.dart';

class HomeData {
  const HomeData({
    required this.currency,
    required this.months,
    required this.openReviews,
    required this.insights,
    required this.isEmpty,
  });

  final String currency;

  /// The last six months, oldest first; the last one is the current month.
  final List<FinancialAggregate> months;

  /// Transactions that wait for a category.
  final int openReviews;
  final List<Insight> insights;

  /// Nothing has been set up or imported yet.
  final bool isEmpty;

  FinancialAggregate get current => months.last;

  FinancialAggregate get previous => months[months.length - 2];
}

class HomeCubit extends StoreCubit<HomeData> {
  HomeCubit(super.services);

  @override
  Future<HomeData> load() async {
    final currencies = await services.insights.currencies();
    final currency = currencies.contains(Money.defaultCurrency)
        ? Money.defaultCurrency
        : currencies.first;
    final months = await services.aggregates.months(
      Period.lastMonths(
        services.insights.currentMonth,
        InsightsService.monthlyPoints,
      ),
      currency,
    );
    final inbox = await services.review.inbox();
    return HomeData(
      currency: currency,
      months: months,
      openReviews: inbox.openCount,
      insights: (await services.insights.insights(currency)).take(2).toList(),
      isEmpty:
          inbox.openCount == 0 &&
          months.every((month) => month.metrics.isEmpty) &&
          (await services.accounts.accounts()).isEmpty &&
          (await services.accounts.cards()).isEmpty &&
          (await services.investments.portfolio()).holdings.isEmpty,
    );
  }
}

/// What was spent this month and where it went, with shortcuts into the
/// inbox and the insights.
class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key, required this.onNavigate});

  static const int _review = 1;
  static const int _insights = 2;
  static const int _accounts = 3;

  /// Switches to another primary destination by index.
  final ValueChanged<int> onNavigate;

  @override
  Widget build(BuildContext context) => LoadView<HomeCubit, HomeData>(
    builder: (context, data) {
      final theme = Theme.of(context);
      final scheme = theme.colorScheme;
      final current = data.current;
      String money(int minor) => Money.format(minor, data.currency);

      if (data.isEmpty) return _Welcome(onNavigate: onNavigate);

      final categories =
          current.dimension(Metrics.expenseCategoryPrefix).entries.toList()
            ..sort((a, b) => b.value.compareTo(a.value));
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
        children: [
          AppCard(
            color: scheme.primaryContainer,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Spent in ${formatMonth(current.period)}',
                  style: theme.textTheme.labelLarge,
                ),
                const SizedBox(height: 4),
                TweenAnimationBuilder<double>(
                  tween: Tween(end: current.expense.toDouble()),
                  duration: const Duration(milliseconds: 800),
                  curve: Curves.easeOutCubic,
                  builder: (context, value, _) => Text(
                    money(value.round()),
                    style: theme.textTheme.displaySmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                if (data.previous.expense > 0)
                  Text(
                    '${InsightRules.monthName(data.previous.period)} in total: '
                    '${money(data.previous.expense)}',
                    style: theme.textTheme.bodySmall,
                  ),
              ],
            ),
          ),
          if (data.openReviews > 0) ...[
            const SizedBox(height: 12),
            AppCard(
              color: scheme.secondaryContainer,
              onTap: () => onNavigate(_review),
              child: Row(
                children: [
                  Icon(Icons.inbox_rounded, color: scheme.onSecondaryContainer),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      data.openReviews == 1
                          ? '1 transaction to categorise'
                          : '${data.openReviews} transactions to categorise',
                      style: theme.textTheme.titleSmall?.copyWith(
                        color: scheme.onSecondaryContainer,
                      ),
                    ),
                  ),
                  Icon(
                    Icons.chevron_right_rounded,
                    color: scheme.onSecondaryContainer,
                  ),
                ],
              ),
            ),
          ],
          if (categories.isNotEmpty) ...[
            const SectionHeader('Where it went this month'),
            AppCard(
              child: Column(
                children: [
                  for (final entry in categories.take(5))
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Row(
                        children: [
                          Icon(
                            Visuals.category(entry.key).icon,
                            color: Visuals.category(entry.key).color,
                          ),
                          const SizedBox(width: 12),
                          Expanded(child: Text(Categories.label(entry.key))),
                          Text(
                            money(entry.value),
                            style: theme.textTheme.titleSmall,
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ],
          const SectionHeader('Last six months'),
          AppCard(
            onTap: () => onNavigate(_insights),
            child: BarChart(
              color: scheme.primary,
              height: 130,
              selectedIndex: data.months.length - 1,
              data: [
                for (final month in data.months)
                  BarDatum(InsightRules.monthName(month.period), month.expense),
              ],
            ),
          ),
          if (data.insights.isNotEmpty) ...[
            SectionHeader(
              'Insights',
              trailing: TextButton(
                onPressed: () => onNavigate(_insights),
                child: const Text('See all'),
              ),
            ),
            for (final insight in data.insights)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: InsightCard(insight: insight, compact: true),
              ),
          ],
        ],
      );
    },
  );
}

class _Welcome extends StatelessWidget {
  const _Welcome({required this.onNavigate});

  final ValueChanged<int> onNavigate;

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.all(16),
    children: [
      EmptyState(
        icon: Icons.eco_rounded,
        title: 'Welcome to Sparemint',
        message:
            'Paste a bank alert, import a statement or add an expense, then '
            'give what you want to track a category. Sparemint keeps totals '
            'by category, not a list of your transactions.',
        action: Wrap(
          spacing: 8,
          runSpacing: 8,
          alignment: WrapAlignment.center,
          children: [
            FilledButton.icon(
              onPressed: () => onNavigate(HomeScreen._accounts),
              icon: const Icon(Icons.account_balance_rounded),
              label: const Text('Add an account'),
            ),
            OutlinedButton.icon(
              onPressed: () => runAction(
                context,
                () => SampleData.load(context.read<AppServices>()),
                success: 'Sample data loaded',
              ),
              icon: const Icon(Icons.auto_awesome_rounded),
              label: const Text('Try with sample data'),
            ),
          ],
        ),
      ),
    ],
  );
}
