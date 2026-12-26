import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';

import '../domain/auth_service.dart';
import 'google_auth_flow.dart';
import 'user_profile_repository.dart';

class FirebaseAuthService implements AuthService {
  FirebaseAuthService(this._auth, {required this._google, this._profiles}) {
    // Sequential, so a user is published only after its token check.
    _subscription = _auth.userChanges().asyncMap(_ensureFreshToken).listen((_) {
      _restored = true;
      _publish();
    });
  }

  final FirebaseAuth _auth;
  final GoogleAuthFlow _google;
  final UserProfileRepository? _profiles;
  final _controller = StreamController<AuthUser?>.broadcast();
  late final StreamSubscription<void> _subscription;
  final Map<String, Future<void>> _tokenChecks = {};
  bool _restored = false;
  String? _recorded;
  AuthCredential? _pendingCredential;
  String? _pendingEmail;

  @override
  AuthUser? get current => _map(_auth.currentUser);

  @override
  Stream<AuthUser?> get changes async* {
    if (_restored) yield current;
    yield* _controller.stream;
  }

  @override
  bool get googleAvailable => _google.available;

  @override
  String? get pendingLinkEmail => _pendingEmail;

  /// Emits the current user and keeps their profile document up to date.
  /// Some platforms do not report reloads and links through userChanges, so
  /// every operation that changes the user publishes as well.
  void _publish() {
    final user = current;
    _controller.add(user);
    final profiles = _profiles;
    if (user == null || user.needsVerification || profiles == null) return;
    final signature = [
      user.uid,
      user.email,
      user.methods.map((method) => method.name).toList()..sort(),
      user.lastSignInAt,
    ].join('|');
    if (signature == _recorded) return;
    _recorded = signature;
    unawaited(profiles.record(user).catchError((Object _) => _recorded = null));
  }

  /// Firestore's rules read `email_verified` from the ID token, which keeps
  /// its old value after a reload reports the address as verified. Refreshes
  /// the token once per user before that user is published as verified, so
  /// the session and profile never hit the rules with a stale token.
  Future<void> _ensureFreshToken(User? user) async {
    if (user == null || !user.emailVerified) return;
    await (_tokenChecks[user.uid] ??= () async {
      try {
        final token = await user.getIdTokenResult();
        if (token.claims?['email_verified'] != true) {
          await user.getIdToken(true);
        }
      } on FirebaseAuthException {
        // Offline: Firestore refreshes the token itself once it reconnects.
        unawaited(_tokenChecks.remove(user.uid));
      }
    }());
  }

  Future<void> dispose() async {
    await _subscription.cancel();
    await _controller.close();
  }

  static AuthUser? _map(User? user) => user == null
      ? null
      : AuthUser(
          uid: user.uid,
          email: user.email,
          displayName: user.displayName,
          emailVerified: user.emailVerified,
          createdAt: user.metadata.creationTime,
          lastSignInAt: user.metadata.lastSignInTime,
          methods: {
            for (final info in user.providerData)
              if (info.providerId == EmailAuthProvider.PROVIDER_ID)
                AuthMethod.password
              else if (info.providerId == GoogleAuthProvider.PROVIDER_ID)
                AuthMethod.google,
          },
        );

  Future<T> _guard<T>(Future<T> Function() action) async {
    try {
      return await action();
    } on FirebaseAuthException catch (error) {
      throw _translate(error);
    }
  }

  /// Reloads the user so a verification done elsewhere shows up, then
  /// publishes it once its token agrees.
  Future<void> _reload(User user) async {
    await user.reload();
    await _ensureFreshToken(_auth.currentUser);
    _publish();
  }

  @override
  Future<void> signInWithEmail(String email, String password) =>
      _guard(() async {
        final credential = await _auth.signInWithEmailAndPassword(
          email: email.trim(),
          password: password,
        );
        final user = credential.user!;
        final pending = _pendingCredential;
        if (pending != null &&
            (_pendingEmail == null || _sameEmail(email, _pendingEmail))) {
          await user.linkWithCredential(pending);
        }
        _clearPending();
        await _reload(user);
      });

  @override
  Future<void> register(String email, String password) => _guard(() async {
    _clearPending();
    final credential = await _auth.createUserWithEmailAndPassword(
      email: email.trim(),
      password: password,
    );
    await credential.user!.sendEmailVerification();
    _publish();
  });

