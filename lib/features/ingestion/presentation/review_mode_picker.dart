import 'package:flutter/material.dart';

import '../domain/categories.dart';
import 'category_picker.dart';
import 'tags_field.dart';

enum _Mode {
  tagged(
    Icons.sell_outlined,
    'Tag along with a category',
    'A main category plus tags, such as Europe',
  ),
  single(
    Icons.category_outlined,
    'Choose one category',
    'Pick a category and count it right away',
  ),
  split(
    Icons.call_split_rounded,
    'Split across categories',
    'Divide the amount, and tag the whole transaction',
  );

  const _Mode(this.icon, this.title, this.subtitle);

  final IconData icon;
  final String title;
  final String subtitle;
}

/// The three ways to answer a waiting expense, as tiles that open one at a
/// time and close again when tapped. Choosing counts the expense, so the
/// caller gets the answer through [onDecided].
class ReviewModePicker extends StatefulWidget {
  const ReviewModePicker({
    super.key,
    required this.totalMinor,
    required this.currency,
    required this.tags,
    required this.onTagsChanged,
    required this.onDecided,
    this.title,
    this.suggestion,
    this.tagSuggestions = const [],
    this.onCreate,
  });

  final int totalMinor;
  final String currency;
  final String? title;

  /// Category offered by a rule, shown ready in "Choose one category".
  final String? suggestion;
  final List<String> tags;
  final ValueChanged<List<String>> onTagsChanged;
  final List<String> tagSuggestions;
  final CategoryCreator? onCreate;
  final void Function(CategoryChoice choice, List<String> tags) onDecided;

  @override
  State<ReviewModePicker> createState() => _ReviewModePickerState();
}

class _ReviewModePickerState extends State<ReviewModePicker> {
  _Mode? _open = _Mode.single;
  String? _mainCategory;

  void _toggle(_Mode mode) =>
      setState(() => _open = _open == mode ? null : mode);

  List<String> get _suggestions => [
    ...widget.tagSuggestions,
    for (final category in Categories.all) category.label,
  ];

  Future<void> _openSplit() async {
    final splits = await showCategorySplitSheet(
      context,
      totalMinor: widget.totalMinor,
      currency: widget.currency,
      title: widget.title,
      onCreate: widget.onCreate,
      tags: widget.tags,
      onTagsChanged: widget.onTagsChanged,
      tagSuggestions: _suggestions,
    );
    if (splits != null) {
      widget.onDecided(CategoryChoice(splits: splits), widget.tags);
    }
  }

  Widget _body(_Mode mode) {
    switch (mode) {
      case _Mode.tagged:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TagsField(
              value: widget.tags,
              onChanged: widget.onTagsChanged,
              label: 'Tags',
              helper:
                  'Add labels like Travel or Europe, then pick the main '
                  'category below.',
              suggestions: _suggestions,
            ),
            const SizedBox(height: 12),
            CategorySearchField(
              label: 'Main category',
              value: _mainCategory ?? widget.suggestion,
              required: true,
              onCreate: widget.onCreate,
              onChanged: (id) => setState(() => _mainCategory = id),
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(48),
              ),
              icon: const Icon(Icons.check_rounded),
              label: Text(
                widget.tags.isEmpty
                    ? 'Count'
                    : 'Count with ${widget.tags.length} '
                          '${widget.tags.length == 1 ? 'tag' : 'tags'}',
              ),
              onPressed: (_mainCategory ?? widget.suggestion) == null
                  ? null
                  : () => widget.onDecided(
                      CategoryChoice(
                        categoryId: _mainCategory ?? widget.suggestion,
                      ),
                      widget.tags,
                    ),
            ),
          ],
        );
      case _Mode.single:
        return CategorySearchField(
          label: 'Category',
          value: widget.suggestion,
          required: true,
          onCreate: widget.onCreate,
          emptyHint: 'Search or choose a category',
          onChanged: (id) {
            if (id != null) {
              widget.onDecided(CategoryChoice(categoryId: id), const []);
            }
          },
        );
      case _Mode.split:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Divide the amount between two or more categories. You can tag '
              'the whole transaction in the same step.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 10),
            FilledButton.tonalIcon(
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(48),
              ),
              icon: const Icon(Icons.call_split_rounded),
              label: const Text('Set up the split'),
              onPressed: _openSplit,
            ),
          ],
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final mode in _Mode.values)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              decoration: BoxDecoration(
                color: _open == mode
                    ? scheme.primaryContainer.withValues(alpha: 0.3)
                    : scheme.surface,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: _open == mode ? scheme.primary : scheme.outlineVariant,
                  width: _open == mode ? 2 : 1,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Semantics(
                    button: true,
                    expanded: _open == mode,
                    label: '${mode.title}. ${mode.subtitle}',
                    excludeSemantics: true,
                    onTap: () => _toggle(mode),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(16),
                      onTap: () => _toggle(mode),
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Row(
                          children: [
                            CircleAvatar(
                              radius: 18,
                              backgroundColor: _open == mode
                                  ? scheme.primary
                                  : scheme.secondaryContainer,
                              child: Icon(
                                mode.icon,
                                size: 20,
                                color: _open == mode
                                    ? scheme.onPrimary
                                    : scheme.onSecondaryContainer,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    mode.title,
                                    style: theme.textTheme.titleSmall,
                                  ),
                                  Text(
                                    mode.subtitle,
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: scheme.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Icon(
                              _open == mode
                                  ? Icons.expand_less_rounded
                                  : Icons.expand_more_rounded,
                              semanticLabel: _open == mode
                                  ? 'Collapse'
                                  : 'Expand',
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  AnimatedSize(
                    duration: const Duration(milliseconds: 220),
                    curve: Curves.easeOutCubic,
                    alignment: Alignment.topCenter,
                    child: _open == mode
                        ? Padding(
                            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                            child: _body(mode),
                          )
                        : const SizedBox(width: double.infinity),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
