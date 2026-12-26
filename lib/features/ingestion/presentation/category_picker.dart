import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';

import '../../../core/money.dart';
import '../../../shared/widgets/visuals.dart';
import '../domain/categories.dart';
import 'tags_field.dart';

/// Creates a category from a name typed into the search field.
typedef CategoryCreator = Future<SpendingCategory> Function(String name);

/// The category answer of a review: one category, or an amount per category.
class CategoryChoice {
  const CategoryChoice({this.categoryId, this.splits = const {}});

  final String? categoryId;

  /// Amount per category when split; empty for a single category.
  final Map<String, int> splits;

  bool get isSplit => splits.isNotEmpty;
}

/// Widest a sheet grows on tablets, desktops and the web.
const double sheetMaxWidth = 720;

/// The icon of a category on its colour.
class CategoryBadge extends StatelessWidget {
  const CategoryBadge({super.key, required this.categoryId, this.size = 40});

  final String? categoryId;
  final double size;

  @override
  Widget build(BuildContext context) {
    final visual = Visuals.category(categoryId);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: visual.color.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(size * 0.32),
      ),
      child: Icon(visual.icon, color: visual.color, size: size * 0.55),
    );
  }
}

sealed class _Entry {
  const _Entry();
}

class _CategoryEntry extends _Entry {
  const _CategoryEntry(this.category);

  final SpendingCategory category;
}

class _CreateEntry extends _Entry {
  const _CreateEntry(this.name);

  final String name;
}

/// A searchable category drop-down. Typing filters by name; a name that
/// matches no category offers to create it.
class CategorySearchField extends StatefulWidget {
  const CategorySearchField({
    super.key,
    required this.value,
    required this.onChanged,
    this.onCreate,
    this.label = 'Category',
    this.required = false,
    this.exclude = const {},
    this.emptyHint = 'Search or choose a category',
  });

  final String? value;
  final ValueChanged<String?> onChanged;
  final CategoryCreator? onCreate;
  final String label;

  /// When false the field may be cleared, which leaves the expense
  /// unclassified.
  final bool required;

  /// Categories that may not be chosen here, such as those already used by
  /// other parts of a split.
  final Set<String> exclude;
  final String emptyHint;

  @override
  State<CategorySearchField> createState() => _CategorySearchFieldState();
}

class _CategorySearchFieldState extends State<CategorySearchField> {
  late final TextEditingController _controller = TextEditingController(
    text: _labelOf(widget.value),
  );
  final FocusNode _focus = FocusNode();
  bool _creating = false;

  /// The category picked from the list, until the parent hands it back as
  /// the value. Losing focus in between must not restore the previous one.
  String? _chosen;

  static String _labelOf(String? id) => id == null ? '' : Categories.label(id);

  @override
  void initState() {
    super.initState();
    _focus.addListener(_focusChanged);
  }

