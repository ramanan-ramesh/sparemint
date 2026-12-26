import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../../core/money.dart';

/// One input of a [showFormSheet] form. The submitted value is stored in
/// the result map under [key].
sealed class FieldSpec {
  const FieldSpec(this.key, this.label, {this.visibleWhen});

  final String key;
  final String label;

  /// Hides the field, and drops its value, unless this returns true for
  /// the current values of the form.
  final bool Function(Map<String, Object?> values)? visibleWhen;
}

class TextSpec extends FieldSpec {
  const TextSpec(
    super.key,
    super.label, {
    this.initial = '',
    this.hint,
    this.required = false,
    this.maxLines = 1,
    super.visibleWhen,
  });

  final String initial;
  final String? hint;
  final bool required;
  final int maxLines;
}

/// Money input. The value is an `int` in minor units.
class AmountSpec extends FieldSpec {
  const AmountSpec(
    super.key,
    super.label, {
    required this.currency,
    this.initialMinor,
    this.required = true,
    this.allowZero = false,
    this.showSymbol = true,
    this.allowNegative = false,
    this.helper,
    super.visibleWhen,
  });

  final String currency;

  /// Accepts a leading `-`. The value is then negative.
  final bool allowNegative;

  /// Shown under the field.
  final String? helper;

  /// Off when the form lets the user pick the currency itself.
  final bool showSymbol;
  final int? initialMinor;
  final bool required;
  final bool allowZero;
}

/// Decimal input such as units or a percentage. The value is a `double`.
class NumberSpec extends FieldSpec {
  const NumberSpec(
    super.key,
    super.label, {
    this.initial,
    this.required = false,
    this.suffix,
    super.visibleWhen,
  });

  final double? initial;
  final bool required;
  final String? suffix;
}

/// Date picker. The value is a UTC `DateTime` at midnight of the chosen day.
class DateSpec extends FieldSpec {
  const DateSpec(
    super.key,
    super.label, {
    this.initial,
    this.required = false,
    this.firstDate,
    this.lastDate,
    super.visibleWhen,
  });

  final DateTime? initial;
  final bool required;
  final DateTime? firstDate;
  final DateTime? lastDate;
}

/// Dropdown. The value is one of the option keys, or null for "none".
class ChoiceSpec<T> extends FieldSpec {
  const ChoiceSpec(
    super.key,
    super.label, {
    required this.options,
    this.initial,
    this.required = false,
    this.noneLabel = 'None',
    super.visibleWhen,
  });

  final Map<T, String> options;
  final T? initial;
  final bool required;
  final String noneLabel;
}

class SwitchSpec extends FieldSpec {
  const SwitchSpec(
    super.key,
    super.label, {
    this.initial = false,
    this.subtitle,
    super.visibleWhen,
  });

  final bool initial;
  final String? subtitle;
}

/// A field drawn by [builder], for inputs the form does not provide itself.
/// The value starts as [initial] and is checked by [validator] on submit.
class CustomSpec<T> extends FieldSpec {
  const CustomSpec(
    super.key,
    super.label, {
    required this.builder,
    required this.initial,
    this.validator,
    super.visibleWhen,
  });

  final T initial;
  final Widget Function(
    BuildContext context,
    T value,
    ValueChanged<T> onChanged,
  )
  builder;
  final String? Function(T value)? validator;

  Widget build(
    BuildContext context,
    Object? value,
    ValueChanged<T> onChanged,
  ) => builder(context, value as T, onChanged);

  String? validate(Object? value) => validator?.call(value as T);
}

/// Key under which [showFormSheet] reports that the user chose the
/// alternative action instead of submitting the form.
const String formSheetAlternative = '#alternative';

/// Shows a bottom-sheet form and returns its values, or null when the user
/// closed it without submitting. With [alternativeLabel] the sheet offers a
/// second action below the submit button; choosing it returns a map that
/// holds only [formSheetAlternative].
Future<Map<String, Object?>?> showFormSheet(
  BuildContext context, {
  required String title,
  required List<FieldSpec> fields,
  String submitLabel = 'Save',
  String? description,
  String? alternativeLabel,
}) => showModalBottomSheet<Map<String, Object?>>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  showDragHandle: true,
  // Full width on phones; a readable column on tablets and the web.
  constraints: const BoxConstraints(maxWidth: 720),
  builder: (context) => _FormSheet(
    title: title,
    fields: fields,
    submitLabel: submitLabel,
    description: description,
    alternativeLabel: alternativeLabel,
  ),
);

