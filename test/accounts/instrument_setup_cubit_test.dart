import 'package:flutter_test/flutter_test.dart';
import 'package:sparemint/app/app_services.dart';
import 'package:sparemint/core/clock.dart';
import 'package:sparemint/features/accounts/domain/bank_account.dart';
import 'package:sparemint/features/accounts/domain/credit_card.dart';
import 'package:sparemint/features/accounts/domain/instrument_identifier.dart';
import 'package:sparemint/features/accounts/presentation/instrument_setup_cubit.dart';

import '../support/test_store.dart';

final _now = DateTime.utc(2026, 12, 20, 10);

Future<AppServices> _services() async => AppServices(
  store: await openTestStore(),
  clock: FixedClock(_now),
  localOffset: Duration.zero,
);

InstrumentIdentifier _lastFour(String digits) =>
    BankAccountNumber.validateLastFour(digits).identifier!;

void main() {
  test('a bank account is built step by step and saved', () async {
    final services = await _services();
    final cubit = InstrumentSetupCubit.newBankAccount(services);

    cubit.next();
    expect(cubit.state.step, SetupStep.institution);
    expect(cubit.state.error, 'Choose your bank.');

    cubit.selectInstitution('HDFC Bank', code: 'hdfc');
    cubit.next();
    cubit.next();
    expect(cubit.state.step, SetupStep.number);
    expect(cubit.state.error, isNotNull);

    cubit.setIdentifier(_lastFour('1234'));
    cubit.next();
    cubit.selectAccountType(AccountKind.salary);
    cubit.next();
    expect(
      cubit.state.step,
      SetupStep.review,
      reason: 'no balance is asked for',
    );
    cubit.setCurrency('USD');

    await cubit.save();
    expect(cubit.state.status, SetupStatus.saved);
    final account = (await services.accounts.accounts()).single;
    expect(account.name, 'HDFC Bank Salary');
    expect(account.institution, 'HDFC Bank');
    expect(account.institutionCode, 'hdfc');
    expect(account.last4, '1234');
    expect(account.maskedNumber, 'XXXXXX1234');
    expect(account.kind, AccountKind.salary);
    expect(account.currency, 'USD');
    expect(account.isActive, isTrue);
    expect(
      account.toJson().keys.where((key) => key.contains('balance')),
      isEmpty,
    );
  });

  test('cash on hand needs neither a bank nor a number', () async {
    final services = await _services();
    final cubit = InstrumentSetupCubit.newBankAccount(services);

    cubit.chooseCash();
    cubit.next();
    expect(cubit.state.step, SetupStep.accountType);
    cubit.next();
    expect(cubit.state.step, SetupStep.review);
    await cubit.save();

    final account = (await services.accounts.accounts()).single;
    expect(account.kind, AccountKind.cashWallet);
    expect(account.name, 'Cash');
    expect(account.last4, isEmpty);
  });

  test('saving sends the user back to what is missing', () async {
    final services = await _services();
    final cubit = InstrumentSetupCubit.newBankAccount(services);
    cubit.selectInstitution('ICICI Bank');
    cubit.setIdentifier(_lastFour('5678'));
    cubit.goTo(SetupStep.review);

    await cubit.save();

    expect(cubit.state.step, SetupStep.accountType);
    expect(cubit.state.error, 'Choose the type of account.');
    expect(await services.accounts.accounts(), isEmpty);
  });

  test('a credit card needs only its issuer, name and number', () async {
    final services = await _services();
    final cubit = InstrumentSetupCubit.newCreditCard(services);
    expect(cubit.state.steps, [
      SetupStep.institution,
      SetupStep.number,
      SetupStep.review,
    ]);

    cubit.selectInstitution('Axis Bank', code: 'utib');
    cubit.next();
    expect(cubit.state.error, 'Give the card a name.');
    cubit.setCardName('Ace');
    cubit.next();
    cubit.setIdentifier(CardNumber.validateLastFour('4321').identifier);
    cubit.next();
    expect(cubit.state.step, SetupStep.review);
    await cubit.save();

    final card = (await services.accounts.cards()).single;
    expect(card.name, 'Ace');
    expect(card.issuer, 'Axis Bank');
    expect(card.issuerCode, 'utib');
    expect(card.maskedNumber, 'XXXX XXXX XXXX 4321');
    expect(CreditCard.fromJson(card.toJson()).issuerCode, 'utib');
    expect(card.toJson().keys, {
      'id',
      'name',
      'issuer',
      'issuerCode',
      'last4',
      'maskedNumber',
      'numberEntryMode',
      'currency',
      'createdAt',
      'updatedAt',
      'isActive',
    }, reason: 'nothing about dues, limits or billing is kept');
  });

  test('editing keeps the bank code and can change the bank', () async {
    final services = await _services();
    final original = BankAccount(
      id: 'acc',
      name: 'HDFC Bank Savings',
      institution: 'HDFC Bank',
      institutionCode: 'hdfc',
      last4: '1234',
      currency: 'INR',
      createdAt: DateTime.utc(2026),
    );
    await services.accounts.saveAccount(original);
    final cubit = InstrumentSetupCubit.editAccount(services, original);
    expect(cubit.state.institutionCode, 'hdfc');

    cubit.selectInstitution('ICICI Bank Limited', code: 'icic');
    await cubit.save();

    final saved = (await services.accounts.accounts()).single;
    expect(saved.institution, 'ICICI Bank Limited');
    expect(saved.institutionCode, 'icic');
    expect(saved.name, 'ICICI Bank Limited Savings');
    expect(BankAccount.fromJson(saved.toJson()).institutionCode, 'icic');
  });

  test('editing changes only what the user changed', () async {
    final services = await _services();
    final original = BankAccount(
      id: 'acc',
      name: 'Joint account',
      institution: 'HDFC Bank',
      last4: '1234',
      currency: 'INR',
      createdAt: DateTime.utc(2026),
    );
    await services.accounts.saveAccount(original);
    final cubit = InstrumentSetupCubit.editAccount(services, original);
    expect(cubit.state.step, SetupStep.review);
    expect(cubit.state.identifier!.masked, 'XXXXXX1234');

    // The account is deactivated while the editor is open.
    await services.accounts.updateAccount(
      'acc',
      (current) => current.copyWith(isActive: false),
    );
    cubit.setCurrency('USD');
    cubit.selectAccountType(AccountKind.salary);
    await cubit.save();

    final saved = (await services.accounts.accounts()).single;
    expect(saved.kind, AccountKind.salary);
    expect(saved.isActive, isFalse, reason: 'that was not edited');
    expect(saved.name, 'Joint account', reason: 'a chosen name is kept');
    expect(saved.currency, 'INR', reason: 'the currency is fixed at creation');
    expect(saved.last4, '1234');
    expect(saved.createdAt, original.createdAt);
    expect(saved.updatedAt, _now);
  });

  test('instruments stored with balances and dues still load', () {
    final account = BankAccount.fromJson({
      'id': 'a',
      'name': 'Old',
      'last4': '1234',
      'kind': 'salary',
      'currency': 'INR',
      'balanceMinor': 5,
      'balanceStatus': 'estimated',
      'createdAt': '2026-01-01T00:00:00.000Z',
    });
    expect(account.identifier!.masked, 'XXXXXX1234');
    expect(account.kind, AccountKind.salary);
    expect(account.isActive, isTrue);
    final card = CreditCard.fromJson({
      'id': 'c',
      'name': 'Old',
      'last4': '4321',
      'currency': 'INR',
      'outstandingMinor': 120000,
      'creditLimitMinor': 20000000,
      'billingCycle': {'statementDay': 12, 'paymentDueDay': 2},
      'linkedToCardId': 'other',
      'createdAt': '2026-01-01T00:00:00.000Z',
    });
    expect(card.identifier!.masked, 'XXXX XXXX XXXX 4321');
    expect(card.label, 'Old ••4321');
  });
}
