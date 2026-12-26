import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import '../core/storage/collections.dart';
import '../core/storage/document_store.dart';
import '../features/auth/domain/auth_service.dart';
import '../features/ingestion/data/android_sms_gateway.dart';
import 'app_services.dart';

/// Loads [user]'s data from [firestore] and wires the app's services to it.
/// Shared by `main.dart` and the integration tests so both open a session
/// the same way.
Future<AppServices> openUserSession(
  FirebaseFirestore firestore,
  AuthUser user,
) async {
  final collections = Collections(user.uid);
  final store = await DocumentStore.open(
    firestore,
    collections.all,
    marker: collections.commitMarker,
  );
  final services = AppServices(
    store: store,
    userId: user.uid,
    countBuiltInRules: false,
    smsGateway: !kIsWeb && defaultTargetPlatform == TargetPlatform.android
        ? AndroidSmsGateway()
        : null,
  );
  await services.categories.load();
  return services;
}
