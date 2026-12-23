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
import '../../goals/application/goal_service.dart';
import '../../goals/presentation/goal_detail_screen.dart';
import '../../goals/presentation/goals_screen.dart';
import '../../ingestion/domain/categories.dart';
import '../../insights/application/insights_service.dart';
import '../../insights/domain/insight_rules.dart';
import '../../insights/presentation/insights_screen.dart';

class HomeData {
  const HomeData({
    required this.currency,
    required this.months,
    required this.cashMinor,
    required this.outstandingMinor,
    required this.investmentsMinor,
    required this.goals,
    required this.openReviews,
    required this.insights,
    required this.isEmpty,
  });

  final String currency;

  /// The last six months, oldest first; the last one is the current month.
  final List<FinancialAggregate> months;
  final int cashMinor;
  final int outstandingMinor;
  final int investmentsMinor;
  final List<GoalSnapshot> goals;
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
    final accounts = await services.accounts.accounts();
    final cards = await services.accounts.cards();
    final portfolio = await services.investments.portfolio();
    final overview = await services.goals.overview();
    final inbox = await services.review.inbox();
    final open = overview.goals.where((goal) => goal.status.isOpen).toList()
      ..sort((a, b) => b.funding.progress.compareTo(a.funding.progress));
    return HomeData(
      currency: currency,
      months: months,
      cashMinor: accounts
          .where((account) => account.currency == currency)
          .where((account) => account.countsInTotals)
          .fold(0, (sum, account) => sum + account.balanceMinor),
      outstandingMinor: cards
          .where((card) => card.currency == currency)
          .where((card) => card.countsInTotals)
          .fold(0, (sum, card) => sum + card.outstandingMinor),
      investmentsMinor: portfolio.byCurrency[currency]?.valueMinor ?? 0,
      goals: open.take(3).toList(),
      openReviews: inbox.openCount,
      insights: (await services.insights.insights(currency)).take(2).toList(),
      isEmpty:
          accounts.isEmpty &&
          cards.isEmpty &&
          portfolio.holdings.isEmpty &&
          overview.goals.isEmpty &&
          overview.savings.isEmpty &&
          inbox.openCount == 0 &&
          months.every((month) => month.metrics.isEmpty),
    );
  }
}

/// The month at a glance, with shortcuts into review, goals and insights.
class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key, required this.onNavigate});

  /// Switches to another primary destination by index.
  final ValueChanged<int> onNavigate;

  @override
  Widget build(BuildContext context) => LoadView<HomeCubit, HomeData>(
    builder: (context, data) {
      final theme = Theme.of(context);
      final scheme = theme.colorScheme;
      final current = data.current;
      String money(int minor, {bool compact = false, bool signed = false}) =>
          Money.format(minor, data.currency, compact: compact, signed: signed);

      if (data.isEmpty) return _Welcome(onNavigate: onNavigate);

      final rate = current.savingsRate;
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
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: StatTile(
                        label: 'Income',
                        value: money(current.income, compact: true),
                      ),
                    ),
                    Expanded(
                      child: StatTile(
                        label: 'Kept',
                        value: money(
                          current.netSavings,
                          compact: true,
                          signed: true,
                        ),
                      ),
                    ),
                    Expanded(
                      child: StatTile(
                        label: 'Savings rate',
                        value: rate == null
                            ? '–'
                            : '${(rate * 100).toStringAsFixed(0)}%',
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          if (data.openReviews > 0) ...[
            const SizedBox(height: 12),
            AppCard(
              color: scheme.tertiaryContainer,
              onTap: () => onNavigate(1),
              child: Row(
                children: [
                  Icon(Icons.inbox_rounded, color: scheme.onTertiaryContainer),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      data.openReviews == 1
                          ? '1 item is waiting for your review'
                          : '${data.openReviews} items are waiting for your '
                                'review',
                      style: theme.textTheme.titleSmall?.copyWith(
                        color: scheme.onTertiaryContainer,
                      ),
                    ),
                  ),
                  Icon(
                    Icons.chevron_right_rounded,
                    color: scheme.onTertiaryContainer,
                  ),
                ],
              ),
            ),
          ],
          const SectionHeader('Last six months'),
          AppCard(
            onTap: () => onNavigate(3),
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
          if (categories.isNotEmpty) ...[
            const SectionHeader('Top categories this month'),
            AppCard(
              child: Column(
                children: [
                  for (final entry in categories.take(3))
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
          if (data.goals.isNotEmpty) ...[
            SectionHeader(
              'Goals',
              trailing: TextButton(
                onPressed: () => onNavigate(2),
                child: const Text('See all'),
              ),
            ),
            for (final goal in data.goals)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: GoalCard(
                  snapshot: goal,
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => GoalDetailScreen(goalId: goal.goal.id),
                    ),
                  ),
                ),
              ),
          ],
          const SectionHeader('Where you stand'),
          AppCard(
            onTap: () => onNavigate(4),
            child: Row(
              children: [
                Expanded(
                  child: StatTile(
                    label: 'Cash & bank',
                    value: money(data.cashMinor, compact: true),
                  ),
                ),
                Expanded(
                  child: StatTile(
                    label: 'Investments',
                    value: money(data.investmentsMinor, compact: true),
                  ),
                ),
                Expanded(
                  child: StatTile(
                    label: 'Owed on cards',
                    value: money(data.outstandingMinor, compact: true),
                  ),
                ),
              ],
            ),
          ),
          if (data.insights.isNotEmpty) ...[
            SectionHeader(
              'Insights',
              trailing: TextButton(
                onPressed: () => onNavigate(3),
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
            'Add your accounts, then paste a bank alert or import a '
            'statement. Sparemint keeps totals, goals and insights, not a '
            'list of your transactions.',
        action: Wrap(
          spacing: 8,
          runSpacing: 8,
          alignment: WrapAlignment.center,
          children: [
            FilledButton.icon(
              onPressed: () => onNavigate(4),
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
