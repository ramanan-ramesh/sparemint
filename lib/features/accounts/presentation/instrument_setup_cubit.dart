import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../app/app_services.dart';
import '../../../core/money.dart';
import '../domain/bank_account.dart';
import '../domain/billing_cycle.dart';
import '../domain/credit_card.dart';
import '../domain/instrument_identifier.dart';

enum InstrumentKind { bankAccount, creditCard }

enum SetupStep { institution, number, accountType, amount, billing, review }

enum SetupStatus { editing, saving, saved }

const Object _keep = Object();

/// What the user has entered so far for a bank account or credit card.
/// Only the sanitised [identifier] is ever held here, never a full number.
class InstrumentDraft extends Equatable {
  const InstrumentDraft({
    required this.kind,
    required this.step,
    this.editingId,
    this.institution = '',
    this.institutionCode = '',
    this.cardName = '',
    this.identifier,
    this.accountKind,
    this.currency = Money.defaultCurrency,
    this.amountMinor,
    this.balanceStatus = BalanceStatus.known,
    this.creditLimitMinor,
    this.billing = const BillingCycleDetails(),
    this.billingDeferred = false,
    this.status = SetupStatus.editing,
    this.error,
  });

  final InstrumentKind kind;
  final SetupStep step;

  /// The id of the instrument being edited, or null for a new one.
  final String? editingId;

  /// Bank name or card issuer.
  final String institution;

  /// Catalogue code of the bank; empty for a name typed in by hand.
  final String institutionCode;
  final String cardName;
  final InstrumentIdentifier? identifier;
  final AccountKind? accountKind;
  final String currency;

  /// Balance of an account or amount owed on a card; null while not given.
  final int? amountMinor;
  final BalanceStatus balanceStatus;
  final int? creditLimitMinor;
  final BillingCycleDetails billing;

  /// The user chose to set the billing cycle up later.
  final bool billingDeferred;
  final SetupStatus status;

  /// Why the last attempt to continue or save did not go through.
  final String? error;

  bool get isBank => kind == InstrumentKind.bankAccount;

  bool get isEditing => editingId != null;

  /// Cash kept on hand has neither a bank nor a number.
  bool get isCash => isBank && accountKind == AccountKind.cashWallet;

  List<SetupStep> get steps => isBank
      ? const [
          SetupStep.institution,
          SetupStep.number,
          SetupStep.accountType,
          SetupStep.amount,
          SetupStep.review,
        ]
      : const [
          SetupStep.institution,
          SetupStep.number,
          SetupStep.amount,
          SetupStep.billing,
          SetupStep.review,
        ];

  bool applies(SetupStep step) =>
      !(step == SetupStep.number && isCash && identifier == null);

  /// What is still missing at [step], or null when it is complete.
  String? problemAt(SetupStep step) => switch (step) {
    SetupStep.institution when isBank =>
      institution.trim().isEmpty && !isCash ? 'Choose your bank.' : null,
    SetupStep.institution =>
      institution.trim().isEmpty
          ? 'Choose who issued the card.'
          : cardName.trim().isEmpty
          ? 'Give the card a name.'
          : null,
    SetupStep.number =>
      identifier == null && !isCash
          ? isBank
                ? 'Enter the account number or its last 4 digits.'
                : 'Enter the card number or its last 4 digits.'
          : null,
    SetupStep.accountType =>
      accountKind == null ? 'Choose the type of account.' : null,
    SetupStep.amount =>
      balanceStatus != BalanceStatus.unknown && amountMinor == null
          ? 'Enter an amount, or choose "Not sure yet".'
          : null,
    SetupStep.billing =>
      !billing.isConfigured &&
              !billingDeferred &&
              (billing.statementDay != null || billing.paymentDueDay != null)
          ? 'Pick both days, or set this up later.'
          : null,
    SetupStep.review => null,
  };