  @override
  void didUpdateWidget(CategorySearchField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.value == widget.value) return;
    _chosen = null;
    if (_focus.hasFocus || _controller.text == _labelOf(widget.value)) return;
    // The field may sit in a form, which must not be told about a change
    // while it is being built.
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_focus.hasFocus) {
        _controller.text = _labelOf(widget.value);
      }
    });
  }

  @override
  void dispose() {
    _focus
      ..removeListener(_focusChanged)
      ..dispose();
    _controller.dispose();
    super.dispose();
  }

  void _focusChanged() {
    if (_focus.hasFocus) {
      _chosen = null;
      _controller.selection = TextSelection(
        baseOffset: 0,
        extentOffset: _controller.text.length,
      );
    } else if (!_creating) {
      // Leaving the field without choosing keeps the previous answer, or
      // clears it when the text was deleted.
      if (_controller.text.trim().isEmpty && !widget.required) {
        if (widget.value != null) widget.onChanged(null);
      } else {
        _controller.text = _labelOf(_chosen ?? widget.value);
      }
    }
    setState(() {});
  }

  Iterable<_Entry> _options(TextEditingValue editing) {
    var query = editing.text.trim().toLowerCase();
    // The selected label is shown in the field; it is not a search.
    if (query == _labelOf(widget.value).toLowerCase()) query = '';
    final available = Categories.all.where(
      (c) => !widget.exclude.contains(c.id) || c.id == widget.value,
    );
    if (query.isEmpty) return available.map(_CategoryEntry.new);
    final starts = <SpendingCategory>[];
    final contains = <SpendingCategory>[];
    for (final category in available) {
      final label = category.label.toLowerCase();
      if (label.startsWith(query) ||
          label.split(RegExp(r'[\s&]+')).any((w) => w.startsWith(query))) {
        starts.add(category);
      } else if (label.contains(query)) {
        contains.add(category);
      }
    }
    final exact = Categories.all.any((c) => c.label.toLowerCase() == query);
    return [
      for (final category in [...starts, ...contains]) _CategoryEntry(category),
      if (!exact && widget.onCreate != null)
        _CreateEntry(editing.text.trim().replaceAll(RegExp(r'\s+'), ' ')),
    ];
  }

  Future<void> _select(_Entry entry) async {
    switch (entry) {
      case _CategoryEntry(:final category):
        _controller.text = category.label;
        _chosen = category.id;
        widget.onChanged(category.id);
        _focus.unfocus();
      case _CreateEntry(:final name):
        final messenger = ScaffoldMessenger.maybeOf(context);
        setState(() => _creating = true);
        try {
          final created = await widget.onCreate!(name);
          if (!mounted) return;
          _controller.text = created.label;
          _chosen = created.id;
          widget.onChanged(created.id);
          messenger?.showSnackBar(
            SnackBar(content: Text('Added category "${created.label}"')),
          );
        } on Object catch (error) {
          messenger?.showSnackBar(SnackBar(content: Text('$error')));
        } finally {
          if (mounted) {
            setState(() => _creating = false);
            _focus.unfocus();
          }
        }
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return RawAutocomplete<_Entry>(
      textEditingController: _controller,
      focusNode: _focus,
      optionsViewOpenDirection: OptionsViewOpenDirection.mostSpace,
      displayStringForOption: (entry) => switch (entry) {
        _CategoryEntry(:final category) => category.label,
        _CreateEntry(:final name) => name,
      },
      optionsBuilder: _options,
      onSelected: _select,
      fieldViewBuilder: (context, controller, focus, onSubmitted) {
        final open = focus.hasFocus;
        return TextFormField(
          controller: controller,
          focusNode: focus,
          textCapitalization: TextCapitalization.sentences,
          style: Theme.of(context).textTheme.titleMedium,
          onFieldSubmitted: (_) => onSubmitted(),
          validator: (_) => widget.required && widget.value == null
              ? 'Choose a category'
              : null,
          decoration: InputDecoration(
            labelText: widget.label,
            hintText: widget.emptyHint,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 12,
              vertical: 20,
            ),
            prefixIcon: Padding(
              padding: const EdgeInsets.only(left: 10, right: 8),
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 250),
                transitionBuilder: (child, animation) => ScaleTransition(
                  scale: CurvedAnimation(
                    parent: animation,
                    curve: Curves.easeOutBack,
                  ),
                  child: FadeTransition(opacity: animation, child: child),
                ),
                child: _creating
                    ? const SizedBox(
                        key: ValueKey('busy'),
                        width: 36,
                        height: 36,
                        child: Padding(
                          padding: EdgeInsets.all(8),
                          child: CircularProgressIndicator(strokeWidth: 2.5),
                        ),
                      )
                    : open || widget.value == null
                    ? SizedBox(
                        key: const ValueKey('search'),
                        width: 36,
                        height: 36,
                        child: Icon(
                          Icons.search_rounded,
                          color: scheme.primary,
                        ),
                      )
                    : CategoryBadge(
                        key: ValueKey(widget.value),
                        categoryId: widget.value,
                        size: 36,
                      ),
              ),
            ),
            prefixIconConstraints: const BoxConstraints(minHeight: 56),
            suffixIcon: !open && widget.value != null && !widget.required
                ? IconButton(
                    tooltip: 'Clear category',
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () {
                      controller.clear();
                      widget.onChanged(null);
                    },
                  )
                : AnimatedRotation(
                    turns: open ? 0.5 : 0,
                    duration: const Duration(milliseconds: 220),
                    child: IconButton(
                      tooltip: open ? 'Close list' : 'Show categories',
                      icon: const Icon(Icons.keyboard_arrow_down_rounded),
                      onPressed: () =>
                          open ? focus.unfocus() : focus.requestFocus(),
                    ),
                  ),
          ),
        );
      },
      optionsViewBuilder: (context, onSelected, options) => _OptionsPanel(
        options: options.toList(),
        selectedId: widget.value,
        query: _controller.text.trim(),
        onSelected: onSelected,
      ),
    );
  }
}

