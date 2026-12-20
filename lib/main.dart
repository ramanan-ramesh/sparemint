import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';

import 'app/app.dart';
import 'app/app_services.dart';
import 'core/storage/collections.dart';
import 'core/storage/document_store.dart';
import 'firebase_options.dart';

/// Host of the Firebase Auth and Firestore emulators, for example
/// `--dart-define=FIREBASE_EMULATOR_HOST=127.0.0.1` (`10.0.2.2` from an
/// Android emulator). Unset means the real Firebase project.
const _emulatorHost = String.fromEnvironment('FIREBASE_EMULATOR_HOST');

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
  final auth = FirebaseAuth.instance;
  final firestore = FirebaseFirestore.instance;
  if (_emulatorHost.isNotEmpty) {
    await auth.useAuthEmulator(_emulatorHost, 9099);
    firestore.useFirestoreEmulator(_emulatorHost, 8080);
  }
  firestore.settings = const Settings(
    persistenceEnabled: true,
    cacheSizeBytes: Settings.CACHE_SIZE_UNLIMITED,
  );
  final user = auth.currentUser ?? (await auth.signInAnonymously()).user!;
  final collections = Collections(user.uid);
  final store = await DocumentStore.open(
    firestore,
    collections.all,
    marker: collections.commitMarker,
  );
  runApp(
    SparemintApp(
      services: AppServices(store: store, userId: user.uid),
    ),
  );
}
