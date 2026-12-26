import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:sparemint/firebase_options.dart';

/// Talks to the Firebase emulators started with
/// `firebase emulators:start --only auth,firestore`. Production code never
/// knows about them; only the integration tests connect here.
///
/// The host defaults to the machine running the tests (`10.0.2.2` from an
/// Android emulator). Override with `--dart-define=FIREBASE_EMULATOR_HOST=...`
/// for a physical device.
abstract final class FirebaseEmulatorHelper {
  static const authPort = 9099;
  static const firestorePort = 8080;

  static const _hostOverride = String.fromEnvironment('FIREBASE_EMULATOR_HOST');

  static String get host => _hostOverride.isNotEmpty
      ? _hostOverride
      : !kIsWeb && defaultTargetPlatform == TargetPlatform.android
      ? '10.0.2.2'
      : '127.0.0.1';

  static bool _configured = false;

  static FirebaseAuth get auth => FirebaseAuth.instance;
  static FirebaseFirestore get firestore => FirebaseFirestore.instance;
  static String get projectId => Firebase.app().options.projectId;

  /// Initialises Firebase once and points Auth and Firestore at the
  /// emulators. The local cache is off so every read reflects the emulator.
  static Future<void> configure() async {
    if (_configured) return;
    await Firebase.initializeApp(
      options: DefaultFirebaseOptions.currentPlatform,
    );
    firestore.settings = const Settings(persistenceEnabled: false);
    firestore.useFirestoreEmulator(host, firestorePort);
    await auth.useAuthEmulator(host, authPort);
    _configured = true;
  }

  /// Signs out and wipes every emulator account and document. The signed-in
  /// user persists on the device, so never leave an emulator user behind.
  static Future<void> reset() async {
    await auth.signOut();
    await _send('DELETE', _authAdmin('accounts'));
    await _send(
      'DELETE',
      Uri.http(
        '$host:$firestorePort',
        '/emulator/v1/projects/$projectId/databases/(default)/documents',
      ),
    );
  }

  /// Creates a password account without signing in, as if it had been
  /// registered earlier on another device.
  static Future<String> createUser(
    String email,
    String password, {
    bool verified = true,
  }) async {
    final created = await _send('POST', _identityToolkit('accounts:signUp'), {
      'email': email,
      'password': password,
    });
    final uid = created['localId'] as String;
    if (verified) {
      await _send(
        'POST',
        _identityToolkit('projects/$projectId/accounts:update'),
        {'localId': uid, 'emailVerified': true},
      );
    }
    return uid;
  }

  /// Opens the newest verification link sent to [email], as the user would
  /// from their inbox.
  static Future<void> verifyEmail(String email) async {
    final links = await verificationLinks(email);
    if (links.isEmpty) throw StateError('No verification email for $email');
    await _send('GET', Uri.parse(links.last));
  }

  /// Verification links the emulator has "sent" to [email], oldest first.
  static Future<List<String>> verificationLinks(String email) async {
    final body = await _send('GET', _authAdmin('oobCodes'));
    return [
      for (final code
          in (body['oobCodes'] as List? ?? const [])
              .cast<Map<dynamic, dynamic>>())
        if (code['requestType'] == 'VERIFY_EMAIL' &&
            (code['email'] as String).toLowerCase() == email.toLowerCase())
          code['oobLink'] as String,
    ];
  }

  /// Sign-in providers on the account with [uid], e.g. `password`,
  /// `google.com`.
  static Future<Set<String>> providersOf(String uid) async {
    final body = await _send(
      'POST',
      _identityToolkit('projects/$projectId/accounts:lookup'),
      {
        'localId': [uid],
      },
    );
    final user = (body['users'] as List).cast<Map<dynamic, dynamic>>().single;
    return {
      for (final info
          in (user['providerUserInfo'] as List? ?? const [])
              .cast<Map<dynamic, dynamic>>())
        info['providerId'] as String,
    };
  }

  /// A Google ID token the Auth emulator accepts in place of a signed one.
  static String googleIdToken({
    required String email,
    bool emailVerified = true,
  }) => jsonEncode({
    'sub': 'google-$email',
    'email': email,
    'email_verified': emailVerified,
    'name': email.split('@').first,
  });

  static Uri _authAdmin(String path) =>
      Uri.http('$host:$authPort', '/emulator/v1/projects/$projectId/$path');

  static Uri _identityToolkit(String path) => Uri.http(
    '$host:$authPort',
    '/identitytoolkit.googleapis.com/v1/$path',
    {'key': 'emulator'},
  );

  static Future<Map<String, dynamic>> _send(
    String method,
    Uri uri, [
    Object? body,
  ]) async {
    final request = http.Request(method, uri)
      ..headers['Authorization'] = 'Bearer owner';
    if (body != null) {
      request
        ..headers['Content-Type'] = 'application/json'
        ..body = jsonEncode(body);
    }
    final response = await http.Response.fromStream(await request.send());
    if (response.statusCode >= 300) {
      throw StateError(
        '$method $uri failed (${response.statusCode}): ${response.body}',
      );
    }
    try {
      final decoded = jsonDecode(response.body);
      return decoded is Map<String, dynamic> ? decoded : const {};
    } on FormatException {
      // The verification link answers with an HTML page.
      return const {};
    }
  }
}
