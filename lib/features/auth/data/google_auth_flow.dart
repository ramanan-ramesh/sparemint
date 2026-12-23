import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';

/// How the app obtains a Google identity. Kept apart from
/// [FirebaseAuthService] so tests can supply an emulator credential instead of
/// the platform account picker.
abstract class GoogleAuthFlow {
  bool get available;

  /// Signs in with Google; null when the user cancelled.
  Future<UserCredential?> signIn(FirebaseAuth auth);

  /// Adds Google to [user]; null when the user cancelled.
  Future<UserCredential?> link(User user);

  Future<void> signOut();
}

/// Flows that first obtain a Google [AuthCredential] and then hand it to
/// Firebase. A collision error carries the credential and email so the
/// caller can link them after the user proves ownership of the account.
abstract class CredentialGoogleFlow implements GoogleAuthFlow {
  String? _lastEmail;

  /// The chosen account's credential and email; null when cancelled.
  Future<(AuthCredential, String?)?> obtainCredential();

  @override
  Future<UserCredential?> signIn(FirebaseAuth auth) async {
    final obtained = await obtainCredential();
    if (obtained == null) return null;
    final (credential, email) = obtained;
    _lastEmail = email;
    try {
      return await auth.signInWithCredential(credential);
    } on FirebaseAuthException catch (error) {
      throw FirebaseAuthException(
        code: error.code,
        message: error.message,
        email: error.email ?? _lastEmail,
        credential: error.credential ?? credential,
      );
    }
  }

  @override
  Future<UserCredential?> link(User user) async {
    final obtained = await obtainCredential();
    if (obtained == null) return null;
    return user.linkWithCredential(obtained.$1);
  }
}

/// Popup on the web, the native account picker on Android. Other platforms
/// (Windows) have no supported Google sign-in.
class PlatformGoogleFlow extends CredentialGoogleFlow {
  Future<void>? _initialized;

  GoogleAuthProvider get _provider => GoogleAuthProvider()
    ..addScope('email')
    ..addScope('profile');

  @override
  bool get available =>
      kIsWeb || defaultTargetPlatform == TargetPlatform.android;

  @override
  Future<UserCredential?> signIn(FirebaseAuth auth) =>
      kIsWeb ? auth.signInWithPopup(_provider) : super.signIn(auth);

  @override
  Future<UserCredential?> link(User user) =>
      kIsWeb ? user.linkWithPopup(_provider) : super.link(user);

  @override
  Future<(AuthCredential, String?)?> obtainCredential() async {
    // The web client id comes from google-services.json on Android.
    await (_initialized ??= GoogleSignIn.instance.initialize());
    try {
      final account = await GoogleSignIn.instance.authenticate();
      final idToken = account.authentication.idToken;
      if (idToken == null) return null;
      return (GoogleAuthProvider.credential(idToken: idToken), account.email);
    } on GoogleSignInException catch (error) {
      if (error.code == GoogleSignInExceptionCode.canceled ||
          error.code == GoogleSignInExceptionCode.interrupted) {
        return null;
      }
      throw FirebaseAuthException(
        code: 'google-sign-in-failed',
        message: error.description ?? 'Google sign-in failed.',
      );
    }
  }

  @override
  Future<void> signOut() async {
    if (!kIsWeb && _initialized != null) {
      await GoogleSignIn.instance.signOut();
    }
  }
}
