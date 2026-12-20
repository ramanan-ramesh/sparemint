import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app/app.dart';
import 'app/app_services.dart';
import 'app/shared_preferences_backend.dart';
import 'core/storage/journaled_document_store.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final store = await JournaledDocumentStore.open(
    SharedPreferencesBackend(await SharedPreferences.getInstance()),
  );
  runApp(SparemintApp(services: AppServices(store: store)));
}
