import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../domain/bank_catalogue.dart';

/// A rounded badge with the bank's SVG symbol, or its initials when the
/// bank has none.
class BankLogo extends StatelessWidget {
  const BankLogo({super.key, required this.bank, this.size = 44});

  final Bank bank;
  final double size;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final symbol = bank.symbolAsset;
    final initials = Text(
      bank.initials,
      style: TextStyle(
        fontSize: size * 0.36,
        fontWeight: FontWeight.w800,
        color: scheme.onSecondaryContainer,
      ),
    );
    return Container(
      key: ValueKey('bank-logo-${bank.code}'),
      width: size,
      height: size,
      alignment: Alignment.center,
      padding: symbol == null ? null : EdgeInsets.all(size * 0.14),
      decoration: BoxDecoration(
        color: symbol == null ? scheme.secondaryContainer : Colors.white,
        borderRadius: BorderRadius.circular(size * 0.3),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: symbol == null
          ? initials
          : SvgPicture.asset(
              symbol,
              fit: BoxFit.contain,
              placeholderBuilder: (_) => initials,
              errorBuilder: (_, _, _) => initials,
            ),
    );
  }
}

/// Searchable picker for a bank or card issuer. People can browse the tiles
/// or type a name or IFSC code. Names that are not in the catalogue
/// can still be used as typed.
class BankSelector extends StatefulWidget {
  const BankSelector({
    super.key,
    required this.label,
    required this.selectedName,
    required this.selectedCode,
    required this.onSelected,
    this.catalogue,
  });

  final String label;
  final String selectedName;

  /// Catalogue code of the selected bank, empty when none or typed by hand.
  final String selectedCode;

  /// [code] is empty for a name that is not in the catalogue.
  final void Function(String name, String code) onSelected;

  /// Loaded from the bundled assets when not given.
  final Future<BankCatalogue>? catalogue;

  @override
  State<BankSelector> createState() => _BankSelectorState();
}

class _BankSelectorState extends State<BankSelector> {
  static const double _tileWidth = 104;
  static const double _tileHeight = 112;
  static const double _gap = 10;

  final _controller = TextEditingController();
  final _focus = FocusNode();
  late final Future<BankCatalogue> _catalogue =
      widget.catalogue ?? BankCatalogue.load();
  late bool _expanded = widget.selectedName.trim().isEmpty;

  bool get _hasSelection => widget.selectedName.trim().isNotEmpty;

  @override
  void initState() {
    super.initState();
    _focus.addListener(_onFocus);
  }

