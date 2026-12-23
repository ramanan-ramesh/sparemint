import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sparemint/app/app.dart';
import 'package:sparemint/app/app_services.dart';
import 'package:sparemint/features/auth/domain/auth_service.dart';
import 'package:sparemint/features/auth/presentation/auth_screen.dart';

import '../support/fake_auth.dart';
import '../support/test_store.dart';

const _password = 'Secret123';

void main() {
  late FakeAuthService auth;
  late List<String> opened;

  Widget app() => SparemintRoot(
    auth: auth,
    openSession: (user) async {
      opened.add(user.uid);
      return AppServices(store: await openTestStore(), userId: user.uid);
    },
  );

  Future<void> start(WidgetTester tester) async {
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Key key) async {
    await tester.ensureVisible(find.byKey(key));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(key));
    await tester.pumpAndSettle();
  }

  Future<void> fill(WidgetTester tester, String email, String password) async {
    await tester.enterText(find.byKey(AuthKeys.emailField), email);
    await tester.enterText(find.byKey(AuthKeys.passwordField), password);
  }

  setUp(() {
    auth = FakeAuthService();
    opened = [];
  });

  testWidgets('registering asks for email verification before any data '
      'opens, then signing out returns to sign-in', (tester) async {
    await start(tester);
    expect(find.byType(NavigationBar), findsNothing);

    await tap(tester, AuthKeys.registerTab);
    await fill(tester, 'a@example.com', _password);
    await tap(tester, AuthKeys.submit);
    expect(find.text('Verify your email'), findsOneWidget);
    expect(auth.verificationEmails, 1);
    expect(opened, isEmpty);

    await tap(tester, AuthKeys.verifiedCheck);
    expect(find.textContaining('not verified yet'), findsOneWidget);
    await tap(tester, AuthKeys.resendVerification);
    expect(auth.verificationEmails, 2);

    auth.verify('a@example.com');
    await tap(tester, AuthKeys.verifiedCheck);
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(opened, ['uid-a@example.com']);

    await tester.tap(find.byTooltip('Income and settings'));
    await tester.pumpAndSettle();
    expect(find.text('a@example.com'), findsOneWidget);
    await tester.tap(find.text('Sign out'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sign out').last);
    await tester.pumpAndSettle();
    expect(find.byKey(AuthKeys.signInTab), findsOneWidget);
  });

  testWidgets('an unverified account can switch to a different one', (
    tester,
  ) async {
    auth.seed('a@example.com', _password, verified: false);
    await start(tester);
    await fill(tester, 'a@example.com', _password);
    await tap(tester, AuthKeys.submit);
    expect(find.text('Verify your email'), findsOneWidget);

    await tap(tester, AuthKeys.useAnotherAccount);
    expect(find.byKey(AuthKeys.signInTab), findsOneWidget);
    expect(auth.current, isNull);
  });

  testWidgets('forms validate input and show failures next to the field', (
    tester,
  ) async {
    auth.seed('a@example.com', _password);
    await start(tester);
    await tap(tester, AuthKeys.submit);
    expect(find.text('Enter a valid email address'), findsOneWidget);
    expect(find.text('Enter your password'), findsOneWidget);

    await fill(tester, 'a@example.com', 'wrong');
    await tap(tester, AuthKeys.submit);
    expect(find.text('Email or password is incorrect.'), findsOneWidget);

    await tap(tester, AuthKeys.registerTab);
    await fill(tester, 'b@example.com', 'short');
    await tap(tester, AuthKeys.submit);
    final passwordError = tester
        .widget<TextField>(
          find.descendant(
            of: find.byKey(AuthKeys.passwordField),
            matching: find.byType(TextField),
          ),
        )
        .decoration!
        .errorText;
    expect(passwordError, PasswordPolicy.description);
    expect(auth.current, isNull);

    await fill(tester, 'a@example.com', _password);
    await tap(tester, AuthKeys.submit);
    expect(find.text('An account already uses this email.'), findsOneWidget);
    expect(opened, isEmpty);
  });

  testWidgets('Google sign-in for an email with a password account asks for '
      'the password and merges into the same account', (tester) async {
    final existing = auth.seed('a@example.com', _password);
    auth.googleEmail = 'a@example.com';

    await start(tester);
    await tap(tester, AuthKeys.google);
    expect(find.textContaining('add Google to it'), findsOneWidget);
    expect(find.text('a@example.com'), findsOneWidget);

    await tester.enterText(find.byKey(AuthKeys.passwordField), _password);
    await tap(tester, AuthKeys.submit);
    expect(auth.current!.uid, existing.uid);
    expect(auth.current!.methods, {AuthMethod.password, AuthMethod.google});
    expect(opened, [existing.uid]);
  });

  testWidgets('a new Google user goes straight in', (tester) async {
    await start(tester);
    await tap(tester, AuthKeys.google);
    expect(find.byType(NavigationBar), findsOneWidget);
  });

  testWidgets('Google is hidden where the platform cannot offer it', (
    tester,
  ) async {
    auth = FakeAuthService(googleAvailable: false);
    await start(tester);
    expect(find.byKey(AuthKeys.google), findsNothing);
  });

  testWidgets('a Google user can add a password for the same email', (
    tester,
  ) async {
    auth.googleEmail = 'g@example.com';
    await auth.signInWithGoogle();
    await start(tester);
    await tester.tap(find.byTooltip('Income and settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add a password'));
    await tester.pumpAndSettle();

    final dialog = find.byType(AlertDialog);
    expect(
      find.descendant(of: dialog, matching: find.text('g@example.com')),
      findsOneWidget,
    );
    await tester.enterText(
      find.descendant(of: dialog, matching: find.byType(TextFormField)).last,
      _password,
    );
    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();
    expect(auth.current!.methods, {AuthMethod.google, AuthMethod.password});
    expect(find.text('Password added to your account'), findsOneWidget);
  });

  testWidgets('an anonymous user is prompted to secure the account and can '
      'link a method without changing uid', (tester) async {
    auth = FakeAuthService(signedIn: const AuthUser(uid: 'legacy'));
    await start(tester);
    await tester.tap(find.byTooltip('Income and settings'));
    await tester.pumpAndSettle();
    expect(find.text('Not secured'), findsOneWidget);

    await tester.tap(find.text('Link Google'));
    await tester.pumpAndSettle();
    expect(auth.current!.uid, 'legacy');
    expect(auth.current!.methods, {AuthMethod.google});
    expect(find.text('Not secured'), findsNothing);
    expect(opened, ['legacy']);
  });
}
