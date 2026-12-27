import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';

import '../application/review_service.dart';

/// Adds free-form labels, such as "Europe", next to a category. Type and
/// press enter, comma or "Add" to create one, or tap a suggestion. Every tag
/// is a removable chip that screen readers announce with its action.
class TagsField extends StatefulWidget {
  const TagsField({
    super.key,
    required this.value,
    required this.onChanged,
    this.suggestions = const [],
    this.label = 'Tags (optional)',
    this.helper =
        'Tagged spending is analysed under its tag in Insights and left out '
        'of the general category trends.',
  });

  final String label;
  final String helper;

  final List<String> value;
  final ValueChanged<List<String>> onChanged;

  /// Tags used before, offered as one-tap choices.
  final List<String> suggestions;

  @override
  State<TagsField> createState() => _TagsFieldState();
}

class _TagsFieldState extends State<TagsField> {
  final _controller = TextEditingController();
  final _focus = FocusNode();
  var _open = false;

  @override
  void initState() {
    super.initState();
    // Text left in the box when the user moves on is kept as a tag.
    _focus.addListener(() {
      if (!_focus.hasFocus && _controller.text.trim().isNotEmpty) {
        _add(_controller.text, refocus: false);
      }
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  bool _has(String tag) => widget.value.any(
    (existing) => existing.toLowerCase() == tag.trim().toLowerCase(),
  );

  void _add(String raw, {bool refocus = true}) {
    final tags = ReviewService.normalizeTags([...widget.value, raw]);
    _controller.clear();
    if (mounted) setState(() {});
    if (tags.length != widget.value.length) {
      widget.onChanged(tags);
      unawaited(
        SemanticsService.sendAnnouncement(
          View.of(context),
          'Added tag ${raw.trim()}',
          Directionality.of(context),
        ),
      );
    }
    if (refocus) _focus.requestFocus();
  }

  void _remove(String tag) {
    widget.onChanged([
      for (final existing in widget.value)
        if (existing != tag) existing,
    ]);
    unawaited(
      SemanticsService.sendAnnouncement(
        View.of(context),
        'Removed tag $tag',
        Directionality.of(context),
      ),
    );
  }

  void _onText(String text) {
    if (!text.contains(',')) {
      setState(() {});
      return;
    }
    final parts = text.split(',');
    for (final part in parts.take(parts.length - 1)) {
      _add(part);
    }
    _controller.text = parts.last;
    _controller.selection = TextSelection.collapsed(
      offset: _controller.text.length,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final query = _controller.text.trim();
    final suggestions = [
      for (final tag in widget.suggestions)
        if (!_has(tag) &&
            (query.isEmpty || tag.toLowerCase().contains(query.toLowerCase())))
          tag,
    ].take(8).toList();
    final canCreate = query.isNotEmpty && !_has(query);
    if (!_open && widget.value.isEmpty) {
      return Align(
        alignment: AlignmentDirectional.centerStart,
        child: TextButton.icon(
          icon: const Icon(Icons.sell_outlined),
          label: const Text('Add tags'),
          onPressed: () {
            setState(() => _open = true);
            WidgetsBinding.instance.addPostFrameCallback(
              (_) => _focus.requestFocus(),
            );
          },
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          controller: _controller,
          focusNode: _focus,
          textInputAction: TextInputAction.done,
          textCapitalization: TextCapitalization.words,
          maxLength: 30,
          inputFormatters: [LengthLimitingTextInputFormatter(30)],
          onChanged: _onText,
          onSubmitted: (text) {
            if (text.trim().isNotEmpty) _add(text);
          },
          decoration: InputDecoration(
            labelText: widget.label,
            hintText: 'Add a tag, like a trip or a project',
            helperText: widget.helper,
            helperMaxLines: 3,
            counterText: '',
            prefixIcon: const Icon(Icons.sell_outlined),
            suffixIcon: canCreate
                ? IconButton(
                    tooltip: 'Add tag $query',
                    icon: const Icon(Icons.add_circle_outline),
                    onPressed: () => _add(query),
                  )
                : null,
          ),
        ),
        if (widget.value.isNotEmpty) ...[
          const SizedBox(height: 8),
          Semantics(
            container: true,
            label:
                '${widget.value.length} '
                '${widget.value.length == 1 ? 'tag' : 'tags'} added',
            child: Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final tag in widget.value)
                  InputChip(
                    label: Text(tag),
                    avatar: const Icon(Icons.sell, size: 16),
                    tooltip: 'Remove tag $tag',
                    deleteButtonTooltipMessage: 'Remove tag $tag',
                    onDeleted: () => _remove(tag),
                  ),
              ],
            ),
          ),
        ],
        if (suggestions.isNotEmpty || canCreate) ...[
          const SizedBox(height: 8),
          Text(
            query.isEmpty ? 'Used before' : 'Suggestions',
            style: theme.textTheme.labelMedium,
          ),
          const SizedBox(height: 4),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              if (canCreate)
                ActionChip(
                  avatar: const Icon(Icons.add, size: 18),
                  label: Text('Add "$query"'),
                  onPressed: () => _add(query),
                ),
              for (final tag in suggestions)
                ActionChip(
                  label: Text(tag),
                  tooltip: 'Add tag $tag',
                  onPressed: () => _add(tag),
                ),
            ],
          ),
        ],
      ],
    );
  }
}
