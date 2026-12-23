import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../app/app_services.dart';
import '../../../core/money.dart';
import '../../../shared/widgets/visuals.dart';
import '../domain/bank_account.dart';
import '../domain/billing_cycle.dart';
import '../domain/credit_card.dart';
import '../domain/instrument_identifier.dart';
import 'bank_selector.dart';
import 'accounts_cubit.dart';
import 'instrument_preview.dart';
import 'instrument_setup_cubit.dart';
import 'sensitive_identifier_input.dart';

/// Opens the card-first setup for a new bank account or credit card, or for
/// editing [account] or [card].
Future<void> openInstrumentSetup(
  BuildContext context, {
  required InstrumentKind kind,
  BankAccount? account,
  CreditCard? card,
}) {
  final services = context.read<AppServices>();
  return Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => BlocProvider(
        create: (_) => switch (kind) {
          InstrumentKind.bankAccount =>
            account == null
                ? InstrumentSetupCubit.newBankAccount(services)
                : InstrumentSetupCubit.editAccount(services, account),
          InstrumentKind.creditCard =>
            card == null
                ? InstrumentSetupCubit.newCreditCard(services)
                : InstrumentSetupCubit.editCard(services, card),
        },
        child: const _SetupView(),
      ),
    ),
  );
}

class _SetupView extends StatefulWidget {
  const _SetupView();

  @override
  State<_SetupView> createState() => _SetupViewState();
}

