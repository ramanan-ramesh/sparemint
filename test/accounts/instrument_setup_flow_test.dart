import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sparemint/app/app.dart';
import 'package:sparemint/app/app_services.dart';
import 'package:sparemint/core/clock.dart';
import 'package:sparemint/features/accounts/domain/bank_account.dart';
import 'package:sparemint/features/accounts/domain/billing_cycle.dart';
import 'package:sparemint/features/accounts/domain/bank_catalogue.dart';
import 'package:sparemint/features/accounts/domain/instrument_identifier.dart';
import 'package:sparemint/features/accounts/presentation/bank_selector.dart';
import 'package:sparemint/features/accounts/presentation/instrument_preview.dart';
import 'package:sparemint/features/accounts/presentation/instrument_setup_cubit.dart';

import '../support/test_store.dart';

Future<AppServices> _services() async => AppServices(
  store: await openTestStore(),
  clock: FixedClock(DateTime.utc(2026, 12, 20, 10)),
  localOffset: Duration.zero,
);

/// Keeps everything any cubit emits, to check what reaches the states.
class _Recorder extends BlocObserver {
  final List<String> seen = [];

  @override
  void onChange(BlocBase<dynamic> bloc, Change<dynamic> change) {
    super.onChange(bloc, change);
    final state = change.nextState;
    seen.add(state is InstrumentDraft ? '${state.props}' : '$state');
  }
}

