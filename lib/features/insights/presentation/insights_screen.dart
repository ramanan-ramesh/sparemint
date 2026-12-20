import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';

import '../../../core/money.dart';
import '../../../shared/widgets/components.dart';
import '../../../shared/widgets/store_cubit.dart';
import '../../../shared/widgets/visuals.dart';
import '../../events/domain/financial_aggregate.dart';
import '../../ingestion/domain/categories.dart';
import '../application/insights_service.dart';
import '../domain/insight_rules.dart';

class InsightsData {
  const InsightsData({
    required this.currencies,
    required this.currency,
    required this.range,
    required this.series,
    required this.insights,
    required this.merchantNames,
  });

  final List<String> currencies;
  final String currency;
  final ReportRange range;
  final List<FinancialAggregate> series;
  final List<Insight> insights;
  final Map<String, String> merchantNames;
}

class InsightsCubit extends StoreCubit<InsightsData> {
  InsightsCubit(super.services);

  ReportRange _range = ReportRange.monthly;
  String? _currency;

  void setRange(ReportRange range) {
    _range = range;
    refresh();
  }

  void setCurrency(String currency) {
    _currency = currency;
    refresh();
  }

  @override
  Future<InsightsData> load() async {
    final currencies = await services.insights.currencies();
    final currency = currencies.contains(_currency)
        ? _currency!
        : currencies.contains(Money.defaultCurrency)
        ? Money.defaultCurrency
        : currencies.first;
    return InsightsData(
      currencies: currencies,
      currency: currency,
      range: _range,
      series: await services.insights.series(_range, currency),
      insights: await services.insights.insights(currency),
      merchantNames: await services.ingestion.merchantNames(),
    );
  }
}

/// Charts and insight cards. Everything shown is read from aggregates; no
/// individual transaction is listed because none is kept.
class InsightsScreen extends StatefulWidget {
  const InsightsScreen({super.key});

  @override
  State<InsightsScreen> createState() => _InsightsScreenState();
}

class _InsightsScreenState extends State<InsightsScreen> {
  int? _selected;
  ReportRange? _selectedFor;

  static String barLabel(FinancialAggregate aggregate) =>
      switch (aggregate.granularity) {
        AggregateGranularity.day => int.parse(
          aggregate.period.substring(8),
        ).toString(),
        AggregateGranularity.month => InsightRules.monthName(aggregate.period),
        AggregateGranularity.year => aggregate.period,
      };

  static String periodTitle(FinancialAggregate aggregate) =>
      switch (aggregate.granularity) {
        AggregateGranularity.day => DateFormat.yMMMEd().format(
          DateTime.parse(aggregate.period),
        ),
        AggregateGranularity.month => formatMonth(aggregate.period),
        AggregateGranularity.year => aggregate.period,
      };