class _FormSheet extends StatefulWidget {
  const _FormSheet({
    required this.title,
    required this.fields,
    required this.submitLabel,
    this.description,
    this.alternativeLabel,
  });

  final String title;
  final List<FieldSpec> fields;
  final String submitLabel;
  final String? description;
  final String? alternativeLabel;

  @override
  State<_FormSheet> createState() => _FormSheetState();
}

class _FormSheetState extends State<_FormSheet> {
  final _formKey = GlobalKey<FormState>();
  final Map<String, Object?> _values = {};
  final Map<String, TextEditingController> _controllers = {};

  @override
  void initState() {
    super.initState();
    for (final field in widget.fields) {
      switch (field) {
        case TextSpec():
          _values[field.key] = field.initial;
          _controllers[field.key] = TextEditingController(text: field.initial);
        case AmountSpec():
          _values[field.key] = field.initialMinor;
          _controllers[field.key] = TextEditingController(
            text: field.initialMinor == null
                ? ''
                : _plainAmount(field.initialMinor!, field.currency),
          );
        case NumberSpec():
          _values[field.key] = field.initial;
          _controllers[field.key] = TextEditingController(
            text: field.initial == null ? '' : _plainNumber(field.initial!),
          );
        case DateSpec():
          _values[field.key] = field.initial;
        case ChoiceSpec():
          // A preselection that is no longer among the options, such as a
          // suggested card that was removed, must not reach the dropdown.
          _values[field.key] = field.options.containsKey(field.initial)
              ? field.initial
              : null;
        case SwitchSpec():
          _values[field.key] = field.initial;
        case CustomSpec():
          _values[field.key] = field.initial;
      }
    }
  }

