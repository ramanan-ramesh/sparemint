import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../shared/widgets/store_cubit.dart';
import '../../../shared/widgets/visuals.dart';
import '../domain/analytics_filter.dart';
import '../domain/insight_view.dart';
import 'insight_formats.dart';
import 'insights_cubit.dart';

enum _ViewAction { rename, replace, delete }

/// Asks for the name of a view. [taken] are the names of the other
/// views, in lower case; a name must be given and not be one of them.
class _NameDialog extends StatefulWidget {
  const _NameDialog({
    required this.title,
    required this.taken,
    this.initial = '',
  });

  final String title;
  final Set<String> taken;
  final String initial;

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final _controller = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  String get _name => _controller.text.trim().replaceAll(RegExp(r'\s+'), ' ');

  String? get _error => _name.isEmpty
      ? 'Enter a name'
      : widget.taken.contains(_name.toLowerCase())
      ? 'There is already a view with this name'
      : null;

  void _submit() {
    if (_error == null) Navigator.of(context).pop(_name);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: TextField(
      controller: _controller,
      autofocus: true,
      maxLength: SavedInsightView.maxNameLength,
      textCapitalization: TextCapitalization.sentences,
      decoration: InputDecoration(
        labelText: 'Name of the view',
        errorText: _controller.text.isEmpty ? null : _error,
      ),
      onChanged: (_) => setState(() {}),
      onSubmitted: (_) => _submit(),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: _error == null ? _submit : null,
        child: const Text('Save'),
      ),
    ],
  );
}

Future<String?> _askName(
  BuildContext context, {
  required String title,
  required Iterable<SavedInsightView> others,
  String initial = '',
}) => showDialog<String>(
  context: context,
  builder: (context) => _NameDialog(
    title: title,
    initial: initial,
    taken: {for (final view in others) view.name.toLowerCase()},
  ),
);

String _describe(InsightsView view, DateTime today) {
  final filter = view.filter;
  return [
    view.section.label,
    filter.dateRangeType == DateRangeType.custom
        ? InsightFormats.range(filter.resolveRange(today))
        : filter.dateRangeType.label,
    if (filter.tagIds.isEmpty) filter.transactionScope.label,
  ].join(' · ');
}

/// Saved views in a bottom sheet: save what is shown now, open a saved
/// view, rename it, replace it with what is shown now, or delete it.
Future<void> showSavedViewsSheet(BuildContext context) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      constraints: const BoxConstraints(maxWidth: 560),
      builder: (context) => const _SavedViews(),
    );

class _SavedViews extends StatelessWidget {
  const _SavedViews();

  /// The sheet closes after saving, so that the confirmation shows.
  Future<void> _save(BuildContext context, InsightsData data) async {
    final cubit = context.read<InsightsCubit>();
    final navigator = Navigator.of(context);
    final name = await _askName(
      context,
      title: 'Save this view',
      others: data.savedViews,
    );
    if (name == null || !context.mounted) return;
    final saved = await runAction(
      context,
      () => cubit.saveView(name),
      success: 'Saved $name',
    );
    if (saved) navigator.pop();
  }

  Future<void> _act(
    BuildContext context,
    InsightsData data,
    SavedInsightView saved,
    _ViewAction action,
  ) async {
    final cubit = context.read<InsightsCubit>();
    final navigator = Navigator.of(context);
    switch (action) {
      case _ViewAction.rename:
        final name = await _askName(
          context,
          title: 'Rename view',
          initial: saved.name,
          others: data.savedViews.where((view) => view.id != saved.id),
        );
        if (name == null || !context.mounted) return;
        await runAction(
          context,
          () => cubit.updateSavedView(saved.id, name: name),
        );
      case _ViewAction.replace:
        final updated = await runAction(
          context,
          () => cubit.updateSavedView(saved.id, replace: true),
          success: 'Updated ${saved.name}',
        );
        if (updated) navigator.pop();
      case _ViewAction.delete:
        final confirmed = await confirm(
          context,
          title: 'Delete ${saved.name}?',
          message: 'Only the saved view is deleted. No figures change.',
          action: 'Delete',
        );
        if (!confirmed || !context.mounted) return;
        await runAction(context, () => cubit.deleteSavedView(saved.id));
    }
  }

  @override
  Widget build(BuildContext context) =>
      BlocBuilder<InsightsCubit, LoadState<InsightsData>>(
        builder: (context, state) {
          final theme = Theme.of(context);
          final data = state.data;
          if (data == null) return const SizedBox.shrink();
          final cubit = context.read<InsightsCubit>();
          final active = data.activeView;
          return Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('Saved views', style: theme.textTheme.titleLarge),
                const SizedBox(height: 4),
                Text(
                  'A view keeps the section, the filters, what is selected '
                  'and the chart settings. A rolling range, such as the last '
                  '12 months, moves on with time.',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.icon(
                      onPressed: () => _save(context, data),
                      icon: const Icon(Icons.bookmark_add_outlined),
                      label: const Text('Save current view'),
                    ),
                    if (active != null && active.view != data.view)
                      OutlinedButton.icon(
                        onPressed: () =>
                            _act(context, data, active, _ViewAction.replace),
                        icon: const Icon(Icons.sync),
                        label: Text('Update ${active.name}'),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                if (data.savedViews.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    child: Text(
                      'Nothing saved yet.',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  )
                else
                  Flexible(
                    child: ListView(
                      shrinkWrap: true,
                      children: [
                        for (final saved in data.savedViews)
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: Icon(
                              saved.id == data.activeViewId
                                  ? Icons.bookmark
                                  : Icons.bookmark_border,
                            ),
                            title: Text(
                              saved.name,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: Text(
                              _describe(saved.view, data.allTime.end),
                            ),
                            trailing: PopupMenuButton<_ViewAction>(
                              tooltip: 'More for ${saved.name}',
                              onSelected: (action) =>
                                  _act(context, data, saved, action),
                              itemBuilder: (context) => const [
                                PopupMenuItem(
                                  value: _ViewAction.rename,
                                  child: Text('Rename'),
                                ),
                                PopupMenuItem(
                                  value: _ViewAction.replace,
                                  child: Text('Replace with current view'),
                                ),
                                PopupMenuItem(
                                  value: _ViewAction.delete,
                                  child: Text('Delete'),
                                ),
                              ],
                            ),
                            onTap: () {
                              cubit.applySavedView(saved);
                              Navigator.of(context).pop();
                            },
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          );
        },
      );
}
