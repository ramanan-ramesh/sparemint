import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:sparemint/app/app.dart';
import 'package:sparemint/app/app_services.dart';
import 'package:sparemint/app/sample_data.dart';
import 'package:sparemint/core/clock.dart';
import 'package:sparemint/core/storage/collections.dart';
import 'package:sparemint/core/storage/document_store.dart';
import 'package:sparemint/firebase_options.dart';

import 'fingerprint.dart';

/// Runs against the Firebase emulators (`firebase emulators:start`). From an
/// Android emulator pass `--dart-define=FIREBASE_EMULATOR_HOST=10.0.2.2`.
const _host = String.fromEnvironment(
  'FIREBASE_EMULATOR_HOST',
  defaultValue: '127.0.0.1',
);

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('the app state round-trips through Firestore', (tester) async {
    await Firebase.initializeApp(
      options: DefaultFirebaseOptions.currentPlatform,
    );
    final auth = FirebaseAuth.instance;
    final firestore = FirebaseFirestore.instance;
    await auth.useAuthEmulator(_host, 9099);
    firestore.useFirestoreEmulator(_host, 8080);
    await auth.signOut();
    // The signed-in user persists on the device; never leave an emulator user
    // behind for the app to use against the real project.
    addTearDown(auth.signOut);
    final user = (await auth.signInAnonymously()).user!;
    final collections = Collections(user.uid);

    Future<AppServices> open() async => AppServices(
      store: await DocumentStore.open(
        firestore,
        collections.all,
        marker: collections.commitMarker,
      ),
      userId: user.uid,
      clock: FixedClock(DateTime.utc(2026, 12, 20, 10)),
      localOffset: Duration.zero,
    );

    final first = await open();
    await SampleData.load(first);
    final before = await fingerprintOf(first);
    await first.store.flush();
    final second = await open();
    expect(await fingerprintOf(second), before);
    final audit = await second.auditor.verify();
    expect(audit.mismatches, isEmpty);
    expect(audit.eventsChecked, greaterThan(60));

    await expectLater(
      firestore
          .collection(const Collections('someone-else').goals)
          .get(const GetOptions(source: Source.server)),
      throwsA(isA<FirebaseException>()),
      reason: 'rules keep other users out',
    );

    await tester.pumpWidget(SparemintApp(services: second));
    await tester.pumpAndSettle();
    expect(
      find.byType(NavigationBar).evaluate().length +
          find.byType(NavigationRail).evaluate().length,
      1,
    );
  });
}
