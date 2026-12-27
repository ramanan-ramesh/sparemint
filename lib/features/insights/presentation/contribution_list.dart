import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';

import '../../../app/app_services.dart';

import '../../../core/money.dart';
import '../../../shared/widgets/visuals.dart';
import '../../ingestion/domain/categories.dart';
import '../../ingestion/domain/review_models.dart';
import '../../ingestion/presentation/review_cubit.dart';
import '../domain/analytics_filter.dart';
import '../domain/analytics_models.dart';
import 'insight_formats.dart';
import 'insights_widgets.dart';

enum _Order {
  newest('Newest first'),
  oldest('Oldest first'),
  highest('Highest amount'),
  lowest('Lowest amount');

  const _Order(this.label);

  final String label;
}

/// The counted expenses and refunds behind a figure: date, payee, category,
/// tags, account and amount, never a message. They can be searched by
/// payee, limited to an account or to dates, and sorted. Tapping one opens
/// the same form Review uses to change a category or tags or to take the
/// expense out, so there is one place where corrections are made.
class ContributionList extends StatefulWidget {
  const ContributionList({
    super.key,
    required this.slices,
    required this.currency,
    required this.merchantNames,
    required this.instruments,
    this.period,
    this.periodLabel,
    this.onClearPeriod,
    this.categoryId,
    this.onClearCategory,
  });

  final List<ContributionSlice> slices;
  final String currency;
  final Map<String, String> merchantNames;
  final Map<String, String> instruments;

  /// An interval chosen in a chart; only its contributions are listed.
  final DateRange? period;
  final String? periodLabel;
  final VoidCallback? onClearPeriod;

  /// A category chosen in a chart; only its contributions are listed.
  final String? categoryId;
  final VoidCallback? onClearCategory;

  @override
  State<ContributionList> createState() => _ContributionListState();
}

class _ContributionListState extends State<ContributionList> {
  static const int _page = 25;

  String _query = '';
  String? _instrumentId;
  DateRange? _dates;
  _Order _order = _Order.newest;
  int _shown = _page;

  String _title(SpendingContribution contribution) =>
      widget.merchantNames[contribution.merchantId] ??
      contribution.eventType.label;

  List<ContributionSlice> get _visible {
    final query = _query.trim().toLowerCase();
    final period = widget.period;
    final dates = _dates;
    final visible = [
      for (final slice in widget.slices)
        if ((period == null || period.contains(slice.contribution.day)) &&
            (dates == null || dates.contains(slice.contribution.day)) &&
            (widget.categoryId == null ||
                slice.parts.containsKey(widget.categoryId)) &&
            (_instrumentId == null ||
                slice.contribution.accountId == _instrumentId ||
                slice.contribution.creditCardId == _instrumentId) &&
            (query.isEmpty ||
                _title(slice.contribution).toLowerCase().contains(query)))
          slice,
    ];
    int byTime(ContributionSlice a, ContributionSlice b) =>
        a.contribution.occurredAt.compareTo(b.contribution.occurredAt);
    switch (_order) {
      case _Order.newest:
        visible.sort((a, b) => byTime(b, a));
      case _Order.oldest:
        visible.sort(byTime);
      case _Order.highest:
        visible.sort((a, b) => b.amount.compareTo(a.amount));
      case _Order.lowest:
        visible.sort((a, b) => a.amount.compareTo(b.amount));
    }
    return visible;
  }

