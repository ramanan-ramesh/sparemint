import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../app/app_services.dart';
import '../../../core/money.dart';
import '../../../shared/widgets/components.dart';
import '../../../shared/widgets/store_cubit.dart';
import '../../../shared/widgets/visuals.dart';
import '../../events/domain/financial_event_type.dart';
import '../application/ingestion_pipeline.dart';
import '../application/review_service.dart';
import '../domain/categories.dart';
import '../domain/review_models.dart';
import 'review_cubit.dart';

/// The review inbox. It shows what needs a decision, not a history: an
/// item disappears as soon as it is reviewed and its effects are applied.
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
                onPressed: () => ReviewActions.addManually(context, data),
                icon: const Icon(Icons.edit_rounded),
                label: const Text('Add manually'),
              ),
            ],
          ),
          if (inbox.openCount == 0)
            const EmptyState(
              icon: Icons.inbox_rounded,
              title: 'All caught up',
              message:
                  'New events, uncategorised spending, unclear transfers and '
                  'possible card payments will wait here for you.',
            ),
          if (inbox.pending.isNotEmpty)
            SectionHeader('To review (${inbox.pending.length})'),
          for (final item in inbox.pending)
            Padding(
              key: ValueKey(item.id),
              padding: const EdgeInsets.only(bottom: 10),
              child: _PendingCard(item: item, data: data),
            ),
          if (inbox.failures.isNotEmpty)
            SectionHeader('Could not be read (${inbox.failures.length})'),
          for (final failure in inbox.failures)
            Padding(
              key: ValueKey(failure.id),
              padding: const EdgeInsets.only(bottom: 10),
              child: _FailureCard(failure: failure),
            ),
          if (inbox.recent.isNotEmpty) ...[
            const SectionHeader('Recently processed'),
            Text(
              'A short convenience list on this device. Tap an entry to fix '
              'its category. Older events live on only in your totals.',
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
                    _RecentTile(activity: activity),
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
    final quick = ReviewActions.quickActions(item, widget.data);
    final needsCategory =
        item.suggestedType.usesCategory && item.suggestedCategoryId == null;
    final categories = [...Categories.all]
      ..sort((a, b) {
        if (a.id == item.suggestedCategoryId) return -1;
        if (b.id == item.suggestedCategoryId) return 1;
        return 0;
      });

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
                        item.merchantName ??
                            ReviewActions.typeLabel(item.suggestedType),
                        style: theme.textTheme.titleMedium,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        '${formatDay(item.occurredAt, services.localOffset)} · '
                        '${item.paymentSource}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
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
            const SizedBox(height: 10),
            Row(
              children: [
                StatusChip(item.reason.label, scheme.tertiary),
                const SizedBox(width: 8),
                Text(
                  '${(item.confidence * 100).round()}% sure · '
                  'via ${item.sourceReference}',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
            if (item.explanation.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  '${item.explanation}.',
                  style: theme.textTheme.bodySmall,
                ),
              ),
            const SizedBox(height: 10),
            if (needsCategory)
              SizedBox(
                height: 40,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: categories.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 6),
                  itemBuilder: (context, index) {
                    final category = categories[index];
                    final visual = Visuals.category(category.id);
                    return ActionChip(
                      avatar: Icon(visual.icon, size: 18, color: visual.color),
                      label: Text(category.label),
                      onPressed: () => _run(
                        () => ReviewActions.resolve(
                          context,
                          item,
                          ReviewDecision(
                            eventType: item.suggestedType,
                            categoryId: category.id,
                            rememberRule: item.merchantKey != null,
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            Wrap(
              spacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                for (final action in quick)
                  FilledButton.tonal(
                    onPressed: () => _run(
                      () =>
                          ReviewActions.resolve(context, item, action.decision),
                    ),
                    child: Text(action.label),
                  ),
                TextButton(
                  onPressed: () => _run(
                    () => ReviewActions.classify(context, item, widget.data),
                  ),
                  child: Text(
                    quick.isEmpty && !needsCategory
                        ? 'Classify'
                        : 'Something else',
                  ),
                ),
                TextButton(
                  onPressed: () => _run(() async {
                    final ignore = await confirm(
                      context,
                      title: 'Not a financial event of yours?',
                      message:
                          'It is ignored and will not be imported again. '
                          'Balances and totals stay unchanged.',
                      action: 'Ignore',
                    );
                    if (ignore) await services.review.dismiss(item.id);
                  }),
                  child: const Text('Ignore'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _FailureCard extends StatelessWidget {
  const _FailureCard({required this.failure});

  final ProcessingFailure failure;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final services = context.read<AppServices>();
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.error_outline, color: theme.colorScheme.error),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      failure.reasonLabel,
                      style: theme.textTheme.titleSmall,
                    ),
                    Text(
                      '${formatDate(failure.receivedAtUtc, services.localOffset)} · '
                      '${failure.sourceId} · tried ${failure.attempts}×',
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            'Only a reference to the message was kept, not its text.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                onPressed: () => runAction(
                  context,
                  () => services.review.markUnsupported(failure.id),
                  success: 'Marked as an unsupported format',
                ),
                child: const Text('Unsupported format'),
              ),
              const SizedBox(width: 8),
              FilledButton.tonal(
                onPressed: () async {
                  final messenger = ScaffoldMessenger.of(context);
                  final outcome = await services.review.retryFailure(
                    failure.id,
                  );
                  messenger.showSnackBar(
                    SnackBar(
                      content: Text(switch (outcome) {
                        null =>
                          'The message is no longer available. Import it '
                              'again to retry.',
                        IngestionOutcome.failed => 'Still unreadable.',
                        _ => 'Processed.',
                      }),
                    ),
                  );
                },
                child: const Text('Retry'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _RecentTile extends StatelessWidget {
  const _RecentTile({required this.activity});

  final RecentActivity activity;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final services = context.read<AppServices>();
    final type = activity.eventType;
    final visual = Visuals.category(activity.categoryId);
    return ListTile(
      dense: true,
      leading: Icon(
        type.usesCategory ? visual.icon : Visuals.event(type),
        color: type.usesCategory ? visual.color : null,
      ),
      title: Text(
        type.usesCategory ? activity.title : ReviewActions.typeLabel(type),
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(
        [
          if (type.usesCategory) Categories.label(activity.categoryId),
          formatDay(activity.occurredAt, services.localOffset),
          if (activity.autoApplied) 'by rule',
        ].join(' · '),
      ),
      trailing: Text(
        Money.format(activity.amountMinor, activity.currency),
        style: theme.textTheme.titleSmall,
      ),
      onTap: type.usesCategory
          ? () => ReviewActions.recategorize(context, activity)
          : type == FinancialEventType.cashWithdrawal
          ? () async {
              final spent = await confirm(
                context,
                title: 'Was this cash spent?',
                message:
                    'A withdrawal only moves money from the bank to cash. '
                    'Counting it as spending adds '
                    '${Money.format(activity.amountMinor, activity.currency)} '
                    'to "Cash spending" and takes it out of your cash wallet.',
                action: 'Count as spending',
              );
              if (!spent || !context.mounted) return;
              await runAction(
                context,
                () =>
                    services.review.countCashWithdrawalAsSpending(activity.id),
                success: 'Counted as cash spending',
              );
            }
          : null,
    );
  }
}
