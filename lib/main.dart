import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';

import 'app/app.dart';
import 'app/session.dart';
import 'features/accounts/domain/bank_catalogue.dart';
import 'features/auth/data/firebase_auth_service.dart';
import 'features/auth/data/google_auth_flow.dart';
import 'features/auth/data/user_profile_repository.dart';
import 'firebase_options.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
  final firestore = FirebaseFirestore.instance;
  firestore.settings = const Settings(
    persistenceEnabled: true,
    cacheSizeBytes: Settings.CACHE_SIZE_UNLIMITED,
  );
  await BankCatalogue.load();
  runApp(
    SparemintRoot(
      auth: FirebaseAuthService(
        FirebaseAuth.instance,
        google: PlatformGoogleFlow(),
        profiles: UserProfileRepository(firestore),
      ),
      openSession: (user) => openUserSession(firestore, user),
    ),
  );
}
