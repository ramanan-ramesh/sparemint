import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'helpers/firebase_emulator_helper.dart';
import 'tests/authentication.dart';
import 'tests/firestore_round_trip.dart';
import 'tests/insights.dart';

/// Single entry point for every integration test. Start the emulators first:
///
///     firebase emulators:start --only auth,firestore
///     flutter test integration_test/app_test.dart -d windows
///
/// Groups live in `tests/` and get a clean emulator before each test.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(FirebaseEmulatorHelper.configure);
  setUp(FirebaseEmulatorHelper.reset);
  tearDownAll(FirebaseEmulatorHelper.reset);

  authenticationTests();
  firestoreRoundTripTests();
  insightsTests();
}
