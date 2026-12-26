import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sparemint/core/storage/collections.dart';
import 'package:sparemint/features/auth/data/user_profile_repository.dart';
import 'package:sparemint/features/auth/domain/auth_service.dart';
import 'package:sparemint/features/auth/presentation/auth_screen.dart';

import '../helpers/app_harness.dart';
import '../helpers/firebase_emulator_helper.dart';

const _password = 'Secret123';

FirebaseAuth get emulator => FirebaseEmulatorHelper.auth;

/// Registration, verification, sign-in, Google merging and per-user access,
/// driven through the real UI against the Auth and Firestore emulators.
void authenticationTests() {
  group('Authentication', () {
    Future<DocumentSnapshot<Map<String, dynamic>>> profileOf(String uid) async {
      final doc = FirebaseEmulatorHelper.firestore
          .collection(UserProfileRepository.collection)
          .doc(uid);
      for (var attempt = 0; attempt < 50; attempt++) {
        final snapshot = await doc.get();
        if (snapshot.exists) return snapshot;
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      return doc.get();
    }

    Future<void> signInWithPassword(
      WidgetTester tester,
      String email, [
      String password = _password,
    ]) async {
      await fillCredentials(tester, email, password);
      await tapKey(tester, AuthKeys.submit);
    }

    Future<String?> passwordError(WidgetTester tester) async => tester
        .widget<TextField>(
          find.descendant(
            of: find.byKey(AuthKeys.passwordField),
            matching: find.byType(TextField),
          ),
        )
        .decoration
        ?.errorText;

    testWidgets('registering requires email verification before the app '
        'opens, then records the profile', (tester) async {
      const email = 'new.user@example.com';
      // The emulator keeps sent links even after its accounts are wiped.
      final linksBefore = (await FirebaseEmulatorHelper.verificationLinks(
        email,
      )).length;
      await AppHarness.start(tester);
      expect(appShell, findsNothing);

      await tapKey(tester, AuthKeys.registerTab);
      await fillCredentials(tester, email, _password);
      await tapKey(tester, AuthKeys.submit);
      await waitFor(tester, find.text('Verify your email'));
      expect(appShell, findsNothing);
      expect(
        await FirebaseEmulatorHelper.verificationLinks(email),
        hasLength(linksBefore + 1),
      );

      await tapKey(tester, AuthKeys.verifiedCheck);
      expect(find.textContaining('not verified yet'), findsOneWidget);

      await tapKey(tester, AuthKeys.resendVerification);
      expect(find.textContaining('Sent.'), findsOneWidget);
      expect(
        await FirebaseEmulatorHelper.verificationLinks(email),
        hasLength(linksBefore + 2),
      );

      await FirebaseEmulatorHelper.verifyEmail(email);
      await tapKey(tester, AuthKeys.verifiedCheck);
      await waitFor(tester, appShell);

      final uid = emulator.currentUser!.uid;
      final profile = (await profileOf(uid)).data()!;
      expect(profile['email'], email);
      expect(profile['emailVerified'], isTrue);
      expect(profile['signInMethods'], ['password']);
      expect(profile['createdAt'], isA<Timestamp>());
    });

    testWidgets('an unverified account is held at verification on sign-in '
        'and can switch to another account', (tester) async {
      const email = 'pending@example.com';
      await FirebaseEmulatorHelper.createUser(
        email,
        _password,
        verified: false,
      );
      await AppHarness.start(tester);

      await signInWithPassword(tester, email);
      await waitFor(tester, find.text('Verify your email'));
      expect(find.textContaining(email), findsOneWidget);

      await tapKey(tester, AuthKeys.useAnotherAccount);
      await waitFor(tester, find.byKey(AuthKeys.signInTab));
      expect(emulator.currentUser, isNull);
    });

    testWidgets('wrong passwords and taken emails are reported on the form', (
      tester,
    ) async {
      const email = 'taken@example.com';
      await FirebaseEmulatorHelper.createUser(email, _password);
      await AppHarness.start(tester);

      await signInWithPassword(tester, email, 'Wrong1234');
      expect(await passwordError(tester), 'Email or password is incorrect.');
      expect(emulator.currentUser, isNull);

      await tapKey(tester, AuthKeys.registerTab);
      await fillCredentials(tester, email, _password);
      await tapKey(tester, AuthKeys.submit);
      expect(find.textContaining('already uses this email'), findsOneWidget);
      expect(emulator.currentUser, isNull);
    });

    testWidgets('a verified user signs in, sees the app and signs out', (
      tester,
    ) async {
      const email = 'verified@example.com';
      await FirebaseEmulatorHelper.createUser(email, _password);
      await AppHarness.start(tester);

      await signInWithPassword(tester, email);
      await waitFor(tester, appShell);

      await tester.tap(find.byTooltip('Income and settings'));
      await settle(tester);
      expect(find.text(email), findsOneWidget);
      await tester.ensureVisible(find.text('Sign out'));
      await tester.tap(find.text('Sign out'));
      await settle(tester);
      await tester.tap(find.text('Sign out').last);
      await waitFor(tester, find.byKey(AuthKeys.signInTab));
      expect(emulator.currentUser, isNull);
    });

    testWidgets('a new Google user goes straight in', (tester) async {
      final app = await AppHarness.start(tester);
      app.google.email = 'fresh.google@example.com';

      await tapKey(tester, AuthKeys.google);
      await waitFor(tester, appShell);
      final user = emulator.currentUser!;
      expect(user.email, 'fresh.google@example.com');
      expect(await FirebaseEmulatorHelper.providersOf(user.uid), {
        'google.com',
      });
      expect((await profileOf(user.uid)).data()!['signInMethods'], ['google']);
    });

    testWidgets('Google with the email of a verified password account merges '
        'into that account', (tester) async {
      const email = 'merge.auto@example.com';
      final uid = await FirebaseEmulatorHelper.createUser(email, _password);
      final app = await AppHarness.start(tester);
      app.google.email = email;

      await tapKey(tester, AuthKeys.google);
      await waitFor(tester, appShell);
      expect(emulator.currentUser!.uid, uid);
      expect(await FirebaseEmulatorHelper.providersOf(uid), {
        'password',
        'google.com',
      });
      expect(app.auth.current!.methods, {
        AuthMethod.password,
        AuthMethod.google,
      });
    });

    testWidgets('when Firebase cannot merge on its own, the password links '
        'Google to the existing account', (tester) async {
      const email = 'merge.manual@example.com';
      final uid = await FirebaseEmulatorHelper.createUser(email, _password);
      final app = await AppHarness.start(tester);
      app.google
        ..email = email
        ..emailVerified = false;

      await tapKey(tester, AuthKeys.google);
      expect(find.textContaining('add Google to it'), findsOneWidget);
      expect(find.text(email), findsOneWidget, reason: 'email is prefilled');
      expect(emulator.currentUser, isNull);

      await tester.enterText(find.byKey(AuthKeys.passwordField), _password);
      await tapKey(tester, AuthKeys.submit);
      await waitFor(tester, appShell);
      expect(emulator.currentUser!.uid, uid);
      expect(await FirebaseEmulatorHelper.providersOf(uid), {
        'password',
        'google.com',
      });
    });

    testWidgets('a password user links Google from settings', (tester) async {
      const email = 'link.later@example.com';
      final uid = await FirebaseEmulatorHelper.createUser(email, _password);
      final app = await AppHarness.start(tester);
      app.google.email = email;

      await signInWithPassword(tester, email);
      await waitFor(tester, appShell);
      await tester.tap(find.byTooltip('Income and settings'));
      await settle(tester);
      await tester.ensureVisible(find.text('Link Google'));
      await tester.tap(find.text('Link Google'));
      await settle(tester);

      expect(find.text('Google added to your account'), findsOneWidget);
      expect(await FirebaseEmulatorHelper.providersOf(uid), {
        'password',
        'google.com',
      });
    });

    test('rules keep data private to its verified owner', () async {
      final firestore = FirebaseEmulatorHelper.firestore;
      const server = GetOptions(source: Source.server);
      const owner = 'owner@example.com';
      const pending = 'unverified@example.com';
      const other = 'other@example.com';
      final ownerUid = await FirebaseEmulatorHelper.createUser(
        owner,
        _password,
      );
      await FirebaseEmulatorHelper.createUser(
        pending,
        _password,
        verified: false,
      );
      await FirebaseEmulatorHelper.createUser(other, _password);
      final ownerDocument = firestore
          .collection(Collections(ownerUid).accounts)
          .doc('g');

      await emulator.signInWithEmailAndPassword(
        email: owner,
        password: _password,
      );
      await ownerDocument.set({'name': 'Trip'});
      expect((await ownerDocument.get(server)).data(), {'name': 'Trip'});
      await expectLater(
        firestore
            .collection(UserProfileRepository.collection)
            .doc(ownerUid)
            .set({'email': other}),
        throwsA(isA<FirebaseException>()),
        reason: 'the profile email must match the signed-in account',
      );

      await emulator.signInWithEmailAndPassword(
        email: other,
        password: _password,
      );
      await expectLater(
        ownerDocument.get(server),
        throwsA(isA<FirebaseException>()),
        reason: 'other users cannot read it',
      );

      final pendingUser = (await emulator.signInWithEmailAndPassword(
        email: pending,
        password: _password,
      )).user!;
      final pendingDocument = firestore
          .collection(Collections(pendingUser.uid).accounts)
          .doc('g');
      await expectLater(
        pendingDocument.set({'name': 'Early'}),
        throwsA(isA<FirebaseException>()),
        reason: 'unverified users cannot write even their own data',
      );

      await pendingUser.sendEmailVerification();
      await FirebaseEmulatorHelper.verifyEmail(pending);
      await pendingUser.reload();
      await emulator.currentUser!.getIdToken(true);
      await pendingDocument.set({'name': 'Now'});
      expect((await pendingDocument.get(server)).data(), {'name': 'Now'});
    });
  });
}