void _resize(WidgetTester tester, Size size) {
  tester.view
    ..physicalSize = size
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _openAccounts(WidgetTester tester, AppServices services) async {
  // Asset reads need real async time, which the test clock does not give.
  await tester.runAsync(BankCatalogue.load);
  await tester.pumpWidget(SparemintApp(services: services));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Accounts'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('a bank account is added, viewed, edited and deactivated on a '
      'phone', (tester) async {
    _resize(tester, const Size(360, 640));
    final services = await _services();
    await _openAccounts(tester, services);

    await _tap(tester, find.text('Add bank account'));
    expect(find.text('Which bank is this account with?'), findsOneWidget);
    expect(find.text('Your bank'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'hdfc');
    await tester.pumpAndSettle();
    await _tap(
      tester,
      find.descendant(
        of: find.byType(BankSelector),
        matching: find.text('HDFC Bank'),
      ),
    );
    expect(find.text('What is the account number?'), findsOneWidget);

    await tester.enterText(find.byType(TextField), '12345');
    await _tap(tester, find.text('Continue'));
    expect(find.text('Enter exactly 4 digits.'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '1234');
    await tester.pumpAndSettle();
    expect(find.text('XXXXXX1234'), findsOneWidget);
    expect(find.text('What kind of account is it?'), findsOneWidget);

    await _tap(tester, find.text('Salary'));
    expect(find.text('What is the balance right now?'), findsOneWidget);

    expect(find.text('Currency'), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextField, 'Current balance'),
      '120000',
    );
    await tester.pumpAndSettle();
    expect(find.text('1,20,000'), findsOneWidget, reason: 'Indian grouping');
    expect(find.text('₹1,20,000'), findsOneWidget, reason: 'on the card');
    await tester.pump(const Duration(milliseconds: 750));
    await tester.pumpAndSettle();
    expect(find.text('Does this look right?'), findsOneWidget);
    await _tap(tester, find.text('Save'));

    expect(find.text('Bank accounts'), findsOneWidget);
    var account = (await tester.runAsync(services.accounts.accounts))!.single;
    expect(account.name, 'HDFC Bank Salary');
    expect(account.last4, '1234');
    expect(account.kind, AccountKind.salary);
    expect(account.balanceMinor, 12000000);

    await _tap(tester, find.byType(FinancialInstrumentPreview));
    expect(find.text('Tap the card to turn it over.'), findsOneWidget);
    await _tap(tester, find.byType(FinancialInstrumentPreview));
    expect(find.text('ACCOUNT DETAILS'), findsOneWidget);

    await _tap(tester, find.text('Edit'));
    expect(find.text('Change what you need'), findsOneWidget);
    await _tap(tester, find.byTooltip('Edit balance'));
    expect(find.text('Currency'), findsNothing);
    await tester.enterText(
      find.widgetWithText(TextField, 'Current balance'),
      '95000.75',
    );
    await _tap(tester, find.text('Done'));
    await _tap(tester, find.text('Save'));

    account = (await tester.runAsync(services.accounts.accounts))!.single;
    expect(account.balanceMinor, 9500075);
    expect(account.last4, '1234');

    await _tap(tester, find.text('Deactivate'));
    await _tap(tester, find.widgetWithText(FilledButton, 'Deactivate'));
    expect(find.text('Reactivate'), findsOneWidget);
    account = (await tester.runAsync(services.accounts.accounts))!.single;
    expect(account.isActive, isFalse);
  });

  testWidgets('a complete card number is checked, masked and never kept', (
    tester,
  ) async {
    const number = '4111111111111111';
    final recorder = _Recorder();
    final previous = Bloc.observer;
    Bloc.observer = recorder;
    addTearDown(() => Bloc.observer = previous);
    final services = await _services();
    await _openAccounts(tester, services);

    await _tap(tester, find.text('Add credit card'));
    await tester.enterText(find.widgetWithText(TextField, 'Issuer'), 'hdfc');
    await tester.pumpAndSettle();
    await _tap(
      tester,
      find.descendant(
        of: find.byType(BankSelector),
        matching: find.text('HDFC Bank'),
      ),
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Card name'),
      'Millennia',
    );
    await _tap(tester, find.text('Continue'));

    await _tap(tester, find.text('Full card number'));
    await tester.enterText(find.byType(TextField), '4111 1111 1111 1112');
    await _tap(tester, find.text('Check number'));
    expect(find.textContaining('does not look right'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '4111 1111 1111 1111');
    await _tap(tester, find.text('Check number'));
    expect(
      find.text('XXXX XXXX XXXX 1111'),
      findsOneWidget,
      reason: 'the full input has been discarded and only the card remains',
    );
    expect(
      find.widgetWithText(TextField, 'Full card number'),
      findsNothing,
      reason: 'the sensitive input is gone',
    );
    expect(find.textContaining('4111'), findsNothing);

    expect(
      find.text('How much do you currently owe on this card?'),
      findsOneWidget,
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Amount currently owed'),
      '12500.50',
    );
    await tester.pump(const Duration(milliseconds: 750));
    await tester.pumpAndSettle();

    expect(find.text('BILLING'), findsOneWidget, reason: 'the card turned');
    await _tap(tester, find.text('12'));
    await _tap(tester, find.text('2'));

    expect(find.text('Statement on day 12, due on day 2'), findsOneWidget);
    await _tap(tester, find.text('Save'));

    expect(find.text('Bank accounts'), findsOneWidget);
    expect(find.text('XXXX XXXX XXXX 1111'), findsOneWidget);
    final card = (await tester.runAsync(services.accounts.cards))!.single;
    expect(card.last4, '1111');
    expect(card.numberEntryMode, AccountNumberEntryMode.fullNumber);
    expect(card.outstandingMinor, 1250050);
    expect(
      card.billingCycle,
      const BillingCycleDetails(statementDay: 12, paymentDueDay: 2),
    );
    expect(jsonEncode(card.toJson()), isNot(contains(number)));
    expect(recorder.seen, isNotEmpty);
    expect(recorder.seen.join('\n'), isNot(contains(number)));
  });

  testWidgets('a wide window shows the card beside the input, in dark too', (
    tester,
  ) async {
    _resize(tester, const Size(1280, 800));
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    await _openAccounts(tester, await _services());

    await _tap(tester, find.text('Add credit card'));

    final card = tester.getRect(find.byType(FinancialInstrumentPreview));
    final input = tester.getRect(find.widgetWithText(TextField, 'Issuer'));
    expect(card.right, lessThan(input.left));
    expect(card.width, lessThanOrEqualTo(440));
  });
}