  InstrumentDraft copyWith({
    SetupStep? step,
    String? institution,
    String? institutionCode,
    String? cardName,
    Object? identifier = _keep,
    Object? accountKind = _keep,
    String? currency,
    Object? amountMinor = _keep,
    BalanceStatus? balanceStatus,
    Object? creditLimitMinor = _keep,
    BillingCycleDetails? billing,
    bool? billingDeferred,
    SetupStatus? status,
    String? error,
  }) => InstrumentDraft(
    kind: kind,
    editingId: editingId,
    step: step ?? this.step,
    institution: institution ?? this.institution,
    institutionCode: institutionCode ?? this.institutionCode,
    cardName: cardName ?? this.cardName,
    identifier: identical(identifier, _keep)
        ? this.identifier
        : identifier as InstrumentIdentifier?,
    accountKind: identical(accountKind, _keep)
        ? this.accountKind
        : accountKind as AccountKind?,
    currency: currency ?? this.currency,
    amountMinor: identical(amountMinor, _keep)
        ? this.amountMinor
        : amountMinor as int?,
    balanceStatus: balanceStatus ?? this.balanceStatus,
    creditLimitMinor: identical(creditLimitMinor, _keep)
        ? this.creditLimitMinor
        : creditLimitMinor as int?,
    billing: billing ?? this.billing,
    billingDeferred: billingDeferred ?? this.billingDeferred,
    status: status ?? this.status,
    // An error describes one attempt; any further change clears it.
    error: error,
  );

  @override
  List<Object?> get props => [
    kind,
    step,
    editingId,
    institution,
    institutionCode,
    cardName,
    identifier,
    accountKind,
    currency,
    amountMinor,
    balanceStatus,
    creditLimitMinor,
    billing,
    billingDeferred,
    status,
    error,
  ];
}

/// Drives the step-by-step setup of a bank account or credit card, for new
/// instruments and for editing existing ones.
class InstrumentSetupCubit extends Cubit<InstrumentDraft> {
  InstrumentSetupCubit.newBankAccount(AppServices services)
    : this._(
        services,
        const InstrumentDraft(
          kind: InstrumentKind.bankAccount,
          step: SetupStep.institution,
        ),
      );

  InstrumentSetupCubit.newCreditCard(AppServices services)
    : this._(
        services,
        const InstrumentDraft(
          kind: InstrumentKind.creditCard,
          step: SetupStep.institution,
        ),
      );

  /// Editing opens on the review step, from which any detail can be changed.
  InstrumentSetupCubit.editAccount(AppServices services, BankAccount account)
    : this._(services, _draftOfAccount(account), account);

  InstrumentSetupCubit.editCard(AppServices services, CreditCard card)
    : this._(services, _draftOfCard(card), null, card);

  InstrumentSetupCubit._(
    this._services,
    this._original, [
    this._account,
    this._card,
  ]) : super(_original);

  final AppServices _services;
  final BankAccount? _account;
  final CreditCard? _card;

  /// The draft the setup opened with; an edit saves only what differs.
  final InstrumentDraft _original;

  static InstrumentDraft _draftOfAccount(BankAccount account) =>
      InstrumentDraft(
        kind: InstrumentKind.bankAccount,
        step: SetupStep.review,
        editingId: account.id,
        institution: account.institution,
        institutionCode: account.institutionCode,
        identifier: account.identifier,
        accountKind: account.kind,
        currency: account.currency,
        amountMinor: account.hasKnownBalance ? account.balanceMinor : null,
        balanceStatus: account.balanceStatus,
      );

  static InstrumentDraft _draftOfCard(CreditCard card) => InstrumentDraft(
    kind: InstrumentKind.creditCard,
    step: SetupStep.review,
    editingId: card.id,
    institution: card.issuer,
    institutionCode: card.issuerCode,
    cardName: card.name,
    identifier: card.identifier,
    currency: card.currency,
    amountMinor: card.hasKnownBalance ? card.outstandingMinor : null,
    balanceStatus: card.balanceStatus,
    creditLimitMinor: card.creditLimitMinor,
    billing: card.billingCycle,
    billingDeferred: !card.billingCycle.isConfigured,
  );

  bool get _locked => state.status != SetupStatus.editing;