  @override
  void dispose() {
    for (final controller in _controllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  static String _plainAmount(int minor, String currency) {
    final digits = Money.minorDigits(currency);
    final value = minor / Money.minorPerMajor(currency);
    return minor % Money.minorPerMajor(currency) == 0
        ? value.toStringAsFixed(0)
        : value.toStringAsFixed(digits);
  }

  static String _plainNumber(double value) =>
      value == value.roundToDouble() ? value.toStringAsFixed(0) : '$value';

  bool _visible(FieldSpec field) => field.visibleWhen?.call(_values) ?? true;

  void _submit() {
    if (!_formKey.currentState!.validate()) return;
    for (final field in widget.fields) {
      if (field is DateSpec && field.required && _values[field.key] == null) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text('Choose ${field.label.toLowerCase()}.')),
        );
        return;
      }
    }
    Navigator.of(context).pop({
      for (final field in widget.fields)
        field.key: _visible(field) ? _values[field.key] : null,
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.only(
        left: 20,
        right: 20,
        bottom: MediaQuery.viewInsetsOf(context).bottom + 20,
      ),
      child: Form(
        key: _formKey,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(widget.title, style: theme.textTheme.titleLarge),
              if (widget.description != null) ...[
                const SizedBox(height: 6),
                Text(
                  widget.description!,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
              const SizedBox(height: 16),
              for (final field in widget.fields)
                if (_visible(field))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 14),
                    child: _buildField(field),
                  ),
              const SizedBox(height: 4),
              FilledButton(onPressed: _submit, child: Text(widget.submitLabel)),
              if (widget.alternativeLabel != null)
                TextButton(
                  onPressed: () => Navigator.of(
                    context,
                  ).pop(const <String, Object?>{formSheetAlternative: true}),
                  child: Text(widget.alternativeLabel!),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildField(FieldSpec field) {
    switch (field) {
      case TextSpec():
        return TextFormField(
          controller: _controllers[field.key],
          maxLines: field.maxLines,
          textCapitalization: TextCapitalization.sentences,
          decoration: InputDecoration(
            labelText: field.label,
            hintText: field.hint,
          ),
          validator: (value) =>
              field.required && (value == null || value.trim().isEmpty)
              ? 'Required'
              : null,
          onChanged: (value) => _values[field.key] = value,
        );
      case AmountSpec():
        // A signed amount is read exactly, so that `-` and too many
        // decimals are rejected instead of being dropped or rounded.
        int? parse(String text) => field.allowNegative
            ? Money.tryParseMinorExact(
                text,
                currency: field.currency,
                allowNegative: true,
              )
            : Money.tryParseMinor(text, currency: field.currency);
        return TextFormField(
          controller: _controllers[field.key],
          keyboardType: TextInputType.numberWithOptions(
            decimal: true,
            signed: field.allowNegative,
          ),
          inputFormatters: [
            FilteringTextInputFormatter.allow(
              RegExp(field.allowNegative ? r'[0-9.,\-]' : r'[0-9.,]'),
            ),
          ],
          decoration: InputDecoration(
            labelText: field.label,
            prefixText: field.showSymbol ? Money.symbol(field.currency) : null,
            helperText: field.helper,
            helperMaxLines: 4,
          ),
          validator: (value) {
            final text = value?.trim() ?? '';
            if (text.isEmpty) return field.required ? 'Required' : null;
            final minor = parse(text);
            if (minor == null) return 'Enter a valid amount';
            if (minor == 0 && !field.allowZero) {
              return field.allowNegative
                  ? 'Enter an amount other than zero'
                  : 'Enter an amount above zero';
            }
            if (minor < 0 && !field.allowNegative) {
              return 'Enter an amount above zero';
            }
            return null;
          },
          onChanged: (value) => _values[field.key] = parse(value.trim()),
        );
      case NumberSpec():
        return TextFormField(
          controller: _controllers[field.key],
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: [
            FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
          ],
          decoration: InputDecoration(
            labelText: field.label,
            suffixText: field.suffix,
          ),
          validator: (value) {
            final text = value?.trim() ?? '';
            if (text.isEmpty) return field.required ? 'Required' : null;
            return double.tryParse(text) == null ? 'Enter a number' : null;
          },
          onChanged: (value) =>
              _values[field.key] = double.tryParse(value.trim()),
        );
      case DateSpec():
        final value = _values[field.key] as DateTime?;
        return InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () async {
            final now = DateTime.now();
            final picked = await showDatePicker(
              context: context,
              initialDate: value ?? now,
              firstDate: field.firstDate ?? DateTime(now.year - 20),
              lastDate: field.lastDate ?? DateTime(now.year + 40),
            );
            if (picked == null) return;
            setState(
              () => _values[field.key] = DateTime.utc(
                picked.year,
                picked.month,
                picked.day,
              ),
            );
          },
          child: InputDecorator(
            decoration: InputDecoration(
              labelText: field.label,
              suffixIcon: value != null && !field.required
                  ? IconButton(
                      tooltip: 'Clear',
                      icon: const Icon(Icons.close),
                      onPressed: () =>
                          setState(() => _values[field.key] = null),
                    )
                  : const Icon(Icons.calendar_today_outlined),
            ),
            child: Text(
              value == null ? 'Not set' : DateFormat.yMMMd().format(value),
            ),
          ),
        );
      case ChoiceSpec():
        return _choice(field);
      case SwitchSpec():
        return SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(field.label),
          subtitle: field.subtitle == null ? null : Text(field.subtitle!),
          value: _values[field.key] as bool? ?? false,
          onChanged: (value) => setState(() => _values[field.key] = value),
        );
      case CustomSpec():
        return FormField<Object?>(
          validator: (_) => field.validate(_values[field.key]),
          builder: (state) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              field.build(
                context,
                _values[field.key],
                (value) => setState(() {
                  _values[field.key] = value;
                  state.validate();
                }),
              ),
              if (state.hasError)
                Padding(
                  padding: const EdgeInsets.only(top: 6, left: 12),
                  child: Text(
                    state.errorText!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
            ],
          ),
        );
    }
  }

  Widget _choice<T>(ChoiceSpec<T> field) => DropdownButtonFormField<T?>(
    initialValue: _values[field.key] as T?,
    isExpanded: true,
    decoration: InputDecoration(labelText: field.label),
    items: [
      if (!field.required) DropdownMenuItem<T?>(child: Text(field.noneLabel)),
      for (final option in field.options.entries)
        DropdownMenuItem<T?>(
          value: option.key,
          child: Text(option.value, overflow: TextOverflow.ellipsis),
        ),
    ],
    validator: (value) => field.required && value == null ? 'Required' : null,
    onChanged: (value) => setState(() => _values[field.key] = value),
  );
}