  @override
  Future<void> signInWithGoogle() => _guard(() async {
    _requireGoogle();
    try {
      final credential = await _google.signIn(_auth);
      if (credential == null) {
        throw const AuthFailure('', kind: AuthFailureKind.cancelled);
      }
      _clearPending();
      await _reload(credential.user!);
    } on FirebaseAuthException catch (error) {
      // Windows reports the plural form.
      if (error.code.startsWith('account-exists-with-different-credential') &&
          error.credential != null) {
        _pendingCredential = error.credential;
        _pendingEmail = error.email;
        throw AuthFailure(
          '${error.email ?? 'This email'} already has a Sparemint account. '
          'Sign in with its password once to add Google to it.',
          kind: AuthFailureKind.linkRequired,
        );
      }
      rethrow;
    }
  });

  @override
  Future<void> sendVerificationEmail() =>
      _guard(() => _requireUser().sendEmailVerification());

  @override
  Future<bool> refreshVerification() => _guard(() async {
    await _reload(_requireUser());
    return _auth.currentUser?.emailVerified ?? false;
  });

  @override
  Future<void> linkEmail(String email, String password) => _guard(() async {
    final user = _requireUser();
    final address = user.email ?? email.trim();
    await user.linkWithCredential(
      EmailAuthProvider.credential(email: address, password: password),
    );
    if (!user.emailVerified) await user.sendEmailVerification();
    await _reload(user);
  });

  @override
  Future<void> linkGoogle() => _guard(() async {
    _requireGoogle();
    final credential = await _google.link(_requireUser());
    if (credential == null) {
      throw const AuthFailure('', kind: AuthFailureKind.cancelled);
    }
    await _reload(credential.user!);
  });

  @override
  Future<void> sendPasswordReset(String email) =>
      _guard(() => _auth.sendPasswordResetEmail(email: email.trim()));

  @override
  Future<void> signOut() async {
    _clearPending();
    _recorded = null;
    await _google.signOut();
    await _auth.signOut();
    _publish();
  }

  User _requireUser() =>
      _auth.currentUser ?? (throw const AuthFailure('You are not signed in.'));

  void _requireGoogle() {
    if (!_google.available) {
      throw const AuthFailure(
        'Google sign-in is not available on this platform.',
      );
    }
  }

  void _clearPending() {
    _pendingCredential = null;
    _pendingEmail = null;
  }

  static bool _sameEmail(String a, String? b) =>
      b != null && a.trim().toLowerCase() == b.toLowerCase();

  static AuthFailure _translate(FirebaseAuthException error) {
    const cancelCodes = {
      'canceled',
      'popup-closed-by-user',
      'cancelled-popup-request',
      'web-context-canceled',
    };
    if (cancelCodes.contains(error.code)) {
      return const AuthFailure('', kind: AuthFailureKind.cancelled);
    }
    return switch (error.code) {
      'invalid-email' => const AuthFailure(
        'That email address is not valid.',
        field: AuthField.email,
      ),
      'user-not-found' => const AuthFailure(
        'No account uses this email. Register instead.',
        field: AuthField.email,
      ),
      'email-already-in-use' => const AuthFailure(
        'An account already uses this email. Sign in instead, or continue '
        'with Google if that is how you signed up.',
        field: AuthField.email,
      ),
      'wrong-password' || 'invalid-credential' => const AuthFailure(
        'Email or password is incorrect.',
        field: AuthField.password,
      ),
      'weak-password' => const AuthFailure(
        'Choose a stronger password.',
        field: AuthField.password,
      ),
      'user-disabled' => const AuthFailure('This account has been disabled.'),
      'too-many-requests' => const AuthFailure(
        'Too many attempts. Try again in a few minutes.',
      ),
      'network-request-failed' => const AuthFailure(
        'No connection. Check your network.',
      ),
      'credential-already-in-use' || 'provider-already-linked' =>
        const AuthFailure('That sign-in method already belongs to an account.'),
      'requires-recent-login' => const AuthFailure(
        'Sign out and in again to do this.',
      ),
      'operation-not-allowed' => const AuthFailure(
        'This sign-in method is not enabled for the project.',
      ),
      _ => AuthFailure(error.message ?? 'Something went wrong. Try again.'),
    };
  }
}
