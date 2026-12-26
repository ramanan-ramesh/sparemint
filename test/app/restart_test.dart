import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sparemint/app/app_services.dart';
import 'package:sparemint/app/sample_data.dart';
import 'package:sparemint/core/clock.dart';
import 'package:sparemint/core/storage/document_store.dart';

import '../support/test_store.dart';
import '../../integration_test/helpers/fingerprint.dart';

void main() {
  test('the whole app state survives a restart unchanged', () async {
    final firestore = FakeFirebaseFirestore();
    AppServices open(DocumentStore store) => AppServices(
      store: store,
      clock: FixedClock(DateTime.utc(2026, 12, 20, 10)),
      localOffset: Duration.zero,
    );

    final first = open(await openTestStore(firestore));
    await SampleData.load(first);
    final before = await fingerprintOf(first);
    await first.store.flush();

    final second = open(await openTestStore(firestore));
    expect(await fingerprintOf(second), before);

    final audit = await second.auditor.verify();
    expect(audit.mismatches, isEmpty);
    expect(audit.eventsChecked, greaterThan(40));

    final persisted = firestore.dump();
    expect(persisted.contains('482913'), isFalse, reason: 'OTP');
    expect(persisted.contains('Do not share'), isFalse, reason: 'message text');
    expect(persisted.contains('Contact your branch'), isFalse);
  });
}