class _SetupViewState extends State<_SetupView>
    with SingleTickerProviderStateMixin {
  final _number = SensitiveIdentifierController();
  late final AnimationController _settle = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 750),
  );
  bool _nameFocused = false;

  @override
  void dispose() {
    _settle.dispose();
    super.dispose();
  }

  InstrumentSetupCubit get _cubit => context.read<InstrumentSetupCubit>();

  void _onSaved() {
    HapticFeedback.mediumImpact();
    if (MediaQuery.disableAnimationsOf(context)) {
      _settle.duration = Duration.zero;
    }
    _settle.forward().whenComplete(() {
      if (mounted) Navigator.of(context).pop();
    });
  }

  void _primary(InstrumentDraft draft) {
    FocusManager.instance.primaryFocus?.unfocus();
    if (draft.step == SetupStep.number && !_number.commit()) return;
    if (draft.step == SetupStep.review) {
      _cubit.save();
    } else if (draft.isEditing) {
      _cubit.done();
    } else {
      _cubit.next();
    }
  }

  void _advanceIfValid() {
    final draft = _cubit.state;
    if (draft.problemAt(draft.step) != null) return;
    if (draft.isEditing) {
      _cubit.done();
    } else {
      _cubit.next();
    }
  }

  void _back(InstrumentDraft draft) {
    if (draft.isEditing) {
      draft.step == SetupStep.review
          ? Navigator.of(context).pop()
          : _cubit.goTo(SetupStep.review);
    } else if (!_cubit.back()) {
      Navigator.of(context).pop();
    }
  }

  InstrumentField? _focusOf(InstrumentDraft draft) => switch (draft.step) {
    SetupStep.institution =>
      _nameFocused ? InstrumentField.name : InstrumentField.institution,
    SetupStep.number => InstrumentField.number,
    SetupStep.accountType => InstrumentField.type,
    SetupStep.amount => InstrumentField.amount,
    SetupStep.billing => InstrumentField.billing,
    SetupStep.review => null,
  };

  Widget _preview(InstrumentDraft draft) {
    final scheme = Theme.of(context).colorScheme;
    return AnimatedBuilder(
      animation: _settle,
      builder: (context, child) {
        final t = Curves.easeOutBack.transform(_settle.value);
        return Stack(
          alignment: Alignment.center,
          children: [
            Transform.translate(
              offset: Offset(0, 10 * math.sin(_settle.value * math.pi)),
              child: Transform.scale(
                scale: 1 - 0.07 * math.sin(_settle.value * math.pi),
                child: child,
              ),
            ),
            if (_settle.value > 0)
              Transform.scale(
                scale: t.clamp(0.0, 1.2),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: scheme.primary,
                    borderRadius: BorderRadius.circular(40),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.check_rounded, color: scheme.onPrimary),
                      const SizedBox(width: 8),
                      Text(
                        'Saved',
                        style: TextStyle(
                          color: scheme.onPrimary,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
      child: FinancialInstrumentPreview(
        data: InstrumentPreviewData.ofDraft(draft),
        focus: _focusOf(draft),
        flippable: true,
        showBack: draft.step == SetupStep.billing,
        animateEntrance: true,
      ),
    );
  }

  Widget _step(InstrumentDraft draft) => switch (draft.step) {
    SetupStep.institution => _InstitutionStep(
      draft: draft,
      onNameFocus: (focused) => setState(() => _nameFocused = focused),
      onSubmitted: () => _primary(draft),
      onComplete: _advanceIfValid,
    ),
    SetupStep.number => SensitiveIdentifierInput(
      controller: _number,
      kind: draft.kind,
      identifier: draft.identifier,
      bankName: draft.institution,
      onChanged: _cubit.setIdentifier,
      onAccepted: _advanceIfValid,
    ),
    SetupStep.accountType => _AccountTypeStep(
      draft: draft,
      onComplete: _advanceIfValid,
    ),
    SetupStep.amount => _AmountStep(draft: draft, onComplete: _advanceIfValid),
    SetupStep.billing => _BillingStep(
      draft: draft,
      onComplete: _advanceIfValid,
    ),
    SetupStep.review => _ReviewStep(draft: draft),
  };

  static (String, String?) _prompt(InstrumentDraft draft) =>
      switch (draft.step) {
        SetupStep.institution when draft.isBank => (
          'Which bank is this account with?',
          'Pick one or type its name.',
        ),
        SetupStep.institution => (
          'Who issued the card, and what do you call it?',
          'For example ICICI and Amazon Pay.',
        ),
        SetupStep.number when draft.isBank => (
          'What is the account number?',
          'The last 4 digits are enough to match your alerts.',
        ),
        SetupStep.number => (
          'What is the card number?',
          'The last 4 digits are enough. Never enter a CVV or PIN.',
        ),
        SetupStep.accountType => ('What kind of account is it?', null),
        SetupStep.amount when draft.isBank => (
          'What is the balance right now?',
          null,
        ),
        SetupStep.amount => (
          'How much do you currently owe on this card?',
          'This is what you owe, not the credit limit.',
        ),
        SetupStep.billing => (
          'When does the card bill?',
          'Pick the statement day, then the day payment is due.',
        ),
        SetupStep.review => (
          draft.isEditing ? 'Change what you need' : 'Does this look right?',
          draft.isEditing ? 'Tap the pencil next to a detail.' : null,
        ),
      };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final still = MediaQuery.disableAnimationsOf(context);
    final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
    return BlocConsumer<InstrumentSetupCubit, InstrumentDraft>(
      listenWhen: (before, after) =>
          before.status != after.status && after.status == SetupStatus.saved,
      listener: (context, _) => _onSaved(),
      builder: (context, draft) {
        final (prompt, hint) = _prompt(draft);
        final busy = draft.status != SetupStatus.editing;
        final steps = draft.steps;
        final progress = _Progress(
          count: steps.length,
          index: steps.indexOf(draft.step),
        );
        final content = AnimatedSwitcher(
          duration: still ? Duration.zero : const Duration(milliseconds: 260),
          switchInCurve: Curves.easeOut,
          transitionBuilder: (child, animation) => FadeTransition(
            opacity: animation,
            child: SlideTransition(
              position: Tween(
                begin: const Offset(0.04, 0),
                end: Offset.zero,
              ).animate(animation),
              child: child,
            ),
          ),
          layoutBuilder: (current, previous) => Stack(
            alignment: Alignment.topCenter,
            children: [...previous, ?current],
          ),
          child: Column(
            key: ValueKey(draft.step),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Semantics(
                header: true,
                child: Text(prompt, style: theme.textTheme.titleLarge),
              ),
              if (hint != null) ...[
                const SizedBox(height: 4),
                Text(
                  hint,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
              const SizedBox(height: 16),
              _step(draft),
            ],
          ),
        );
        final error = draft.error;
        final controls = Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (error != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Semantics(
                  liveRegion: true,
                  child: Row(
                    children: [
                      Icon(
                        Icons.error_outline_rounded,
                        size: 18,
                        color: theme.colorScheme.error,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          error,
                          style: TextStyle(color: theme.colorScheme.error),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            Row(
              children: [
                TextButton(
                  onPressed: busy ? null : () => _back(draft),
                  child: Text(
                    draft.isEditing && draft.step == SetupStep.review
                        ? 'Cancel'
                        : 'Back',
                  ),
                ),
                const Spacer(),
                FilledButton(
                  onPressed: busy ? null : () => _primary(draft),
                  child: Text(
                    draft.step == SetupStep.review
                        ? 'Save'
                        : draft.isEditing
                        ? 'Done'
                        : 'Continue',
                  ),
                ),
              ],
            ),
          ],
        );
        return PopScope(
          canPop: false,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop && !busy) _back(draft);
          },
          child: Scaffold(
            appBar: AppBar(
              leading: IconButton(
                tooltip: 'Close',
                icon: const Icon(Icons.close_rounded),
                onPressed: busy ? null : () => Navigator.of(context).pop(),
              ),
              title: Text(
                '${draft.isEditing ? 'Edit' : 'Add'} '
                '${draft.isBank ? 'bank account' : 'credit card'}',
              ),
            ),
            body: SafeArea(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  if (constraints.maxWidth >= 840) {
                    return Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 1040),
                        child: Row(
                          children: [
                            Expanded(
                              child: Padding(
                                padding: const EdgeInsets.all(32),
                                child: Center(
                                  child: ConstrainedBox(
                                    constraints: const BoxConstraints(
                                      maxWidth: 440,
                                    ),
                                    child: _preview(draft),
                                  ),
                                ),
                              ),
                            ),
                            Expanded(
                              child: Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  8,
                                  16,
                                  32,
                                  24,
                                ),
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    progress,
                                    const SizedBox(height: 24),
                                    Expanded(
                                      child: SingleChildScrollView(
                                        child: content,
                                      ),
                                    ),
                                    const SizedBox(height: 12),
                                    controls,
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  }
                  // With the keyboard up the card shrinks but stays in view.
                  final previewHeight = keyboardOpen
                      ? math.min(108.0, constraints.maxHeight * 0.26)
                      : math.min(224.0, constraints.maxHeight * 0.3);
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
                        child: progress,
                      ),
                      AnimatedContainer(
                        duration: still
                            ? Duration.zero
                            : const Duration(milliseconds: 220),
                        curve: Curves.easeOut,
                        height: previewHeight,
                        padding: const EdgeInsets.fromLTRB(20, 12, 20, 14),
                        alignment: Alignment.center,
                        child: _preview(draft),
                      ),
                      Expanded(
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                          child: content,
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(12, 0, 20, 12),
                        child: controls,
                      ),
                    ],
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

class _Progress extends StatelessWidget {
  const _Progress({required this.count, required this.index});

  final int count;
  final int index;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      label: 'Step ${index + 1} of $count',
      child: Row(
        children: [
          for (var i = 0; i < count; i++)
            Expanded(
              child: AnimatedContainer(
                duration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : const Duration(milliseconds: 260),
                height: 4,
                margin: const EdgeInsets.symmetric(horizontal: 2),
                decoration: BoxDecoration(
                  color: i <= index
                      ? scheme.primary
                      : scheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _InstitutionStep extends StatefulWidget {
  const _InstitutionStep({
    required this.draft,
    required this.onNameFocus,
    required this.onSubmitted,
    required this.onComplete,
  });

  final InstrumentDraft draft;
  final ValueChanged<bool> onNameFocus;
  final VoidCallback onSubmitted;
  final VoidCallback onComplete;

  @override
  State<_InstitutionStep> createState() => _InstitutionStepState();
}

class _InstitutionStepState extends State<_InstitutionStep> {
  late final _name = TextEditingController(text: widget.draft.cardName);

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _pick(String name, String code) {
    context.read<InstrumentSetupCubit>().selectInstitution(name, code: code);
    if (!widget.draft.isBank && widget.draft.cardName.isEmpty) return;
    widget.onComplete();
  }

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<InstrumentSetupCubit>();
    final draft = widget.draft;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        BankSelector(
          label: draft.isBank ? 'Bank' : 'Issuer',
          selectedName: draft.institution,
          selectedCode: draft.institutionCode,
          onSelected: _pick,
        ),
        if (draft.isBank && !draft.isEditing) ...[
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerLeft,
            child: ChoiceChip(
              avatar: const Icon(Icons.payments_rounded, size: 18),
              label: const Text('Cash on hand'),
              selected: draft.isCash,
              onSelected: (_) {
                HapticFeedback.selectionClick();
                cubit.chooseCash();
                widget.onComplete();
              },
            ),
          ),
        ],
        if (!draft.isBank) ...[
          const SizedBox(height: 14),
          Focus(
            onFocusChange: widget.onNameFocus,
            child: TextField(
              controller: _name,
              textCapitalization: TextCapitalization.words,
              textInputAction: TextInputAction.done,
              decoration: const InputDecoration(
                labelText: 'Card name',
                hintText: 'For example Millennia',
              ),
              onChanged: cubit.setCardName,
              onSubmitted: (_) => widget.onSubmitted(),
            ),
          ),
        ],
      ],
    );
  }
}

class _AccountTypeStep extends StatelessWidget {
  const _AccountTypeStep({required this.draft, required this.onComplete});

  final InstrumentDraft draft;
  final VoidCallback onComplete;

  static const Map<AccountKind, String> _descriptions = {
    AccountKind.savings: 'Money you set aside',
    AccountKind.current: 'Everyday or business',
    AccountKind.cashWallet: 'Notes and coins',
    AccountKind.salary: 'Where your pay lands',
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final still = MediaQuery.disableAnimationsOf(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        const gap = 10.0;
        final width = (constraints.maxWidth - gap) / 2;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final kind in _descriptions.keys)
              SizedBox(
                width: width,
                child: Semantics(
                  button: true,
                  selected: draft.accountKind == kind,
                  child: Material(
                    type: MaterialType.transparency,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(18),
                      onTap: () {
                        HapticFeedback.selectionClick();
                        context.read<InstrumentSetupCubit>().selectAccountType(
                          kind,
                        );
                        onComplete();
                      },
                      child: AnimatedContainer(
                        duration: still
                            ? Duration.zero
                            : const Duration(milliseconds: 220),
                        curve: Curves.easeOut,
                        constraints: const BoxConstraints(minHeight: 96),
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: draft.accountKind == kind
                              ? scheme.primaryContainer
                              : scheme.surfaceContainerLow,
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(
                            width: 2,
                            color: draft.accountKind == kind
                                ? scheme.primary
                                : Colors.transparent,
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Icon(accountKindIcon(kind), size: 28),
                                const Spacer(),
                                AnimatedScale(
                                  scale: draft.accountKind == kind ? 1 : 0,
                                  duration: still
                                      ? Duration.zero
                                      : const Duration(milliseconds: 220),
                                  curve: Curves.easeOutBack,
                                  child: Icon(
                                    Icons.check_circle_rounded,
                                    color: scheme.primary,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Text(kind.label, style: theme.textTheme.titleSmall),
                            Text(
                              _descriptions[kind]!,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// Groups digits as they are typed and keeps the caret where it was.
class _AmountFormatter extends TextInputFormatter {
  const _AmountFormatter(this.currency);

  final String currency;

  static int _significant(String text) => text.replaceAll(',', '').length;

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    var text = newValue.text.replaceAll(RegExp(r'[^0-9.]'), '');
    final caret = newValue.selection.end.clamp(0, newValue.text.length);
    final afterCaret = _significant(
      newValue.text.substring(caret).replaceAll(RegExp(r'[^0-9.,]'), ''),
    );
    final dot = text.indexOf('.');
    if (dot >= 0) {
      final digits = Money.minorDigits(currency);
      final fraction = text.substring(dot + 1).replaceAll('.', '');
      text = digits == 0
          ? text.substring(0, dot)
          : '${text.substring(0, dot)}.'
                '${fraction.length > digits ? fraction.substring(0, digits) : fraction}';
    }
    final grouped = Money.groupInput(text, currency);
    var offset = grouped.length;
    for (var left = afterCaret; left > 0 && offset > 0; offset--) {
      if (grouped[offset - 1] != ',') left--;
    }
    return TextEditingValue(
      text: grouped,
      selection: TextSelection.collapsed(offset: offset),
    );
  }
}

/// An amount field that reports whole minor units, or null when empty or
/// not an amount.
class _MoneyField extends StatelessWidget {
  const _MoneyField({
    required this.controller,
    required this.currency,
    required this.label,
    required this.onChanged,
    required this.onSubmitted,
    this.large = false,
    this.autofocus = false,
  });

  final TextEditingController controller;
  final String currency;
  final String label;
  final ValueChanged<int?> onChanged;
  final VoidCallback onSubmitted;
  final bool large;
  final bool autofocus;

  @override
  Widget build(BuildContext context) => TextField(
    controller: controller,
    autofocus: autofocus,
    keyboardType: const TextInputType.numberWithOptions(decimal: true),
    inputFormatters: [_AmountFormatter(currency)],
    style: large
        ? Theme.of(
            context,
          ).textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w600)
        : null,
    decoration: InputDecoration(
      labelText: label,
      prefixText: Money.symbol(currency),
    ),
    onChanged: (text) =>
        onChanged(Money.tryParseMinorExact(text, currency: currency)),
    textInputAction: TextInputAction.done,
    onSubmitted: (_) => onSubmitted(),
  );
}

class _AmountStep extends StatefulWidget {
  const _AmountStep({required this.draft, required this.onComplete});

  final InstrumentDraft draft;
  final VoidCallback onComplete;

  @override
  State<_AmountStep> createState() => _AmountStepState();
}

class _AmountStepState extends State<_AmountStep> {
  Timer? _amountPause;
  late final _amount = TextEditingController(text: _text(_draft.amountMinor));
  late final _limit = TextEditingController(
    text: _text(_draft.creditLimitMinor),
  );
  late bool _showLimit = _draft.creditLimitMinor != null;

  InstrumentDraft get _draft => widget.draft;

  String _text(int? minor) =>
      minor == null ? '' : Money.inputText(minor, _draft.currency);

  @override
  void dispose() {
    _amountPause?.cancel();
    _amount.dispose();
    _limit.dispose();
    super.dispose();
  }

  void _amountChanged(int? amountMinor) {
    final cubit = context.read<InstrumentSetupCubit>();
    cubit.setAmount(amountMinor);
    _amountPause?.cancel();
    if (amountMinor == null) return;
    _amountPause = Timer(const Duration(milliseconds: 700), () {
      if (mounted && cubit.state.step == SetupStep.amount) {
        widget.onComplete();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<InstrumentSetupCubit>();
    final draft = _draft;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!draft.isEditing) ...[
          DropdownButtonFormField<String>(
            initialValue: draft.currency,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Currency'),
            items: [
              for (final option in supportedCurrencies.entries)
                DropdownMenuItem(value: option.key, child: Text(option.value)),
            ],
            onChanged: (currency) {
              if (currency != null) cubit.setCurrency(currency);
            },
          ),
          const SizedBox(height: 12),
        ],
        _MoneyField(
          controller: _amount,
          currency: draft.currency,
          label: draft.isBank ? 'Current balance' : 'Amount currently owed',
          large: true,
          autofocus: draft.amountMinor == null,
          onChanged: _amountChanged,
          onSubmitted: widget.onComplete,
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          children: [
            for (final (status, label) in const [
              (BalanceStatus.known, 'Exact'),
              (BalanceStatus.estimated, 'Roughly'),
              (BalanceStatus.unknown, 'Not sure yet'),
            ])
              ChoiceChip(
                label: Text(label),
                selected: draft.balanceStatus == status,
                onSelected: (_) {
                  HapticFeedback.selectionClick();
                  _amountPause?.cancel();
                  if (status == BalanceStatus.unknown) _amount.clear();
                  cubit.setBalanceStatus(status);
                  if (status == BalanceStatus.unknown ||
                      cubit.state.amountMinor != null) {
                    widget.onComplete();
                  }
                },
              ),
          ],
        ),
        if (draft.balanceStatus == BalanceStatus.unknown)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              'You can add it later. Until then it is left out of your totals.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        if (!draft.isBank) ...[
          const SizedBox(height: 8),
          if (_showLimit)
            _MoneyField(
              controller: _limit,
              currency: draft.currency,
              label: 'Credit limit (optional)',
              onChanged: cubit.setCreditLimit,
              onSubmitted: widget.onComplete,
            )
          else
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () => setState(() => _showLimit = true),
                icon: const Icon(Icons.add_rounded),
                label: const Text('Add credit limit'),
              ),
            ),
        ],
      ],
    );
  }
}

class _BillingStep extends StatefulWidget {
  const _BillingStep({required this.draft, required this.onComplete});

  final InstrumentDraft draft;
  final VoidCallback onComplete;

  @override
  State<_BillingStep> createState() => _BillingStepState();
}

class _BillingStepState extends State<_BillingStep> {
  late bool _pickingDue =
      widget.draft.billing.statementDay != null &&
      widget.draft.billing.paymentDueDay == null;

  BillingCycleDetails get _billing => widget.draft.billing;

  void _set({int? statementDay, int? paymentDueDay, DateTime? nextDue}) =>
      context.read<InstrumentSetupCubit>().setBilling(
        BillingCycleDetails(
          statementDay: statementDay ?? _billing.statementDay,
          paymentDueDay: paymentDueDay ?? _billing.paymentDueDay,
          nextPaymentDueDate: nextDue ?? _billing.nextPaymentDueDate,
          cycleStartDate: _billing.cycleStartDate,
          cycleEndDate: _billing.cycleEndDate,
        ),
      );

  void _pickDay(int day) {
    HapticFeedback.selectionClick();
    if (_pickingDue) {
      _set(paymentDueDay: day);
      widget.onComplete();
    } else {
      _set(statementDay: day);
      setState(() => _pickingDue = true);
    }
  }

  Future<void> _pickNextDue() async {
    final today = context.read<AppServices>().localNow;
    final picked = await showDatePicker(
      context: context,
      initialDate: _billing.nextPaymentDueDate ?? today,
      firstDate: today,
      lastDate: DateTime(today.year + 1, today.month, today.day),
      helpText: 'Next payment due',
    );
    if (picked == null || !mounted) return;
    _set(nextDue: DateTime.utc(picked.year, picked.month, picked.day));
  }

  static String _ordinal(int day) {
    final suffix = day >= 11 && day <= 13
        ? 'th'
        : switch (day % 10) {
            1 => 'st',
            2 => 'nd',
            3 => 'rd',
            _ => 'th',
          };
    return '$day$suffix';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final billing = _billing;
    final selected = _pickingDue ? billing.paymentDueDay : billing.statementDay;
    final nextDue = billing.nextPaymentDueDate;
    final gap = billing.daysToPay;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SegmentedButton<bool>(
          showSelectedIcon: false,
          segments: [
            ButtonSegment(
              value: false,
              icon: const Icon(Icons.receipt_long_outlined),
              label: Text(
                billing.statementDay == null
                    ? 'Statement day'
                    : 'Statement · ${_ordinal(billing.statementDay!)}',
              ),
            ),
            ButtonSegment(
              value: true,
              icon: const Icon(Icons.event_available_outlined),
              label: Text(
                billing.paymentDueDay == null
                    ? 'Due day'
                    : 'Due · ${_ordinal(billing.paymentDueDay!)}',
              ),
            ),
          ],
          selected: {_pickingDue},
          onSelectionChanged: (selection) =>
              setState(() => _pickingDue = selection.single),
        ),
        const SizedBox(height: 12),
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 380),
            child: GridView.count(
              crossAxisCount: 7,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              mainAxisSpacing: 4,
              crossAxisSpacing: 4,
              children: [
                for (var day = 1; day <= 31; day++)
                  Semantics(
                    button: true,
                    selected: day == selected,
                    label:
                        '${_pickingDue ? 'Payment due' : 'Statement'} '
                        'day $day',
                    excludeSemantics: true,
                    child: Material(
                      color: day == selected
                          ? scheme.primary
                          : scheme.surfaceContainerLow,
                      shape: const CircleBorder(),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: () => _pickDay(day),
                        child: Center(
                          child: FittedBox(
                            child: Text(
                              '$day',
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: day == selected
                                    ? scheme.onPrimary
                                    : scheme.onSurface,
                                fontWeight: day == selected
                                    ? FontWeight.w700
                                    : FontWeight.w400,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        _Timeline(
          start: billing.statementDay == null
              ? 'Statement'
              : 'Statement\n${_ordinal(billing.statementDay!)}',
          end: billing.paymentDueDay == null
              ? 'Payment due'
              : 'Payment due\n${_ordinal(billing.paymentDueDay!)}',
          middle: gap == null ? '' : 'about $gap days to pay',
          startSet: billing.statementDay != null,
          endSet: billing.paymentDueDay != null,
        ),
        if ((billing.statementDay ?? 0) > 28 ||
            (billing.paymentDueDay ?? 0) > 28)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              'In shorter months the last day of the month is used.',
              style: theme.textTheme.bodySmall,
            ),
          ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (nextDue == null)
              TextButton.icon(
                onPressed: _pickNextDue,
                icon: const Icon(Icons.calendar_today_outlined),
                label: const Text('Add the next due date'),
              )
            else
              InputChip(
                avatar: const Icon(Icons.calendar_today_outlined, size: 18),
                label: Text('Next due ${formatDate(nextDue, Duration.zero)}'),
                onPressed: _pickNextDue,
                deleteButtonTooltipMessage: 'Remove the next due date',
                onDeleted: () =>
                    context.read<InstrumentSetupCubit>().setBilling(
                      BillingCycleDetails(
                        statementDay: billing.statementDay,
                        paymentDueDay: billing.paymentDueDay,
                        cycleStartDate: billing.cycleStartDate,
                        cycleEndDate: billing.cycleEndDate,
                      ),
                    ),
              ),
            TextButton(
              onPressed: context.read<InstrumentSetupCubit>().deferBilling,
              child: const Text("I'll configure this later"),
            ),
          ],
        ),
      ],
    );
  }
}

/// Statement and due date as two points on a line.
class _Timeline extends StatelessWidget {
  const _Timeline({
    required this.start,
    required this.end,
    required this.middle,
    required this.startSet,
    required this.endSet,
  });

  final String start;
  final String end;
  final String middle;
  final bool startSet;
  final bool endSet;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    Widget dot(bool set) => AnimatedContainer(
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 220),
      width: 14,
      height: 14,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: set ? scheme.primary : Colors.transparent,
        border: Border.all(color: scheme.primary, width: 2),
      ),
    );
    return Semantics(
      container: true,
      label: [
        start,
        end,
        middle,
      ].where((part) => part.isNotEmpty).join(', ').replaceAll('\n', ' '),
      child: ExcludeSemantics(
        child: Column(
          children: [
            Row(
              children: [
                dot(startSet),
                Expanded(
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      Divider(color: scheme.outlineVariant, thickness: 2),
                      if (middle.isNotEmpty)
                        Container(
                          color: scheme.surface,
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          child: Text(middle, style: theme.textTheme.bodySmall),
                        ),
                    ],
                  ),
                ),
                dot(endSet),
              ],
            ),
            const SizedBox(height: 4),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Text(start, style: theme.textTheme.labelMedium),
                ),
                Expanded(
                  child: Text(
                    end,
                    textAlign: TextAlign.end,
                    style: theme.textTheme.labelMedium,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _ReviewStep extends StatelessWidget {
  const _ReviewStep({required this.draft});

  final InstrumentDraft draft;

  static String billingSummary(BillingCycleDetails billing) {
    if (!billing.isConfigured) return 'Set up later';
    return 'Statement on day ${billing.statementDay}, '
        'due on day ${billing.paymentDueDay}';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final amount = switch (draft.balanceStatus) {
      BalanceStatus.unknown => 'Not set yet',
      BalanceStatus.estimated =>
        '${Money.format(draft.amountMinor ?? 0, draft.currency)} (estimated)',
      BalanceStatus.known => Money.format(
        draft.amountMinor ?? 0,
        draft.currency,
      ),
    };
    final limit = draft.creditLimitMinor;
    final rows = <(String, String, SetupStep)>[
      if (draft.isBank)
        (
          'Bank',
          draft.institution.isEmpty ? 'Cash on hand' : draft.institution,
          SetupStep.institution,
        )
      else ...[
        ('Issuer', draft.institution, SetupStep.institution),
        ('Card name', draft.cardName, SetupStep.institution),
      ],
      if (draft.applies(SetupStep.number))
        (
          draft.isBank ? 'Account number' : 'Card number',
          draft.identifier?.masked ?? 'Missing',
          SetupStep.number,
        ),
      if (draft.isBank)
        ('Type', draft.accountKind?.label ?? 'Missing', SetupStep.accountType),
      (draft.isBank ? 'Balance' : 'Owed', amount, SetupStep.amount),
      if (!draft.isBank && limit != null)
        ('Credit limit', Money.format(limit, draft.currency), SetupStep.amount),
      if (!draft.isBank)
        ('Billing cycle', billingSummary(draft.billing), SetupStep.billing),
    ];
    return Column(
      children: [
        for (final (label, value, step) in rows)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        label,
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      Text(value, style: theme.textTheme.bodyLarge),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Edit ${label.toLowerCase()}',
                  icon: const Icon(Icons.edit_outlined),
                  onPressed: () =>
                      context.read<InstrumentSetupCubit>().goTo(step),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