  @override
  void dispose() {
    _focus.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _onFocus() {
    if (!_focus.hasFocus) return;
    setState(() => _expanded = true);
    // Wait for the keyboard so the results are not left underneath it.
    Future<void>.delayed(const Duration(milliseconds: 300), () {
      if (mounted && Scrollable.maybeOf(context) != null) {
        unawaited(
          Scrollable.ensureVisible(
            context,
            duration: const Duration(milliseconds: 250),
            curve: Curves.easeOut,
          ),
        );
      }
    });
  }

  void _pick(String name, String code) {
    unawaited(HapticFeedback.selectionClick());
    _controller.clear();
    _focus.unfocus();
    setState(() => _expanded = false);
    widget.onSelected(name, code);
  }

  bool _isSelected(Bank bank) => bank.code.isEmpty
      ? widget.selectedCode.isEmpty &&
            bank.name.toLowerCase() == widget.selectedName.trim().toLowerCase()
      : bank.code == widget.selectedCode;

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.disableAnimationsOf(context);
    return FutureBuilder<BankCatalogue>(
      future: _catalogue,
      initialData: widget.catalogue == null ? BankCatalogue.loaded : null,
      builder: (context, snapshot) {
        final catalogue = snapshot.data;
        final selected =
            catalogue?.byCode(widget.selectedCode) ??
            (_hasSelection
                ? Bank(code: '', name: widget.selectedName.trim())
                : null);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _SearchField(
              controller: _controller,
              focus: _focus,
              label: widget.label,
              onChanged: (_) => setState(() => _expanded = true),
              onSubmitted: (value) {
                final first = catalogue?.search(value).firstOrNull;
                if (value.trim().isEmpty) return;
                first == null
                    ? _pick(value.trim(), '')
                    : _pick(first.name, first.code);
              },
            ),
            AnimatedSize(
              duration: still
                  ? Duration.zero
                  : const Duration(milliseconds: 250),
              curve: Curves.easeOutCubic,
              alignment: Alignment.topCenter,
              child: AnimatedSwitcher(
                duration: still
                    ? Duration.zero
                    : const Duration(milliseconds: 220),
                child: selected != null && !_expanded
                    ? Padding(
                        key: const ValueKey('selected-bank'),
                        padding: const EdgeInsets.only(top: 12),
                        child: _SelectedBanner(
                          bank: selected,
                          onChange: () {
                            setState(() => _expanded = true);
                            _focus.requestFocus();
                          },
                        ),
                      )
                    : Padding(
                        key: const ValueKey('bank-results'),
                        padding: const EdgeInsets.only(top: 12),
                        child: _results(catalogue, snapshot.hasError),
                      ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _results(BankCatalogue? catalogue, bool failed) {
    final query = _controller.text.trim();
    final matches = catalogue?.search(query) ?? const <Bank>[];
    final custom =
        query.isNotEmpty &&
            matches.every(
              (bank) => bank.name.toLowerCase() != query.toLowerCase(),
            )
        ? Bank(code: '', name: query)
        : null;
    final tiles = [...matches, ?custom];
    return LayoutBuilder(
      builder: (context, constraints) {
        final media = MediaQuery.of(context);
        // With the keyboard up on a short screen a single row leaves room.
        final rows = media.size.height - media.viewInsets.bottom < 560 ? 1 : 2;
        final height = rows * _tileHeight + (rows - 1) * _gap;
        if (catalogue == null) {
          return SizedBox(
            height: height,
            child: Center(
              child: failed
                  ? const Text('Could not load the bank list.')
                  : const CircularProgressIndicator(),
            ),
          );
        }
        return SizedBox(
          height: height,
          child: ScrollConfiguration(
            behavior: ScrollConfiguration.of(
              context,
            ).copyWith(dragDevices: {...PointerDeviceKind.values}),
            child: AnimatedSwitcher(
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : const Duration(milliseconds: 200),
              child: tiles.isEmpty
                  ? Center(
                      key: const ValueKey('no-banks'),
                      child: Text(
                        'No bank matches "$query".',
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                    )
                  : GridView.builder(
                      key: ValueKey('banks-$query'),
                      scrollDirection: Axis.horizontal,
                      itemCount: tiles.length,
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: rows,
                        mainAxisExtent: _tileWidth,
                        mainAxisSpacing: _gap,
                        crossAxisSpacing: _gap,
                      ),
                      itemBuilder: (context, index) {
                        final bank = tiles[index];
                        return _BankTile(
                          bank: bank,
                          query: query,
                          selected: _isSelected(bank),
                          isCustom: identical(bank, custom),
                          onTap: () => _pick(bank.name, bank.code),
                        );
                      },
                    ),
            ),
          ),
        );
      },
    );
  }
}

class _SearchField extends StatelessWidget {
  const _SearchField({
    required this.controller,
    required this.focus,
    required this.label,
    required this.onChanged,
    required this.onSubmitted,
  });

  final TextEditingController controller;
  final FocusNode focus;
  final String label;
  final ValueChanged<String> onChanged;
  final ValueChanged<String> onSubmitted;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: focus,
      builder: (context, _) => AnimatedContainer(
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 220),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(28),
          boxShadow: [
            if (focus.hasFocus)
              BoxShadow(
                color: scheme.primary.withValues(alpha: 0.28),
                blurRadius: 18,
                spreadRadius: 1,
              ),
          ],
        ),
        child: TextField(
          controller: controller,
          focusNode: focus,
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            labelText: label,
            hintText: 'Search by name or IFSC code, like HDFC',
            filled: true,
            fillColor: scheme.surfaceContainerHigh,
            prefixIcon: const Icon(Icons.search_rounded),
            suffixIcon: ListenableBuilder(
              listenable: controller,
              builder: (context, _) => controller.text.isEmpty
                  ? const SizedBox.shrink()
                  : IconButton(
                      tooltip: 'Clear search',
                      icon: const Icon(Icons.close_rounded),
                      onPressed: () {
                        controller.clear();
                        onChanged('');
                      },
                    ),
            ),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(28),
              borderSide: BorderSide.none,
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(28),
              borderSide: BorderSide(color: scheme.primary, width: 2),
            ),
          ),
          onChanged: onChanged,
          onSubmitted: onSubmitted,
        ),
      ),
    );
  }
}

