import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sparemint/app/app.dart';
import 'package:sparemint/app/app_services.dart';
import 'package:sparemint/app/sample_data.dart';
import 'package:sparemint/core/clock.dart';
import 'package:sparemint/core/storage/collections.dart';
import 'package:sparemint/core/storage/document_store.dart';

import '../helpers/firebase_emulator_helper.dart';
import '../helpers/fingerprint.dart';

/// Everything the app writes survives a reload from Firestore.
void firestoreRoundTripTests() {
  group('Firestore', () {
    testWidgets('the app state round-trips through Firestore', (tester) async {
      final auth = FirebaseEmulatorHelper.auth;
      final firestore = FirebaseEmulatorHelper.firestore;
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
            .collection(const Collections('someone-else').accounts)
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
  });
}
