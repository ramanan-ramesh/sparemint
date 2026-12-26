import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../domain/instrument_identifier.dart';
import 'instrument_setup_cubit.dart';

/// Lets the surrounding screen ask the input to check what has been typed.
class SensitiveIdentifierController {
  _SensitiveIdentifierInputState? _input;

  /// Returns whether an identifier is accepted. True when no input is shown.
  bool commit() => _input?.commit() ?? true;
}

/// Takes the last four digits or a complete number and hands on only an
/// [InstrumentIdentifier]. What was typed never leaves this widget: a
/// complete number is checked here and wiped as soon as it is accepted.
class SensitiveIdentifierInput extends StatefulWidget {
  const SensitiveIdentifierInput({
    super.key,
    required this.kind,
    required this.identifier,
    required this.onChanged,
    required this.onAccepted,
    this.controller,
    this.bankName,
  });

  final InstrumentKind kind;

  /// The identifier already accepted, if any.
  final InstrumentIdentifier? identifier;
  final ValueChanged<InstrumentIdentifier?> onChanged;
  final VoidCallback onAccepted;
  final SensitiveIdentifierController? controller;

  /// Selects the bank's own number format, where one is known.
  final String? bankName;

  @override
  State<SensitiveIdentifierInput> createState() =>
      _SensitiveIdentifierInputState();
}

class _SensitiveIdentifierInputState extends State<SensitiveIdentifierInput> {
  final TextEditingController _controller = TextEditingController();
  final FocusNode _focus = FocusNode();
  late AccountNumberEntryMode _mode =
      widget.identifier?.entryMode ?? AccountNumberEntryMode.lastFour;

  /// An accepted number is shown masked until the user asks to replace it.
  late bool _replacing = widget.identifier == null;
  String? _error;

  bool get _isBank => widget.kind == InstrumentKind.bankAccount;

  String get _noun => _isBank ? 'account' : 'card';

  @override
  void initState() {
    super.initState();
    widget.controller?._input = this;
  }

  @override
  void dispose() {
    if (widget.controller?._input == this) widget.controller?._input = null;
    _wipe();
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _wipe() => _controller.value = TextEditingValue.empty;

  IdentifierValidation _validate(String input) => switch ((_mode, _isBank)) {
    (AccountNumberEntryMode.lastFour, true) =>
      BankAccountNumber.validateLastFour(input),
    (AccountNumberEntryMode.lastFour, false) => CardNumber.validateLastFour(
      input,
    ),
    (AccountNumberEntryMode.fullNumber, true) => BankAccountNumber.validateFull(
      input,
      bankName: widget.bankName,
    ),
    (AccountNumberEntryMode.fullNumber, false) => CardNumber.validateFull(
      input,
    ),
  };

  /// Checks what has been typed. Returns whether an identifier is now
  /// accepted; a complete number is wiped once it is.
  bool commit() {
    if (!_replacing) return widget.identifier != null;
    final result = _validate(_controller.text);
    if (!result.isValid) {
      setState(() => _error = result.error);
      return false;
    }
    if (_mode == AccountNumberEntryMode.fullNumber) {
      _wipe();
      setState(() {
        _replacing = false;
        _error = null;
      });
    } else {
      setState(() => _error = null);
    }
    widget.onChanged(result.identifier);
    widget.onAccepted();
    return true;
  }

  void _onTyped(String text) {
    if (_error != null) setState(() => _error = null);
    if (_mode == AccountNumberEntryMode.lastFour) {
      // Four digits are complete by themselves, so the card follows along.
      final identifier = _validate(text).identifier;
      widget.onChanged(identifier);
      if (identifier != null) widget.onAccepted();
    }
  }

  void _setMode(AccountNumberEntryMode mode) {
    if (mode == _mode) return;
    unawaited(HapticFeedback.selectionClick());
    _wipe();
    setState(() {
      _mode = mode;
      _error = null;
    });
    widget.onChanged(null);
    _focus.requestFocus();
  }

  void _replace() {
    setState(() => _replacing = true);
    widget.onChanged(null);
    _focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final identifier = widget.identifier;
    if (!_replacing && identifier != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.check_circle_rounded,
                color: theme.colorScheme.primary,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      identifier.masked,
                      style: theme.textTheme.titleMedium?.copyWith(
                        letterSpacing: 1.5,
                      ),
                    ),
                    Text(
                      identifier.entryMode == AccountNumberEntryMode.fullNumber
                          ? 'Number checked. Only the last 4 digits are kept.'
                          : 'Last 4 digits',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          TextButton.icon(
            onPressed: _replace,
            icon: const Icon(Icons.edit_outlined),
            label: const Text('Replace number'),
          ),
        ],
      );
    }
    final full = _mode == AccountNumberEntryMode.fullNumber;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SegmentedButton<AccountNumberEntryMode>(
          showSelectedIcon: false,
          segments: [
            const ButtonSegment(
              value: AccountNumberEntryMode.lastFour,
              icon: Icon(Icons.pin_outlined),
              label: Text('Last 4 digits'),
            ),
            ButtonSegment(
              value: AccountNumberEntryMode.fullNumber,
              icon: const Icon(Icons.numbers_rounded),
              label: Text('Full $_noun number'),
            ),
          ],
          selected: {_mode},
          onSelectionChanged: (selection) => _setMode(selection.single),
        ),
        const SizedBox(height: 14),
        TextField(
          controller: _controller,
          focusNode: _focus,
          autofocus: true,
          // A complete number is never shown; there is no reveal control.
          obscureText: full,
          obscuringCharacter: 'X',
          enableSuggestions: false,
          autocorrect: false,
          enableIMEPersonalizedLearning: false,
          enableInteractiveSelection: !full,
          keyboardType: TextInputType.number,
          textInputAction: TextInputAction.done,
          style: theme.textTheme.headlineSmall?.copyWith(letterSpacing: 4),
          inputFormatters: [
            FilteringTextInputFormatter.allow(
              full ? RegExp(r'[0-9 \-]') : RegExp(r'[0-9]'),
            ),
            LengthLimitingTextInputFormatter(full ? 32 : 8),
          ],
          decoration: InputDecoration(
            labelText: full ? 'Full $_noun number' : 'Last 4 digits',
            hintText: full ? null : '1234',
            errorText: _error,
            errorMaxLines: 3,
            helperText: full
                ? 'Checked on this device, then discarded. '
                      'Only the last 4 digits are kept.'
                : 'As shown in your alerts.',
            helperMaxLines: 3,
          ),
          onChanged: _onTyped,
          onSubmitted: (_) => commit(),
        ),
        if (full) ...[
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerLeft,
            child: FilledButton.tonalIcon(
              onPressed: commit,
              icon: const Icon(Icons.verified_outlined),
              label: const Text('Check number'),
            ),
          ),
        ],
      ],
    );
  }
}