  @override
  Widget build(BuildContext context) => LoadView<InsightsCubit, InsightsData>(
    builder: (context, data) {
      final theme = Theme.of(context);
      final scheme = theme.colorScheme;
      final cubit = context.read<InsightsCubit>();
      final series = data.series;
      final index =
          _selectedFor == data.range &&
              _selected != null &&
              _selected! < series.length
          ? _selected!
          : series.length - 1;
      final period = series[index];
      final currency = data.currency;
      String money(int minor, {bool signed = false}) =>
          Money.format(minor, currency, signed: signed);
      final categories =
          period.dimension(Metrics.expenseCategoryPrefix).entries.toList()
            ..sort((a, b) => b.value.compareTo(a.value));
      final merchants =
          period.dimension(Metrics.expenseMerchantPrefix).entries.toList()
            ..sort((a, b) => b.value.compareTo(a.value));
      final rate = period.savingsRate;

      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
        children: [
          Row(
            children: [
              Expanded(
                child: SegmentedButton<ReportRange>(
                  showSelectedIcon: false,
                  segments: [
                    for (final range in ReportRange.values)
                      ButtonSegment(value: range, label: Text(range.label)),
                  ],
                  selected: {data.range},
                  onSelectionChanged: (selection) =>
                      cubit.setRange(selection.first),
                ),
              ),
              if (data.currencies.length > 1) ...[
                const SizedBox(width: 12),
                DropdownButton<String>(
                  value: currency,
                  underline: const SizedBox.shrink(),
                  items: [
                    for (final item in data.currencies)
                      DropdownMenuItem(value: item, child: Text(item)),
                  ],
                  onChanged: (value) =>
                      value == null ? null : cubit.setCurrency(value),
                ),
              ],
            ],
          ),
          const SizedBox(height: 12),
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  periodTitle(period),
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 2),
                AnimatedSwitcher(
                  duration: const Duration(milliseconds: 250),
                  child: Text(
                    money(period.expense),
                    key: ValueKey('${period.period}-${period.expense}'),
                    style: theme.textTheme.headlineMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                Text('spent', style: theme.textTheme.bodySmall),
                const SizedBox(height: 16),
                BarChart(
                  color: scheme.primary,
                  selectedIndex: index,
                  onSelected: (value) => setState(() {
                    _selected = value;
                    _selectedFor = data.range;
                  }),
                  data: [
                    for (final point in series)
                      BarDatum(barLabel(point), point.expense),
                  ],
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: StatTile(
                        label: 'Income',
                        value: money(period.income),
                      ),
                    ),
                    Expanded(
                      child: StatTile(
                        label: 'Kept',
                        value: money(period.netSavings, signed: true),
                        color: Visuals.gain(period.netSavings, scheme),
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
          if (categories.isNotEmpty) ...[
            const SectionHeader('Where it went'),
            AppCard(
              child: Column(
                children: [
                  for (final entry in categories.take(6))
                    _ShareRow(
                      icon: Visuals.category(entry.key).icon,
                      color: Visuals.category(entry.key).color,
                      label: Categories.label(entry.key),
                      amount: money(entry.value),
                      share: period.expense <= 0
                          ? 0
                          : entry.value / period.expense,
                    ),
                ],
              ),
            ),
          ],
          if (merchants.isNotEmpty) ...[
            const SectionHeader('Top merchants'),
            AppCard(
              child: Column(
                children: [
                  for (final entry in merchants.take(5))
                    DetailRow(
                      data.merchantNames[entry.key] ?? entry.key,
                      money(entry.value),
                    ),
                ],
              ),
            ),
          ],
          const SectionHeader('Saving and investing'),
          AppCard(
            child: Row(
              children: [
                Expanded(
                  child: StatTile(
                    label: 'Set aside',
                    value: money(period.savingsContributions),
                  ),
                ),
                Expanded(
                  child: StatTile(
                    label: 'Invested',
                    value: money(
                      period.metric(Metrics.investmentContributionTotal),
                    ),
                  ),
                ),
                Expanded(
                  child: StatTile(
                    label: 'Realised returns',
                    value: money(period.investmentReturns, signed: true),
                    color: Visuals.gain(period.investmentReturns, scheme),
                  ),
                ),
              ],
            ),
          ),
          const SectionHeader('Insights'),
          if (data.insights.isEmpty)
            Text(
              'Insights appear once there are at least two complete months '
              'to compare. Each one shows the calculation behind it.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          for (final insight in data.insights)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: InsightCard(insight: insight),
            ),
        ],
      );
    },
  );
}

class _ShareRow extends StatelessWidget {
  const _ShareRow({
    required this.icon,
    required this.color,
    required this.label,
    required this.amount,
    required this.share,
  });

  final IconData icon;
  final Color color;
  final String label;
  final String amount;
  final double share;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Icon(icon, color: color, size: 22),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(label, style: theme.textTheme.bodyMedium),
                    ),
                    Text(
                      '$amount · ${(share * 100).toStringAsFixed(0)}%',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                AnimatedBar(fraction: share, color: color, height: 6),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A compact insight. Expanding it shows the formula and the numbers that
/// went into it, so the statement can be checked.
class InsightCard extends StatelessWidget {
  const InsightCard({super.key, required this.insight, this.compact = false});

  final Insight insight;
  final bool compact;

  static String _evidenceLabel(String key) {
    final words = key.replaceAllMapped(
      RegExp('[A-Z]'),
      (match) => ' ${match.group(0)!.toLowerCase()}',
    );
    return '${words[0].toUpperCase()}${words.substring(1)}';
  }

  static String _evidenceValue(String key, num value) {
    if (key.toLowerCase().contains('percent') || key.contains('Points')) {
      return '${value.toStringAsFixed(1)}%';
    }
    return NumberFormat.decimalPattern('en_IN').format(value / 100);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final (icon, color) = switch (insight.tone) {
      InsightTone.positive => (
        Icons.trending_up_rounded,
        const Color(0xFF2E7D32),
      ),
      InsightTone.warning => (
        Icons.warning_amber_rounded,
        const Color(0xFFEF6C00),
      ),
      InsightTone.neutral => (Icons.lightbulb_outline_rounded, scheme.primary),
    };
    final header = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        CircleAvatar(
          radius: 18,
          backgroundColor: color.withValues(alpha: 0.14),
          child: Icon(icon, color: color, size: 20),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(insight.title, style: theme.textTheme.titleSmall),
              const SizedBox(height: 2),
              Text(insight.message, style: theme.textTheme.bodyMedium),
            ],
          ),
        ),
      ],
    );
    if (compact) return AppCard(child: header);
    return AppCard(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
      child: Column(
        children: [
          header,
          Theme(
            data: theme.copyWith(dividerColor: Colors.transparent),
            child: ExpansionTile(
              tilePadding: EdgeInsets.zero,
              childrenPadding: const EdgeInsets.only(bottom: 12),
              dense: true,
              title: Text(
                'How this is calculated',
                style: theme.textTheme.labelLarge?.copyWith(
                  color: scheme.primary,
                ),
              ),
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    insight.formula,
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontStyle: FontStyle.italic,
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                for (final entry in insight.evidence.entries)
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          _evidenceLabel(entry.key),
                          style: theme.textTheme.bodySmall,
                        ),
                      ),
                      Text(
                        _evidenceValue(entry.key, entry.value),
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