  Future<void> _pickDates() async {
    final days = [for (final slice in widget.slices) slice.contribution.day]
      ..sort();
    if (days.isEmpty) return;
    final current = _dates;
    final picked = await showDateRangePicker(
      context: context,
      firstDate: days.first,
      lastDate: days.last,
      // The list may have changed since the dates were chosen.
      initialDateRange:
          current == null ||
              current.start.isBefore(days.first) ||
              current.end.isAfter(days.last)
          ? null
          : DateTimeRange(start: current.start, end: current.end),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _dates = DateRange(picked.start, picked.end);
      _shown = _page;
    });
  }

  RecentActivity _activityOf(SpendingContribution contribution) =>
      RecentActivity(
        id: contribution.id,
        title: _title(contribution),
        amountMinor: contribution.amountMinor,
        currency: contribution.currency,
        occurredAt: contribution.occurredAt,
        eventType: contribution.eventType,
        processedAt: contribution.occurredAt,
        categoryId: contribution.categoryId,
        splits: contribution.categorySplits,
        tags: contribution.tags,
      );

  String _categories(ContributionSlice slice) =>
      slice.parts.keys.map(Categories.label).join(' + ');

  String? _instrument(SpendingContribution contribution) =>
      widget.instruments[contribution.creditCardId ?? contribution.accountId];

  String _amount(ContributionSlice slice) =>
      '${slice.isRefund ? '+' : ''}'
      '${Money.format(slice.magnitude, widget.currency)}';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final used = {
      for (final slice in widget.slices)
        ?(slice.contribution.creditCardId ?? slice.contribution.accountId),
    }.where(widget.instruments.containsKey).toList();
    final visible = _visible;
    final shown = visible.take(_shown).toList();

    return LayoutBuilder(
      builder: (context, constraints) {
        final table = constraints.maxWidth >= 640;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SizedBox(
                  width: table ? 240 : constraints.maxWidth,
                  child: TextField(
                    onChanged: (value) => setState(() {
                      _query = value;
                      _shown = _page;
                    }),
                    decoration: const InputDecoration(
                      isDense: true,
                      hintText: 'Search payee',
                      prefixIcon: Icon(Icons.search),
                    ),
                  ),
                ),
                if (used.isNotEmpty)
                  PopupMenuButton<String>(
                    tooltip: 'Filter by account or card',
                    onSelected: (id) => setState(() {
                      _instrumentId = id.isEmpty ? null : id;
                      _shown = _page;
                    }),
                    itemBuilder: (context) => [
                      const PopupMenuItem(
                        value: '',
                        child: Text('All accounts'),
                      ),
                      for (final id in used)
                        PopupMenuItem(
                          value: id,
                          child: Text(widget.instruments[id]!),
                        ),
                    ],
                    child: Chip(
                      avatar: const Icon(Icons.account_balance_wallet_outlined),
                      label: Text(
                        widget.instruments[_instrumentId] ?? 'All accounts',
                      ),
                    ),
                  ),
                if (_dates == null)
                  ActionChip(
                    avatar: const Icon(Icons.date_range_outlined),
                    label: const Text('Dates'),
                    onPressed: _pickDates,
                  )
                else
                  InputChip(
                    avatar: const Icon(Icons.date_range_outlined),
                    label: Text(InsightFormats.range(_dates!)),
                    onPressed: _pickDates,
                    deleteButtonTooltipMessage: 'Remove the date filter',
                    onDeleted: () => setState(() => _dates = null),
                  ),
                if (widget.period != null)
                  InputChip(
                    avatar: const Icon(Icons.bar_chart),
                    label: Text(
                      widget.periodLabel ??
                          InsightFormats.range(widget.period!),
                    ),
                    deleteButtonTooltipMessage: 'Show every interval',
                    onDeleted: widget.onClearPeriod,
                  ),
                if (widget.categoryId != null)
                  InputChip(
                    avatar: Icon(Visuals.category(widget.categoryId).icon),
                    label: Text(Categories.label(widget.categoryId)),
                    deleteButtonTooltipMessage: 'Show every category',
                    onDeleted: widget.onClearCategory,
                  ),
                PopupMenuButton<_Order>(
                  tooltip: 'Sort',
                  initialValue: _order,
                  onSelected: (order) => setState(() => _order = order),
                  itemBuilder: (context) => [
                    for (final order in _Order.values)
                      PopupMenuItem(value: order, child: Text(order.label)),
                  ],
                  child: Chip(
                    avatar: const Icon(Icons.sort),
                    label: Text(_order.label),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (visible.isEmpty)
              const PanelEmpty(
                'No transactions match.',
                icon: Icons.receipt_long_outlined,
              )
            else ...[
              if (table) _TableHeader(style: theme.textTheme.labelMedium!),
              for (final slice in shown)
                table ? _tableRow(context, slice) : _tile(context, slice),
              const SizedBox(height: 4),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      shown.length == visible.length
                          ? InsightFormats.transactions(visible.length)
                          : 'Showing ${shown.length} of ${visible.length}',
                      style: theme.textTheme.bodySmall?.copyWith(color: muted),
                    ),
                  ),
                  if (shown.length < visible.length)
                    TextButton(
                      onPressed: () => setState(() => _shown += _page),
                      child: const Text('Show more'),
                    ),
                ],
              ),
            ],
          ],
        );
      },
    );
  }

  /// Opens the form of Review for [slice]. An expense that Review still
  /// lists is opened as that entry, so that what is remembered for its payee
  /// is shown and kept.
  Future<void> _open(BuildContext context, ContributionSlice slice) async {
    final contribution = slice.contribution;
    final inbox = await context.read<AppServices>().review.inbox();
    if (!context.mounted) return;
    await ReviewActions.recategorize(
      context,
      inbox.recent
              .where((activity) => activity.id == contribution.id)
              .firstOrNull ??
          _activityOf(contribution),
    );
  }

  Widget _tile(BuildContext context, ContributionSlice slice) {
    final contribution = slice.contribution;
    final visual = Visuals.category(slice.parts.keys.first);
    return ListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      leading: Icon(visual.icon, color: visual.color),
      title: Text(_title(contribution), overflow: TextOverflow.ellipsis),
      subtitle: Text(
        [
          _categories(slice),
          DateFormat.yMMMd().format(contribution.day),
          if (contribution.tags.isNotEmpty)
            contribution.tags.map((tag) => '#$tag').join(' '),
          ?_instrument(contribution),
          if (slice.isRefund) 'refund',
          if (slice.isPartial)
            'part of ${Money.format(contribution.amountMinor, widget.currency)}',
        ].join(' · '),
      ),
      trailing: Text(
        _amount(slice),
        style: Theme.of(context).textTheme.titleSmall,
      ),
      onTap: () => _open(context, slice),
    );
  }

  Widget _tableRow(BuildContext context, ContributionSlice slice) {
    final theme = Theme.of(context);
    final contribution = slice.contribution;
    final visual = Visuals.category(slice.parts.keys.first);
    Widget cell(String text, int flex, {TextAlign? align, TextStyle? style}) =>
        Expanded(
          flex: flex,
          child: Padding(
            padding: EdgeInsets.only(right: align == null ? 12 : 0),
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: align,
              style: style ?? theme.textTheme.bodyMedium,
            ),
          ),
        );
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: () => _open(context, slice),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
        child: Row(
          children: [
            cell(DateFormat.yMMMd().format(contribution.day), 4),
            cell(_title(contribution), 5),
            Expanded(
              flex: 5,
              child: Row(
                children: [
                  Icon(visual.icon, color: visual.color, size: 18),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      _categories(slice),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 12),
                ],
              ),
            ),
            cell(contribution.tags.join(', '), 4),
            cell(_instrument(contribution) ?? '', 4),
            cell(
              '${_amount(slice)}${slice.isRefund ? ' refund' : ''}',
              3,
              align: TextAlign.end,
              style: theme.textTheme.titleSmall,
            ),
          ],
        ),
      ),
    );
  }
}

class _TableHeader extends StatelessWidget {
  const _TableHeader({required this.style});

  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    final muted = style.copyWith(
      color: Theme.of(context).colorScheme.onSurfaceVariant,
    );
    Widget cell(String text, int flex, {TextAlign? align}) => Expanded(
      flex: flex,
      child: Text(text, style: muted, textAlign: align, maxLines: 1),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
      child: Row(
        children: [
          cell('Date', 4),
          cell('Payee', 5),
          cell('Category', 5),
          cell('Tags', 4),
          cell('Paid with', 4),
          cell('Amount', 3, align: TextAlign.end),
        ],
      ),
    );
  }
}
