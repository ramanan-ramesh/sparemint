import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sparemint/app/app.dart';
import 'package:sparemint/app/session.dart';
import 'package:sparemint/features/auth/data/firebase_auth_service.dart';
import 'package:sparemint/features/auth/data/google_auth_flow.dart';
import 'package:sparemint/features/auth/data/user_profile_repository.dart';
import 'package:sparemint/features/auth/presentation/auth_screen.dart';

import 'firebase_emulator_helper.dart';

/// Stands in for the Google account picker: "picks" [email] and hands the
/// emulator a token for it.
class EmulatorGoogleFlow extends CredentialGoogleFlow {
  String email = 'google.user@example.com';
  bool emailVerified = true;

  @override
  bool get available => true;

  @override
  Future<(AuthCredential, String?)?> obtainCredential() async => (
    GoogleAuthProvider.credential(
      idToken: FirebaseEmulatorHelper.googleIdToken(
        email: email,
        emailVerified: emailVerified,
      ),
    ),
    email,
  );

  @override
  Future<void> signOut() async {}
}

/// The real app, wired exactly as `main.dart` wires it except that Google
/// comes from [google] and Firebase points at the emulators.
class AppHarness {
  AppHarness._(this.auth, this.google);

  final FirebaseAuthService auth;
  final EmulatorGoogleFlow google;

  FirebaseFirestore get firestore => FirebaseEmulatorHelper.firestore;

  /// Pumps the app with a fresh auth service; disposed at tear-down.
  static Future<AppHarness> start(WidgetTester tester) async {
    final google = EmulatorGoogleFlow();
    final firestore = FirebaseEmulatorHelper.firestore;
    final auth = FirebaseAuthService(
      FirebaseEmulatorHelper.auth,
      google: google,
      profiles: UserProfileRepository(firestore),
    );
    addTearDown(auth.dispose);
    await tester.pumpWidget(
      SparemintRoot(
        auth: auth,
        openSession: (user) => openUserSession(firestore, user),
      ),
    );
    await settle(tester);
    return AppHarness._(auth, google);
  }
}

/// Pumps until no spinner is showing and frames have settled, letting real
/// network calls finish in between. `pumpAndSettle` alone either returns while
/// Firebase is still answering or never returns while a spinner animates.
Future<void> settle(
  WidgetTester tester, {
  Duration timeout = const Duration(seconds: 20),
}) async {
  final end = DateTime.now().add(timeout);
  var quietRounds = 0;
  while (DateTime.now().isBefore(end) && quietRounds < 3) {
    await Future<void>.delayed(const Duration(milliseconds: 150));
    await tester.pump();
    final busy = find.byType(CircularProgressIndicator).evaluate().isNotEmpty;
    quietRounds = busy ? 0 : quietRounds + 1;
  }
  if (find.byType(CircularProgressIndicator).evaluate().isEmpty) {
    await tester.pumpAndSettle();
  }
}

/// Waits until [finder] shows up, failing after [timeout].
Future<void> waitFor(
  WidgetTester tester,
  Finder finder, {
  Duration timeout = const Duration(seconds: 20),
}) async {
  final end = DateTime.now().add(timeout);
  while (finder.evaluate().isEmpty) {
    if (DateTime.now().isAfter(end)) {
      fail('Timed out waiting for $finder');
    }
    await Future<void>.delayed(const Duration(milliseconds: 100));
    await tester.pump();
  }
  await settle(tester);
}

Future<void> tapKey(WidgetTester tester, Key key) async {
  await tester.ensureVisible(find.byKey(key));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(key));
  await settle(tester);
}

Future<void> fillCredentials(
  WidgetTester tester,
  String email,
  String password,
) async {
  await tester.enterText(find.byKey(AuthKeys.emailField), email);
  await tester.enterText(find.byKey(AuthKeys.passwordField), password);
  await tester.pump();
}

final appShell = find.byWidgetPredicate(
  (widget) => widget is NavigationBar || widget is NavigationRail,
);
