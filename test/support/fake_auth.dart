import 'dart:async';

import 'package:sparemint/features/auth/domain/auth_service.dart';

/// In-memory [AuthService] that mirrors Firebase's rules: one account per
/// email, new password accounts start unverified, and Google signs into an
/// existing account of the same email only after its password is used once.
class FakeAuthService implements AuthService {
  FakeAuthService({AuthUser? signedIn, this.googleAvailable = true})
    : _current = signedIn;

  final _controller = StreamController<AuthUser?>.broadcast();
  final Map<String, String> _passwords = {};
  final Map<String, AuthUser> _accounts = {};
  AuthUser? _current;
  String? _pendingEmail;

  /// Email that [signInWithGoogle] and [linkGoogle] use.
  String googleEmail = 'user@example.com';

  /// How many verification emails were sent.
  int verificationEmails = 0;

  @override
  final bool googleAvailable;

  @override
  AuthUser? get current => _current;

  @override
  String? get pendingLinkEmail => _pendingEmail;

  @override
  Stream<AuthUser?> get changes async* {
    yield _current;
    yield* _controller.stream;
  }

  void _emit(AuthUser? user) {
    if (user?.email != null) _accounts[user!.email!] = user;
    _current = user;
    _controller.add(user);
  }

  AuthUser _copy(
    AuthUser user, {
    String? email,
    bool? emailVerified,
    Set<AuthMethod>? methods,
  }) => AuthUser(
    uid: user.uid,
    email: email ?? user.email,
    emailVerified: emailVerified ?? user.emailVerified,
    methods: methods ?? user.methods,
  );

  /// Creates an account directly, as if made earlier on another device.
  AuthUser seed(String email, String password, {bool verified = true}) {
    _passwords[email] = password;
    final user = AuthUser(
      uid: 'uid-$email',
      email: email,
      emailVerified: verified,
      methods: const {AuthMethod.password},
    );
    _accounts[email] = user;
    return user;
  }

  /// Marks [email] verified, as clicking the emailed link would.
  void verify(String email) {
    _accounts[email] = _copy(_accounts[email]!, emailVerified: true);
  }

  @override
  Future<void> register(String email, String password) async {
    if (_accounts.containsKey(email)) {
      throw const AuthFailure(
        'An account already uses this email.',
        field: AuthField.email,
      );
    }
    seed(email, password, verified: false);
    verificationEmails++;
    _emit(_accounts[email]);
  }

  @override
  Future<void> signInWithEmail(String email, String password) async {
    if (_passwords[email] != password) {
      throw const AuthFailure(
        'Email or password is incorrect.',
        field: AuthField.password,
      );
    }
    var user = _accounts[email]!;
    if (_pendingEmail == email) {
      user = _copy(user, methods: {...user.methods, AuthMethod.google});
      _pendingEmail = null;
    }
    _emit(user);
  }

  @override
  Future<void> signInWithGoogle() async {
    final existing = _accounts[googleEmail];
    if (existing != null && !existing.methods.contains(AuthMethod.google)) {
      _pendingEmail = googleEmail;
      throw AuthFailure(
        '$googleEmail already has a Sparemint account. Sign in with its '
        'password once to add Google to it.',
        kind: AuthFailureKind.linkRequired,
      );
    }
    _emit(
      existing ??
          AuthUser(
            uid: 'uid-$googleEmail',
            email: googleEmail,
            emailVerified: true,
            methods: const {AuthMethod.google},
          ),
    );
  }

  @override
  Future<void> sendVerificationEmail() async => verificationEmails++;

  @override
  Future<bool> refreshVerification() async {
    final user = _current!;
    _emit(user.email == null ? user : _accounts[user.email!]);
    return _current!.emailVerified;
  }

  @override
  Future<void> linkEmail(String email, String password) async {
    final user = _current!;
    final address = user.email ?? email;
    _passwords[address] = password;
    if (!user.emailVerified) verificationEmails++;
    _emit(
      _copy(
        user,
        email: address,
        methods: {...user.methods, AuthMethod.password},
      ),
    );
  }

  @override
  Future<void> linkGoogle() async {
    final user = _current!;
    _emit(
      _copy(
        user,
        email: user.email ?? googleEmail,
        emailVerified: user.emailVerified || user.email == null,
        methods: {...user.methods, AuthMethod.google},
      ),
    );
  }

  @override
  Future<void> sendPasswordReset(String email) async {}

  @override
  Future<void> signOut() async {
    _pendingEmail = null;
    _emit(null);
  }
}
