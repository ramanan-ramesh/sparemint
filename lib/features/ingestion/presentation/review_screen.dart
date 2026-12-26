import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../app/app_services.dart';
import '../../../core/money.dart';
import '../../../shared/widgets/components.dart';
import '../../../shared/widgets/store_cubit.dart';
import '../../../shared/widgets/visuals.dart';
import '../application/review_service.dart';
import '../domain/categories.dart';
import '../domain/review_models.dart';
import 'review_cubit.dart';
import 'review_mode_picker.dart';

/// The inbox: transactions that have no category yet. Giving one a
/// category counts it; skipping it, or leaving it here, does not. Below it,
/// a short list of what was counted recently.
class ReviewScreen extends StatelessWidget {
  const ReviewScreen({super.key});

  @override
  Widget build(BuildContext context) => LoadView<ReviewCubit, ReviewData>(
    builder: (context, data) {
      final theme = Theme.of(context);
      final inbox = data.inbox;
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.tonalIcon(
                onPressed: () => ReviewActions.pasteMessages(context),
                icon: const Icon(Icons.content_paste_rounded),
                label: const Text('Paste messages'),
              ),
              FilledButton.tonalIcon(
                onPressed: () => ReviewActions.importStatement(context, data),
                icon: const Icon(Icons.table_rows_rounded),
                label: const Text('Import statement'),
              ),
              OutlinedButton.icon(
                onPressed: () => ReviewActions.addExpense(context, data),
                icon: const Icon(Icons.add_rounded),
                label: const Text('Add expense'),
              ),
              if (inbox.pending.isNotEmpty)
                OutlinedButton.icon(
                  onPressed: () => ReviewActions.recheck(context),
                  icon: const Icon(Icons.refresh_rounded),
                  label: const Text('Re-check'),
                ),
            ],
          ),
          if (inbox.pending.isNotEmpty)
            SectionHeader(
              'To categorise (${inbox.pending.length})',
              trailing: TextButton(
                onPressed: () =>
                    ReviewActions.skipAll(context, inbox.pending.length),
                child: const Text('Skip all'),
              ),
            )
          else if (inbox.recent.isEmpty)
            const EmptyState(
              icon: Icons.inbox_rounded,
              title: 'Nothing to categorise',
              message:
                  'Spending without a category waits here. Give it one to '
                  'count it, or skip it.',
            )
          else
            Padding(
              padding: const EdgeInsets.only(top: 20),
              child: Text(
                'Nothing is waiting for a category.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          for (final item in inbox.pending)
            Padding(
              key: ValueKey(item.id),
              padding: const EdgeInsets.only(bottom: 10),
              child: _PendingCard(item: item, data: data),
            ),
          if (inbox.recent.isNotEmpty) ...[
            const SectionHeader('Recently categorised'),
            Text(
              'Tap an entry to change its category or take it out. Older '
              'spending lives on only in your totals.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 8),
            AppCard(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(
                children: [
                  for (final activity in inbox.recent)
                    _RecentTile(activity: activity, recent: inbox.recent),
                ],
              ),
            ),
          ],
        ],
      );
    },
  );
}

class _PendingCard extends StatefulWidget {
  const _PendingCard({required this.item, required this.data});

  final PendingReviewItem item;
  final ReviewData data;

  @override
  State<_PendingCard> createState() => _PendingCardState();
}

class _PendingCardState extends State<_PendingCard> {
  bool _busy = false;
  List<String> _tags = const [];

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    await action();
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final item = widget.item;
    final services = context.read<AppServices>();
    final suggestion = item.suggestedCategoryId;

    return AnimatedOpacity(
      opacity: _busy ? 0.5 : 1,
      duration: const Duration(milliseconds: 200),
      child: AppCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(
                  backgroundColor: scheme.secondaryContainer,
                  child: Icon(
                    Visuals.event(item.suggestedType),
                    color: scheme.onSecondaryContainer,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        ReviewActions.titleOf(item),
                        style: theme.textTheme.titleMedium,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        formatDateTime(item.occurredAt, services.localOffset),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                      Text(
                        item.paymentSource,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                Text(
                  '${item.outflow ? '-' : '+'}'
                  '${Money.format(item.amountMinor, item.currency)}',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: item.outflow ? null : const Color(0xFF2E7D32),
                  ),
                ),
              ],
            ),
            if (item.explanation.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  '${item.explanation}.',
                  style: theme.textTheme.bodySmall,
                ),
              ),
            const SizedBox(height: 10),
            // An amount in another currency or an uncertain interpretation
            // has to be settled in the full form first.
            if (!item.needsSettledAmount && !item.needsInterpretation)
              AbsorbPointer(
                absorbing: _busy,
                child: ReviewModePicker(
                  totalMinor: item.amountMinor,
                  currency: item.currency,
                  title: item.merchantName,
                  suggestion: suggestion,
                  tags: _tags,
                  onTagsChanged: (tags) => setState(() => _tags = tags),
                  tagSuggestions: widget.data.knownTags,
                  onCreate: services.categories.add,
                  onDecided: (choice, tags) => unawaited(
                    _run(
                      () => ReviewActions.resolve(
                        context,
                        item,
                        ReviewDecision(
                          categoryId: choice.categoryId,
                          categorySplits: choice.splits,
                          rememberRule: false,
                          tags: tags,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            Wrap(
              spacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (suggestion != null &&
                    !item.needsSettledAmount &&
                    !item.needsInterpretation)
                  FilledButton.tonal(
                    onPressed: () => _run(
                      () => ReviewActions.resolve(
                        context,
                        item,
                        ReviewDecision(categoryId: suggestion, tags: _tags),
                      ),
                    ),
                    child: Text('Count as ${Categories.label(suggestion)}'),
                  ),
                TextButton(
                  onPressed: () => _run(
                    () => ReviewActions.edit(context, item, widget.data),
                  ),
                  child: Text(
                    item.needsSettledAmount
                        ? 'Enter the amount '
                              '${item.outflow ? 'debited' : 'credited'}'
                        : item.needsInterpretation
                        ? 'Classify'
                        : 'Edit',
                  ),
                ),
                TextButton(
                  onPressed: () =>
                      _run(() => ReviewActions.skip(context, item)),
                  child: const Text('Skip'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _RecentTile extends StatelessWidget {
  const _RecentTile({required this.activity, required this.recent});

  final RecentActivity activity;
  final List<RecentActivity> recent;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final services = context.read<AppServices>();
    final refund = activity.eventType.isRefund;
    final visual = Visuals.category(activity.categoryId);
    return ListTile(
      dense: true,
      leading: Icon(visual.icon, color: visual.color),
      title: Text(activity.title, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        [
          activity.splits.isEmpty
              ? Categories.label(activity.categoryId)
              : activity.splits.keys.map(Categories.label).join(' + '),
          formatDateTime(activity.occurredAt, services.localOffset),
          if (activity.tags.isNotEmpty)
            activity.tags.map((tag) => '#$tag').join(' '),
          if (refund) 'refund',
          if (activity.autoApplied) 'by rule',
        ].join(' · '),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '${refund ? '+' : ''}'
            '${Money.format(activity.amountMinor, activity.currency)}',
            style: theme.textTheme.titleSmall,
          ),
          if (refund)
            IconButton(
              tooltip: 'Link to purchases',
              icon: const Icon(Icons.link_rounded),
              onPressed: () =>
                  ReviewActions.linkRefund(context, activity, recent),
            ),
        ],
      ),
      onTap: () => ReviewActions.recategorize(context, activity),
    );
  }
}