class _OptionsPanel extends StatelessWidget {
  const _OptionsPanel({
    required this.options,
    required this.selectedId,
    required this.query,
    required this.onSelected,
  });

  final List<_Entry> options;
  final String? selectedId;
  final String query;
  final AutocompleteOnSelected<_Entry> onSelected;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      builder: (context, t, child) => Opacity(
        opacity: t,
        child: Transform.scale(
          scale: 0.96 + 0.04 * t,
          alignment: Alignment.topCenter,
          child: child,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Material(
          elevation: 8,
          shadowColor: scheme.shadow.withValues(alpha: 0.3),
          color: scheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(20),
          clipBehavior: Clip.antiAlias,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 360),
            child: ListView.builder(
              padding: const EdgeInsets.all(6),
              shrinkWrap: true,
              itemCount: options.length,
              itemBuilder: (context, index) => _OptionTile(
                entry: options[index],
                index: index,
                selected: switch (options[index]) {
                  _CategoryEntry(:final category) => category.id == selectedId,
                  _CreateEntry() => false,
                },
                query: query,
                onTap: () => onSelected(options[index]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _OptionTile extends StatelessWidget {
  const _OptionTile({
    required this.entry,
    required this.index,
    required this.selected,
    required this.query,
    required this.onTap,
  });

  final _Entry entry;
  final int index;
  final bool selected;
  final String query;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final highlighted = AutocompleteHighlightedOption.of(context) == index;
    if (highlighted) {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (context.mounted) {
          unawaited(Scrollable.ensureVisible(context, alignment: 0.5));
        }
      });
    }
    final (Widget leading, Widget title, String? subtitle) = switch (entry) {
      _CategoryEntry(:final category) => (
        CategoryBadge(categoryId: category.id),
        _Highlighted(text: category.label, query: query),
        category.custom ? 'Your category' : null,
      ),
      _CreateEntry(:final name) => (
        Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            color: scheme.primaryContainer,
            borderRadius: BorderRadius.circular(13),
          ),
          child: Icon(Icons.add_rounded, color: scheme.onPrimaryContainer),
        ),
        Text.rich(
          TextSpan(
            text: 'Add category ',
            children: [
              TextSpan(
                text: '"$name"',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ],
          ),
          style: theme.textTheme.titleMedium?.copyWith(color: scheme.primary),
        ),
        'No match yet. Create it and use it here.',
      ),
    };
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: Duration(milliseconds: 160 + 30 * index.clamp(0, 8)),
      curve: Curves.easeOutCubic,
      builder: (context, t, child) => Opacity(
        opacity: t,
        child: Transform.translate(
          offset: Offset(0, 10 * (1 - t)),
          child: child,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Material(
          color: highlighted || selected
              ? scheme.secondaryContainer.withValues(
                  alpha: highlighted ? 1 : 0.6,
                )
              : Colors.transparent,
          borderRadius: BorderRadius.circular(14),
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 56),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
                child: Row(
                  children: [
                    leading,
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          DefaultTextStyle.merge(
                            style: theme.textTheme.titleMedium,
                            child: title,
                          ),
                          if (subtitle != null)
                            Text(
                              subtitle,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (selected)
                      Icon(Icons.check_circle_rounded, color: scheme.primary),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// [text] with the part matching [query] in bold.
class _Highlighted extends StatelessWidget {
  const _Highlighted({required this.text, required this.query});

  final String text;
  final String query;

  @override
  Widget build(BuildContext context) {
    final start = query.isEmpty
        ? -1
        : text.toLowerCase().indexOf(query.toLowerCase());
    if (start < 0) return Text(text, overflow: TextOverflow.ellipsis);
    final end = start + query.length;
    return Text.rich(
      TextSpan(
        children: [
          TextSpan(text: text.substring(0, start)),
          TextSpan(
            text: text.substring(start, end),
            style: TextStyle(
              fontWeight: FontWeight.w800,
              color: Theme.of(context).colorScheme.primary,
            ),
          ),
          TextSpan(text: text.substring(end)),
        ],
      ),
      overflow: TextOverflow.ellipsis,
    );
  }
}

/// One category, or a split across several, for an expense of [totalMinor].
class CategoryChoiceField extends StatelessWidget {
  const CategoryChoiceField({
    super.key,
    required this.value,
    required this.onChanged,
    required this.totalMinor,
    required this.currency,
    this.onCreate,
    this.label = 'Category',
    this.title,
    this.required = false,
  });

  final CategoryChoice value;
  final ValueChanged<CategoryChoice> onChanged;
  final int totalMinor;
  final String currency;
  final CategoryCreator? onCreate;
  final String label;

  /// Shown above the split, for example the merchant.
  final String? title;

  /// Whether a single category must be chosen rather than left unclassified.
  final bool required;

  Future<void> _openSplit(BuildContext context) async {
    final splits = await showCategorySplitSheet(
      context,
      totalMinor: totalMinor,
      currency: currency,
      title: title,
      initial: value.isSplit
          ? value.splits
          : {if (value.categoryId != null) value.categoryId!: totalMinor},
      onCreate: onCreate,
    );
    if (splits != null) onChanged(CategoryChoice(splits: splits));
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedSize(
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeOutCubic,
      alignment: Alignment.topCenter,
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 250),
        child: value.isSplit
            ? _SplitSummary(
                key: const ValueKey('split'),
                splits: value.splits,
                currency: currency,
                onEdit: () => _openSplit(context),
                onRemove: () => onChanged(
                  CategoryChoice(categoryId: _largest(value.splits)),
                ),
              )
            : Column(
                key: const ValueKey('single'),
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  CategorySearchField(
                    label: label,
                    value: value.categoryId,
                    onCreate: onCreate,
                    required: required,
                    emptyHint: required
                        ? 'Search or choose a category'
                        : 'Search, or leave unclassified',
                    onChanged: (id) =>
                        onChanged(CategoryChoice(categoryId: id)),
                  ),
                  const SizedBox(height: 6),
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: TextButton.icon(
                      icon: const Icon(Icons.call_split_rounded),
                      label: const Text('Split across categories'),
                      onPressed: () => _openSplit(context),
                    ),
                  ),
                ],
              ),
      ),
    );
  }

  static String _largest(Map<String, int> splits) =>
      splits.entries.reduce((a, b) => b.value > a.value ? b : a).key;
}

class _SplitSummary extends StatelessWidget {
  const _SplitSummary({
    super.key,
    required this.splits,
    required this.currency,
    required this.onEdit,
    required this.onRemove,
  });

  final Map<String, int> splits;
  final String currency;
  final VoidCallback onEdit;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.call_split_rounded, color: scheme.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Split across ${splits.length} categories',
                  style: theme.textTheme.titleSmall,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          SplitBar(splits: splits),
          const SizedBox(height: 10),
          for (final part in splits.entries)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                children: [
                  CategoryBadge(categoryId: part.key, size: 32),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      Categories.label(part.key),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  Text(
                    Money.format(part.value, currency),
                    style: theme.textTheme.titleSmall,
                  ),
                ],
              ),
            ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            children: [
              FilledButton.tonalIcon(
                icon: const Icon(Icons.edit_rounded),
                label: const Text('Edit split'),
                onPressed: onEdit,
              ),
              TextButton.icon(
                icon: const Icon(Icons.undo_rounded),
                label: const Text('Use one category'),
                onPressed: onRemove,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// A bar divided in the colours of the split's categories. A grey remainder
/// shows what is still unassigned.
class SplitBar extends StatelessWidget {
  const SplitBar({super.key, required this.splits, this.unassignedMinor = 0});

  final Map<String, int> splits;
  final int unassignedMinor;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final parts = [
      for (final part in splits.entries)
        if (part.value > 0) (Visuals.category(part.key).color, part.value),
      if (unassignedMinor > 0)
        (scheme.surfaceContainerHighest, unassignedMinor),
    ];
    return ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: SizedBox(
        height: 10,
        child: parts.isEmpty
            ? ColoredBox(color: scheme.surfaceContainerHighest)
            : LayoutBuilder(
                builder: (context, constraints) {
                  final total = parts.fold(0, (sum, p) => sum + p.$2);
                  return Row(
                    children: [
                      for (final (color, amount) in parts)
                        AnimatedContainer(
                          duration: const Duration(milliseconds: 300),
                          curve: Curves.easeOutCubic,
                          width: constraints.maxWidth * amount / total,
                          color: color,
                        ),
                    ],
                  );
                },
              ),
      ),
    );
  }
}

/// Opens the split editor for an expense of [totalMinor]. Returns the
/// amount per category, or null when closed without applying.
Future<Map<String, int>?> showCategorySplitSheet(
  BuildContext context, {
  required int totalMinor,
  required String currency,
  Map<String, int> initial = const {},
  CategoryCreator? onCreate,
  String? title,
  List<String>? tags,
  ValueChanged<List<String>>? onTagsChanged,
  List<String> tagSuggestions = const [],
}) => showModalBottomSheet<Map<String, int>>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  showDragHandle: true,
  constraints: const BoxConstraints(maxWidth: sheetMaxWidth),
  builder: (context) => _SplitSheet(
    totalMinor: totalMinor,
    currency: currency,
    initial: initial,
    onCreate: onCreate,
    title: title,
    tags: tags,
    onTagsChanged: onTagsChanged,
    tagSuggestions: tagSuggestions,
  ),
);

class _SplitRow {
  _SplitRow(this.categoryId, String amount)
    : amount = TextEditingController(text: amount);

  final Key key = UniqueKey();
  String? categoryId;
  final TextEditingController amount;
}

class _SplitSheet extends StatefulWidget {
  const _SplitSheet({
    required this.totalMinor,
    required this.currency,
    required this.initial,
    this.onCreate,
    this.title,
    this.tags,
    this.onTagsChanged,
    this.tagSuggestions = const [],
  });

  final int totalMinor;
  final String currency;
  final Map<String, int> initial;
  final CategoryCreator? onCreate;
  final String? title;

  /// When [onTagsChanged] is given the sheet also tags the whole expense.
  final List<String>? tags;
  final ValueChanged<List<String>>? onTagsChanged;
  final List<String> tagSuggestions;

  @override
  State<_SplitSheet> createState() => _SplitSheetState();
}

class _SplitSheetState extends State<_SplitSheet> {
  final _formKey = GlobalKey<FormState>();
  late final List<_SplitRow> _rows;
  late List<String> _tags = widget.tags ?? const [];
  bool _submitted = false;

  String get _currency => widget.currency;

  @override
  void initState() {
    super.initState();
    _rows = [
      for (final part in widget.initial.entries)
        _SplitRow(part.key, _plain(part.value)),
    ];
    if (_rows.length == 1) {
      // A single category becomes the first part; the second starts empty
      // so the user can take an amount away from it.
      _rows.add(_SplitRow(null, ''));
    }
    while (_rows.length < 2) {
      _rows.add(
        _SplitRow(null, _rows.isEmpty ? _plain(widget.totalMinor) : ''),
      );
    }
  }

  @override
  void dispose() {
    for (final row in _rows) {
      row.amount.dispose();
    }
    super.dispose();
  }

  String _plain(int minor) {
    if (minor <= 0) return '';
    final per = Money.minorPerMajor(_currency);
    return (minor / per).toStringAsFixed(
      minor % per == 0 ? 0 : Money.minorDigits(_currency),
    );
  }

  int? _parse(_SplitRow row) {
    final text = row.amount.text.trim();
    if (text.isEmpty) return null;
    return Money.tryParseMinor(text, currency: _currency);
  }

  int get _assigned => _rows.fold(0, (sum, row) => sum + (_parse(row) ?? 0));
  int get _remaining => widget.totalMinor - _assigned;

  Map<String, int> get _parts => {
    for (final row in _rows)
      if (row.categoryId != null && (_parse(row) ?? 0) > 0)
        row.categoryId!: _parse(row)!,
  };

  /// Why the split cannot be applied yet, or null when it can.
  String? get _problem {
    if (_rows.any((row) => row.categoryId == null)) {
      return 'Choose a category for every part.';
    }
    if (_rows.any((row) => (_parse(row) ?? 0) <= 0)) {
      return 'Every part needs an amount above zero.';
    }
    if (_rows.length < 2) return 'A split needs at least two categories.';
    final remaining = _remaining;
    if (remaining > 0) {
      return '${Money.format(remaining, _currency)} still to assign.';
    }
    if (remaining < 0) {
      return '${Money.format(-remaining, _currency)} more than the expense.';
    }
    return null;
  }

  void _addRow() {
    setState(() => _rows.add(_SplitRow(null, _plain(_remaining))));
  }

  void _removeRow(_SplitRow row) {
    setState(() => _rows.remove(row));
    WidgetsBinding.instance.addPostFrameCallback((_) => row.amount.dispose());
  }

  void _assignRest(_SplitRow row) {
    final next = (_parse(row) ?? 0) + _remaining;
    setState(() => row.amount.text = _plain(next));
  }

  void _splitEvenly() {
    final count = _rows.length;
    final per = Money.minorPerMajor(_currency);
    // Even whole units where possible; the first part takes the rest.
    final unit =
        widget.totalMinor % per == 0 && widget.totalMinor ~/ per >= count
        ? per
        : 1;
    final share = (widget.totalMinor ~/ unit ~/ count) * unit;
    setState(() {
      for (final (index, row) in _rows.indexed) {
        row.amount.text = _plain(
          index == 0 ? widget.totalMinor - share * (count - 1) : share,
        );
      }
    });
  }

  void _apply() {
    setState(() => _submitted = true);
    final valid = _formKey.currentState!.validate();
    if (!valid || _problem != null) {
      unawaited(
        SemanticsService.sendAnnouncement(
          View.of(context),
          _problem ?? 'Check the highlighted parts.',
          Directionality.of(context),
        ),
      );
      return;
    }
    Navigator.of(context).pop(_parts);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final remaining = _remaining;
    final problem = _problem;
    final used = {for (final row in _rows) ?row.categoryId};
    final allUsed = used.length >= Categories.all.length;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: Form(
        key: _formKey,
        autovalidateMode: _submitted
            ? AutovalidateMode.always
            : AutovalidateMode.disabled,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Split ${Money.format(widget.totalMinor, _currency)}',
                    style: theme.textTheme.titleLarge,
                  ),
                  if (widget.title != null)
                    Text(
                      widget.title!,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  const SizedBox(height: 14),
                  SplitBar(
                    splits: {
                      for (final (i, row) in _rows.indexed)
                        row.categoryId ?? '_$i': _parse(row) ?? 0,
                    },
                    unassignedMinor: remaining,
                  ),
                  const SizedBox(height: 8),
                  _Status(remaining: remaining, currency: _currency),
                ],
              ),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.symmetric(horizontal: 20),
                children: [
                  for (final (index, row) in _rows.indexed)
                    _SplitRowCard(
                      key: row.key,
                      index: index,
                      row: row,
                      currency: _currency,
                      exclude: used,
                      onCreate: widget.onCreate,
                      canRemove: _rows.length > 2,
                      remaining: remaining,
                      parse: _parse,
                      onChanged: () => setState(() {}),
                      onRemove: () => _removeRow(row),
                      onAssignRest: () => _assignRest(row),
                    ),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      OutlinedButton.icon(
                        icon: const Icon(Icons.add_rounded),
                        label: const Text('Add category'),
                        onPressed: allUsed ? null : _addRow,
                      ),
                      TextButton.icon(
                        icon: const Icon(Icons.balance_rounded),
                        label: const Text('Split evenly'),
                        onPressed: _splitEvenly,
                      ),
                    ],
                  ),
                  if (widget.onTagsChanged != null) ...[
                    const Divider(height: 28),
                    Row(
                      children: [
                        Icon(Icons.sell_outlined, color: scheme.primary),
                        const SizedBox(width: 8),
                        Text(
                          'Tag the whole transaction',
                          style: theme.textTheme.titleSmall,
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    TagsField(
                      value: _tags,
                      suggestions: widget.tagSuggestions,
                      onChanged: (tags) {
                        setState(() => _tags = tags);
                        widget.onTagsChanged!(tags);
                      },
                    ),
                  ],
                  const SizedBox(height: 12),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 200),
                    child: _submitted && problem != null
                        ? Padding(
                            key: ValueKey(problem),
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Text(
                              problem,
                              textAlign: TextAlign.center,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: scheme.error,
                              ),
                            ),
                          )
                        : const SizedBox.shrink(),
                  ),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(52),
                    ),
                    icon: Icon(
                      problem == null
                          ? Icons.check_rounded
                          : Icons.call_split_rounded,
                    ),
                    label: Text(
                      problem == null
                          ? 'Apply split'
                          : 'Apply split (${_parts.length} of ${_rows.length} ready)',
                    ),
                    onPressed: _apply,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Status extends StatelessWidget {
  const _Status({required this.remaining, required this.currency});

  final int remaining;
  final String currency;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final (IconData icon, Color color, String text) = remaining == 0
        ? (Icons.check_circle_rounded, scheme.primary, 'Fully assigned')
        : remaining > 0
        ? (
            Icons.pending_rounded,
            scheme.tertiary,
            '${Money.format(remaining, currency)} left to assign',
          )
        : (
            Icons.error_rounded,
            scheme.error,
            '${Money.format(-remaining, currency)} over the total',
          );
    return Semantics(
      liveRegion: true,
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 200),
        child: Row(
          key: ValueKey(text),
          children: [
            Icon(icon, size: 18, color: color),
            const SizedBox(width: 6),
            Text(
              text,
              style: theme.textTheme.labelLarge?.copyWith(color: color),
            ),
          ],
        ),
      ),
    );
  }
}

