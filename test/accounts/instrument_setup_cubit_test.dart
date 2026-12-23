import 'package:flutter_test/flutter_test.dart';
import 'package:sparemint/app/app_services.dart';
import 'package:sparemint/core/clock.dart';
import 'package:sparemint/features/accounts/domain/bank_account.dart';
import 'package:sparemint/features/accounts/domain/billing_cycle.dart';
import 'package:sparemint/features/accounts/domain/credit_card.dart';
import 'package:sparemint/features/accounts/domain/instrument_identifier.dart';
import 'package:sparemint/features/accounts/presentation/accounts_cubit.dart';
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
    cubit.setCurrency('USD');
    cubit.setAmount(250000);
    cubit.setBalanceStatus(BalanceStatus.estimated);
    cubit.next();
    expect(cubit.state.step, SetupStep.review);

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
    expect(account.balanceMinor, 250000);
    expect(account.balanceStatus, BalanceStatus.estimated);
    expect(account.balanceUpdatedAt, _now);
    expect(account.isActive, isTrue);
  });

  test('cash on hand needs neither a bank nor a number', () async {
    final services = await _services();
    final cubit = InstrumentSetupCubit.newBankAccount(services);

    cubit.chooseCash();
    cubit.next();
    expect(cubit.state.step, SetupStep.accountType);
    cubit.next();
    cubit.setAmount(0);
    cubit.next();
    await cubit.save();

    final account = (await services.accounts.accounts()).single;
    expect(account.kind, AccountKind.cashWallet);
    expect(account.name, 'Cash');
    expect(account.last4, isEmpty);
    expect(account.balanceMinor, 0);
    expect(account.balanceStatus, BalanceStatus.known);
  });

  test('saving sends the user back to what is missing', () async {
    final services = await _services();
    final cubit = InstrumentSetupCubit.newBankAccount(services);
    cubit.selectInstitution('ICICI Bank');
    cubit.setIdentifier(_lastFour('5678'));
    cubit.selectAccountType(AccountKind.savings);
    cubit.goTo(SetupStep.review);

    await cubit.save();

    expect(cubit.state.step, SetupStep.amount);
    expect(cubit.state.error, contains('Not sure yet'));
    expect(await services.accounts.accounts(), isEmpty);
  });

  test('an unknown balance is stored as such and left out of totals', () async {
    final services = await _services();
    final cubit = InstrumentSetupCubit.newBankAccount(services);
    cubit.selectInstitution('ICICI Bank');
    cubit.setIdentifier(_lastFour('5678'));
    cubit.selectAccountType(AccountKind.savings);
    cubit.setAmount(900);
    cubit.setBalanceStatus(BalanceStatus.unknown);
    expect(cubit.state.amountMinor, isNull);
    await cubit.save();
    await services.accounts.saveAccount(
      BankAccount(
        id: 'known',
        name: 'Known',
        currency: 'INR',
        balanceMinor: 700,
        createdAt: _now,
      ),
    );

    final accounts = await services.accounts.accounts();
    expect(
      accounts.firstWhere((a) => a.id != 'known').balanceStatus,
      BalanceStatus.unknown,
    );
    final data = AccountsData(
      accounts: accounts,
      cards: const [],
      statements: const [],
      portfolio: await services.investments.portfolio(),
      nowUtc: _now,
    );
    expect(data.cashMinor('INR'), 700);
    expect(data.hasUnknownBalance('INR'), isTrue);
  });

  test(
    'a credit card keeps its issuer, amount owed and billing cycle',
    () async {
      final services = await _services();
      final cubit = InstrumentSetupCubit.newCreditCard(services);

      cubit.selectInstitution('HDFC');
      cubit.next();
      expect(cubit.state.error, 'Give the card a name.');
      cubit.setCardName('Millennia');
      cubit.next();
      cubit.setIdentifier(CardNumber.validateLastFour('4321').identifier);
      cubit.next();
      cubit.setAmount(1250050);
      cubit.setCreditLimit(20000000);
      cubit.next();
      expect(cubit.state.step, SetupStep.billing);
      cubit.setBilling(const BillingCycleDetails(statementDay: 12));
      cubit.next();
      expect(cubit.state.error, isNotNull);
      cubit.setBilling(
        const BillingCycleDetails(statementDay: 12, paymentDueDay: 2),
      );
      cubit.next();
      await cubit.save();

      final card = (await services.accounts.cards()).single;
      expect(card.name, 'Millennia');
      expect(card.issuer, 'HDFC');
      expect(card.maskedNumber, 'XXXX XXXX XXXX 4321');
      expect(card.outstandingMinor, 1250050);
      expect(card.creditLimitMinor, 20000000);
      expect(
        card.billingCycle,
        const BillingCycleDetails(statementDay: 12, paymentDueDay: 2),
      );
      expect(card.toJson()['billingCycle'], isA<Map<String, dynamic>>());
    },
  );

  test('the billing cycle can be left for later', () async {
    final services = await _services();
    final cubit = InstrumentSetupCubit.newCreditCard(services);
    cubit.selectInstitution('Axis');
    cubit.setCardName('Ace');
    cubit.setIdentifier(CardNumber.validateLastFour('4321').identifier);
    cubit.setAmount(0);
    cubit.goTo(SetupStep.billing);
    cubit.setBilling(const BillingCycleDetails(statementDay: 5));

    cubit.deferBilling();

    expect(cubit.state.step, SetupStep.review);
    await cubit.save();
    final card = (await services.accounts.cards()).single;
    expect(card.billingCycle.isConfigured, isFalse);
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
    expect(BankAccount.fromJson(saved.toJson()).institutionCode, 'icic');
  });

  test('a card keeps the issuer code', () async {
    final services = await _services();
    final cubit = InstrumentSetupCubit.newCreditCard(services);
    cubit.selectInstitution('Axis Bank', code: 'utib');
    cubit.setCardName('Ace');
    cubit.setIdentifier(CardNumber.validateLastFour('4321').identifier);
    cubit.setAmount(0);
    cubit.goTo(SetupStep.billing);
    cubit.deferBilling();
    await cubit.save();

    final card = (await services.accounts.cards()).single;
    expect(card.issuerCode, 'utib');
    expect(CreditCard.fromJson(card.toJson()).issuerCode, 'utib');
  });

  test('editing changes only what the user changed', () async {
    final services = await _services();
    final original = BankAccount(
      id: 'acc',
      name: 'Joint account',
      institution: 'HDFC Bank',
      last4: '1234',
      currency: 'INR',
      balanceMinor: 100000,
      createdAt: DateTime.utc(2026),
    );
    await services.accounts.saveAccount(original);
    final cubit = InstrumentSetupCubit.editAccount(services, original);
    expect(cubit.state.step, SetupStep.review);
    expect(cubit.state.identifier!.masked, 'XXXXXX1234');

    // An alert is applied while the editor is open.
    await services.accounts.updateAccount(
      'acc',
      (current) => current.copyWith(balanceMinor: 75000),
    );
    cubit.selectAccountType(AccountKind.salary);
    await cubit.save();

    final saved = (await services.accounts.accounts()).single;
    expect(saved.kind, AccountKind.salary);
    expect(saved.balanceMinor, 75000, reason: 'the balance was not edited');
    expect(saved.name, 'Joint account', reason: 'a chosen name is kept');
    expect(saved.last4, '1234');
    expect(saved.createdAt, original.createdAt);
    expect(saved.updatedAt, _now);
  });

  test('editing a card can replace its balance and remove its limit', () async {
    final services = await _services();
    final original = CreditCard(
      id: 'card',
      name: 'Axis Ace',
      issuer: 'AXIS',
      last4: '4321',
      currency: 'INR',
      outstandingMinor: 5000,
      creditLimitMinor: 20000000,
      createdAt: DateTime.utc(2026),
    );
    await services.accounts.saveCard(original);
    final cubit = InstrumentSetupCubit.editCard(services, original);

    cubit.setCurrency('USD');
    cubit.setAmount(8000);
    cubit.setCreditLimit(null);
    await cubit.save();

    final saved = (await services.accounts.cards()).single;
    expect(saved.currency, 'INR', reason: 'the currency is fixed at creation');
    expect(saved.outstandingMinor, 8000);
    expect(saved.creditLimitMinor, isNull);
    expect(saved.issuer, 'AXIS');
    expect(saved.last4, '4321');
  });

  test('instruments stored before this change still load', () {
    final account = BankAccount.fromJson({
      'id': 'a',
      'name': 'Old',
      'last4': '1234',
      'kind': 'salary',
      'currency': 'INR',
      'balanceMinor': 5,
      'createdAt': '2026-01-01T00:00:00.000Z',
    });
    expect(account.identifier!.masked, 'XXXXXX1234');
    expect(account.balanceStatus, BalanceStatus.known);
    expect(account.isActive, isTrue);
    final card = CreditCard.fromJson({
      'id': 'c',
      'name': 'Old',
      'last4': '4321',
      'currency': 'INR',
      'createdAt': '2026-01-01T00:00:00.000Z',
    });
    expect(card.identifier!.masked, 'XXXX XXXX XXXX 4321');
    expect(card.billingCycle.isConfigured, isFalse);
  });
}
