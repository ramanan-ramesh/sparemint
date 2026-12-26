import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../app/app_services.dart';
import '../domain/bank_account.dart';
import '../domain/credit_card.dart';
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
    unawaited(HapticFeedback.mediumImpact());
    if (MediaQuery.disableAnimationsOf(context)) {
      _settle.duration = Duration.zero;
    }
    unawaited(
      _settle.forward().whenComplete(() {
        if (mounted) Navigator.of(context).pop();
      }),
    );
  }

  void _primary(InstrumentDraft draft) {
    FocusManager.instance.primaryFocus?.unfocus();
    if (draft.step == SetupStep.number && !_number.commit()) return;
    if (draft.step == SetupStep.review) {
      unawaited(_cubit.save());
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
                unawaited(HapticFeedback.selectionClick());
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
                        unawaited(HapticFeedback.selectionClick());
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

class _ReviewStep extends StatelessWidget {
  const _ReviewStep({required this.draft});

  final InstrumentDraft draft;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cubit = context.read<InstrumentSetupCubit>();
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
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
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
                  onPressed: () => cubit.goTo(step),
                ),
              ],
            ),
          ),
        // The currency is chosen once, when the instrument is added.
        if (!draft.isEditing) ...[
          const SizedBox(height: 10),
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
        ],
      ],
    );
  }
}
