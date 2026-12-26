import 'package:flutter/material.dart';

import '../../../core/money.dart';
import '../domain/categories.dart';
import '../domain/review_models.dart';

/// Lets the user pick the purchases a refund gives back. Returns the ids of
/// the chosen purchases, or null when closed without saving. Saving is only
/// possible when the chosen purchases add up to the refund.
Future<Set<String>?> showRefundLinkSheet(
  BuildContext context, {
  required RecentActivity refund,
  required List<RecentActivity> candidates,
}) => showModalBottomSheet<Set<String>>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  showDragHandle: true,
  constraints: const BoxConstraints(maxWidth: 720),
  builder: (context) =>
      _RefundLinkSheet(refund: refund, candidates: candidates),
);

class _RefundLinkSheet extends StatefulWidget {
  const _RefundLinkSheet({required this.refund, required this.candidates});

  final RecentActivity refund;
  final List<RecentActivity> candidates;

  @override
  State<_RefundLinkSheet> createState() => _RefundLinkSheetState();
}

class _RefundLinkSheetState extends State<_RefundLinkSheet> {
  final Set<String> _selected = {};

  int get _total => widget.candidates
      .where((candidate) => _selected.contains(candidate.id))
      .fold(0, (sum, candidate) => sum + candidate.amountMinor);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final refund = widget.refund;
    final matches = _total == refund.amountMinor;
    final muted = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return SafeArea(
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        children: [
          Text('Link refund', style: theme.textTheme.titleLarge),
          const SizedBox(height: 4),
          Text(
            'Tick the purchases that ${refund.title} gave back. They must add '
            'up to ${Money.format(refund.amountMinor, refund.currency)}. The '
            'refund then cancels them out in the same categories.',
            style: muted,
          ),
          const SizedBox(height: 8),
          if (widget.candidates.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Text(
                'No recent purchase in ${refund.currency} to link.',
                style: theme.textTheme.bodyMedium,
              ),
            ),
          for (final candidate in widget.candidates)
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: _selected.contains(candidate.id),
              title: Text(candidate.title, overflow: TextOverflow.ellipsis),
              subtitle: Text(
                candidate.splits.isEmpty
                    ? Categories.label(candidate.categoryId)
                    : candidate.splits.keys.map(Categories.label).join(' + '),
              ),
              secondary: Text(
                Money.format(candidate.amountMinor, candidate.currency),
                style: theme.textTheme.titleSmall,
              ),
              onChanged: (checked) => setState(() {
                if (checked ?? false) {
                  _selected.add(candidate.id);
                } else {
                  _selected.remove(candidate.id);
                }
              }),
            ),
          const SizedBox(height: 8),
          Text(
            'Selected ${Money.format(_total, refund.currency)} of '
            '${Money.format(refund.amountMinor, refund.currency)}',
            style: muted?.copyWith(
              color: matches
                  ? theme.colorScheme.primary
                  : theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 8),
          FilledButton(
            onPressed: matches
                ? () => Navigator.of(context).pop({..._selected})
                : null,
            child: const Text('Link'),
          ),
        ],
      ),
    );
  }
}