  void _change(InstrumentDraft draft) {
    if (!_locked) emit(draft);
  }

  /// [code] is the catalogue code, left empty for a name typed in by hand.
  void selectInstitution(String name, {String code = ''}) {
    final picked = name.trim();
    _change(
      state.copyWith(
        institution: picked,
        institutionCode: code,
        // Naming a bank means this is not the cash kept on hand.
        accountKind: state.isCash && picked.isNotEmpty && !state.isEditing
            ? null
            : _keep,
      ),
    );
  }

  /// Cash kept on hand: no bank and no number.
  void chooseCash() => _change(
    state.copyWith(
      institution: '',
      institutionCode: '',
      accountKind: AccountKind.cashWallet,
      identifier: null,
    ),
  );

  void setCardName(String name) => _change(state.copyWith(cardName: name));

  /// [identifier] comes from the sensitive input, already reduced to the
  /// last four digits and a masked form.
  void setIdentifier(InstrumentIdentifier? identifier) =>
      _change(state.copyWith(identifier: identifier));

  void selectAccountType(AccountKind kind) =>
      _change(state.copyWith(accountKind: kind));

  /// The currency is fixed once the instrument exists.
  void setCurrency(String currency) {
    if (state.isEditing) return;
    _change(state.copyWith(currency: currency));
  }

  void setAmount(int? amountMinor) => _change(
    state.copyWith(
      amountMinor: amountMinor,
      balanceStatus: state.balanceStatus == BalanceStatus.unknown
          ? BalanceStatus.known
          : null,
    ),
  );

  void setBalanceStatus(BalanceStatus status) => _change(
    state.copyWith(
      balanceStatus: status,
      amountMinor: status == BalanceStatus.unknown ? null : _keep,
    ),
  );

  void setCreditLimit(int? limitMinor) =>
      _change(state.copyWith(creditLimitMinor: limitMinor));

  void setBilling(BillingCycleDetails billing) =>
      _change(state.copyWith(billing: billing, billingDeferred: false));

  /// "I'll configure this later": clears the days and moves on.
  void deferBilling() {
    _change(
      state.copyWith(
        billing: const BillingCycleDetails(),
        billingDeferred: true,
      ),
    );
    next();
  }

  /// Moves on when the current step is complete, otherwise reports what is
  /// missing.
  void next() {
    if (_locked) return;
    final problem = state.problemAt(state.step);
    if (problem != null) {
      emit(state.copyWith(error: problem));
      return;
    }
    final steps = state.steps;
    for (var i = steps.indexOf(state.step) + 1; i < steps.length; i++) {
      if (state.applies(steps[i])) {
        emit(state.copyWith(step: steps[i]));
        return;
      }
    }
  }

  /// Returns false when already on the first step.
  bool back() {
    if (_locked) return true;
    final steps = state.steps;
    for (var i = steps.indexOf(state.step) - 1; i >= 0; i--) {
      if (state.applies(steps[i])) {
        emit(state.copyWith(step: steps[i]));
        return true;
      }
    }
    return false;
  }

  void goTo(SetupStep step) {
    if (state.steps.contains(step)) _change(state.copyWith(step: step));
  }

  /// Returns to the review when the current step is complete.
  void done() {
    if (_locked) return;
    final problem = state.problemAt(state.step);
    emit(
      problem == null
          ? state.copyWith(step: SetupStep.review)
          : state.copyWith(error: problem),
    );
  }

  Future<void> save() async {
    if (_locked) return;
    for (final step in state.steps) {
      final problem = state.problemAt(step);
      if (problem != null) {
        emit(state.copyWith(step: step, error: problem));
        return;
      }
    }
    final draft = state;
    emit(draft.copyWith(status: SetupStatus.saving));
    try {
      await (draft.isBank ? _saveAccount(draft) : _saveCard(draft));
      emit(draft.copyWith(status: SetupStatus.saved));
    } catch (_) {
      emit(
        draft.copyWith(
          status: SetupStatus.editing,
          error: 'Could not save. Please try again.',
        ),
      );
    }
  }