class _SelectedBanner extends StatelessWidget {
  const _SelectedBanner({required this.bank, required this.onChange});

  final Bank bank;
  final VoidCallback onChange;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Semantics(
      button: true,
      label: 'Selected ${bank.name}. Change',
      excludeSemantics: true,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(22),
          onTap: onChange,
          child: Ink(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(22),
              gradient: LinearGradient(
                colors: [scheme.primaryContainer, scheme.tertiaryContainer],
              ),
              border: Border.all(color: scheme.primary, width: 2),
            ),
            child: Row(
              children: [
                BankLogo(bank: bank, size: 52),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        bank.name,
                        style: textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w800,
                          color: scheme.onPrimaryContainer,
                        ),
                      ),
                      if (bank.code.isNotEmpty)
                        Text(
                          'IFSC ${bank.code.toUpperCase()}',
                          style: textTheme.labelMedium?.copyWith(
                            color: scheme.onPrimaryContainer,
                          ),
                        ),
                    ],
                  ),
                ),
                Icon(Icons.check_circle_rounded, color: scheme.primary),
                const SizedBox(width: 4),
                Icon(
                  Icons.expand_more_rounded,
                  color: scheme.onPrimaryContainer,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _BankTile extends StatelessWidget {
  const _BankTile({
    required this.bank,
    required this.query,
    required this.selected,
    required this.isCustom,
    required this.onTap,
  });

  final Bank bank;
  final String query;
  final bool selected;
  final bool isCustom;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final still = MediaQuery.disableAnimationsOf(context);
    final base = Theme.of(context).textTheme.labelMedium!.copyWith(
      color: scheme.onSurface,
      fontWeight: FontWeight.w600,
      height: 1.15,
    );
    final tile = Semantics(
      button: true,
      selected: selected,
      label: bank.name,
      excludeSemantics: true,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: onTap,
          child: AnimatedContainer(
            duration: still ? Duration.zero : const Duration(milliseconds: 200),
            curve: Curves.easeOut,
            padding: const EdgeInsets.fromLTRB(6, 10, 6, 8),
            decoration: BoxDecoration(
              color: selected
                  ? scheme.primaryContainer
                  : scheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                width: 2,
                color: selected ? scheme.primary : Colors.transparent,
              ),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Stack(
                  clipBehavior: Clip.none,
                  children: [
                    isCustom
                        ? Container(
                            width: 44,
                            height: 44,
                            decoration: BoxDecoration(
                              color: scheme.tertiaryContainer,
                              borderRadius: BorderRadius.circular(13),
                            ),
                            child: Icon(
                              Icons.edit_rounded,
                              color: scheme.onTertiaryContainer,
                            ),
                          )
                        : BankLogo(bank: bank),
                    Positioned(
                      right: -6,
                      top: -6,
                      child: AnimatedScale(
                        scale: selected ? 1 : 0,
                        duration: still
                            ? Duration.zero
                            : const Duration(milliseconds: 200),
                        curve: Curves.easeOutBack,
                        child: Icon(
                          Icons.check_circle_rounded,
                          size: 20,
                          color: scheme.primary,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Flexible(
                  child: Text.rich(
                    isCustom
                        ? TextSpan(text: 'Use "${bank.name}"', style: base)
                        : highlightMatch(
                            bank.name,
                            query,
                            base,
                            base.copyWith(
                              backgroundColor: scheme.tertiaryContainer,
                              color: scheme.onTertiaryContainer,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (still) return tile;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 240),
      curve: Curves.easeOut,
      builder: (context, t, child) => Opacity(
        opacity: t,
        child: Transform.scale(scale: 0.92 + 0.08 * t, child: child),
      ),
      child: tile,
    );
  }
}

/// [text] with the first case-insensitive occurrence of [query] styled by
/// [highlight].
TextSpan highlightMatch(
  String text,
  String query,
  TextStyle base,
  TextStyle highlight,
) {
  final needle = query.trim().toLowerCase();
  final at = needle.isEmpty ? -1 : text.toLowerCase().indexOf(needle);
  if (at < 0) return TextSpan(text: text, style: base);
  return TextSpan(
    style: base,
    children: [
      TextSpan(text: text.substring(0, at)),
      TextSpan(text: text.substring(at, at + needle.length), style: highlight),
      TextSpan(text: text.substring(at + needle.length)),
    ],
  );
}