class _SplitRowCard extends StatelessWidget {
  const _SplitRowCard({
    super.key,
    required this.index,
    required this.row,
    required this.currency,
    required this.exclude,
    required this.canRemove,
    required this.remaining,
    required this.parse,
    required this.onChanged,
    required this.onRemove,
    required this.onAssignRest,
    this.onCreate,
  });

  final int index;
  final _SplitRow row;
  final String currency;
  final Set<String> exclude;
  final bool canRemove;
  final int remaining;
  final int? Function(_SplitRow row) parse;
  final VoidCallback onChanged;
  final VoidCallback onRemove;
  final VoidCallback onAssignRest;
  final CategoryCreator? onCreate;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final category = CategorySearchField(
      label: 'Part ${index + 1}',
      value: row.categoryId,
      required: true,
      onCreate: onCreate,
      exclude: exclude.difference({?row.categoryId}),
      onChanged: (id) {
        row.categoryId = id;
        onChanged();
      },
    );
    final amount = TextFormField(
      controller: row.amount,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
      style: Theme.of(context).textTheme.titleMedium,
      decoration: InputDecoration(
        labelText: 'Amount',
        prefixText: Money.symbol(currency),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 20,
        ),
        suffixIcon: remaining > 0
            ? IconButton(
                tooltip:
                    'Assign the remaining ${Money.format(remaining, currency)} here',
                icon: const Icon(Icons.vertical_align_bottom_rounded),
                onPressed: onAssignRest,
              )
            : null,
      ),
      validator: (value) {
        final text = value?.trim() ?? '';
        if (text.isEmpty) return 'Enter an amount';
        final minor = Money.tryParseMinor(text, currency: currency);
        if (minor == null) return 'Not a valid amount';
        if (minor <= 0) return 'Must be above zero';
        return null;
      },
      onChanged: (_) => onChanged(),
    );
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
      builder: (context, t, child) => Opacity(
        opacity: t,
        child: Transform.translate(
          offset: Offset(0, 16 * (1 - t)),
          child: child,
        ),
      ),
      child: Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.fromLTRB(12, 12, 4, 12),
        decoration: BoxDecoration(
          border: Border.all(color: scheme.outlineVariant),
          borderRadius: BorderRadius.circular(18),
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final remove = IconButton(
              tooltip: 'Remove part ${index + 1}',
              icon: const Icon(Icons.delete_outline_rounded),
              onPressed: canRemove ? onRemove : null,
            );
            // Side by side when there is room, stacked on phones.
            if (constraints.maxWidth >= 520) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(flex: 3, child: category),
                  const SizedBox(width: 10),
                  Expanded(flex: 2, child: amount),
                  remove,
                ],
              );
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    children: [category, const SizedBox(height: 10), amount],
                  ),
                ),
                remove,
              ],
            );
          },
        ),
      ),
    );
  }
}