  Future<void> _saveAccount(InstrumentDraft draft) {
    final now = _services.clock.nowUtc();
    final kind = draft.accountKind!;
    final original = _account;
    if (original == null) {
      return _services.accounts.saveAccount(
        BankAccount(
          id: _services.ids.newId('acc-'),
          name: BankAccount.defaultName(draft.institution, kind),
          institution: draft.institution.trim(),
          institutionCode: draft.institutionCode,
          last4: draft.identifier?.last4 ?? '',
          maskedNumber: draft.identifier?.masked ?? '',
          numberEntryMode:
              draft.identifier?.entryMode ?? AccountNumberEntryMode.lastFour,
          kind: kind,
          currency: draft.currency,
          balanceMinor: draft.amountMinor ?? 0,
          balanceStatus: draft.balanceStatus,
          balanceUpdatedAt: draft.amountMinor == null ? null : now,
          createdAt: now,
          updatedAt: now,
        ),
      );
    }
    final before = _original;
    final renamed =
        draft.institution != before.institution ||
        draft.accountKind != before.accountKind;
    final amountChanged =
        draft.amountMinor != before.amountMinor ||
        draft.balanceStatus != before.balanceStatus;
    return _services.accounts.updateAccount(
      original.id,
      (current) => current.copyWith(
        institution: draft.institution != before.institution
            ? draft.institution.trim()
            : null,
        institutionCode: draft.institutionCode != before.institutionCode
            ? draft.institutionCode
            : null,
        // A name the user never chose follows the bank and the type.
        name:
            renamed &&
                current.name ==
                    BankAccount.defaultName(original.institution, original.kind)
            ? BankAccount.defaultName(draft.institution, kind)
            : null,
        identifier: draft.identifier != before.identifier
            ? draft.identifier
            : null,
        kind: draft.accountKind != before.accountKind ? kind : null,
        balanceMinor: amountChanged ? draft.amountMinor : null,
        balanceStatus: amountChanged ? draft.balanceStatus : null,
        balanceUpdatedAt: amountChanged && draft.amountMinor != null
            ? now
            : null,
        updatedAt: now,
      ),
    );
  }

  Future<void> _saveCard(InstrumentDraft draft) {
    final now = _services.clock.nowUtc();
    final original = _card;
    if (original == null) {
      return _services.accounts.saveCard(
        CreditCard(
          id: _services.ids.newId('card-'),
          name: draft.cardName.trim(),
          issuer: draft.institution.trim(),
          issuerCode: draft.institutionCode,
          last4: draft.identifier!.last4,
          maskedNumber: draft.identifier!.masked,
          numberEntryMode: draft.identifier!.entryMode,
          currency: draft.currency,
          outstandingMinor: draft.amountMinor ?? 0,
          balanceStatus: draft.balanceStatus,
          creditLimitMinor: draft.creditLimitMinor,
          billingCycle: draft.billing,
          createdAt: now,
          updatedAt: now,
        ),
      );
    }
    final before = _original;
    final amountChanged =
        draft.amountMinor != before.amountMinor ||
        draft.balanceStatus != before.balanceStatus;
    final limitChanged = draft.creditLimitMinor != before.creditLimitMinor;
    return _services.accounts.updateCard(
      original.id,
      (current) => current.copyWith(
        name: draft.cardName != before.cardName ? draft.cardName.trim() : null,
        issuer: draft.institution != before.institution
            ? draft.institution.trim()
            : null,
        issuerCode: draft.institutionCode != before.institutionCode
            ? draft.institutionCode
            : null,
        identifier: draft.identifier != before.identifier
            ? draft.identifier
            : null,
        outstandingMinor: amountChanged ? draft.amountMinor : null,
        balanceStatus: amountChanged ? draft.balanceStatus : null,
        creditLimitMinor: limitChanged
            ? draft.creditLimitMinor
            : current.creditLimitMinor,
        replaceCreditLimit: true,
        billingCycle: draft.billing != before.billing ? draft.billing : null,
        updatedAt: now,
      ),
    );
  }
}
