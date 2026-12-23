enum AuthMethod { password, google }

/// The Firebase user as the app sees it. Users from before sign-in existed are
/// anonymous: they have no [methods] and are asked to add one.
class AuthUser {
  const AuthUser({
    required this.uid,
    this.email,
    this.displayName,
    this.emailVerified = false,
    this.methods = const {},
    this.createdAt,
    this.lastSignInAt,
  });

  final String uid;
  final String? email;
  final String? displayName;
  final bool emailVerified;
  final Set<AuthMethod> methods;
  final DateTime? createdAt;
  final DateTime? lastSignInAt;

  bool get isAnonymous => methods.isEmpty;

  /// A named account must confirm its email before it can open any data.
  bool get needsVerification => !isAnonymous && !emailVerified;

  String get label =>
      displayName?.isNotEmpty == true ? displayName! : email ?? 'Guest';
}

enum AuthFailureKind {
  /// A message for the user; nothing else to do.
  general,

  /// The Google account's email belongs to an account Firebase will not merge
  /// on its own. Signing in with that account's password links Google to it.
  linkRequired,

  /// The user closed the sign-in window; not worth reporting.
  cancelled,
}

/// The form field a failure is about, so the UI can show it inline.
enum AuthField { email, password }

/// Rules for new passwords; existing passwords are only checked by Firebase.
abstract final class PasswordPolicy {
  static const description =
      'At least 8 characters with an uppercase letter, a lowercase letter '
      'and a number';

  /// Null when [password] satisfies the policy, else [description].
  static String? check(String password) =>
      password.length >= 8 &&
          RegExp('[A-Z]').hasMatch(password) &&
          RegExp('[a-z]').hasMatch(password) &&
          RegExp('[0-9]').hasMatch(password)
      ? null
      : description;
}

/// Null when [value] looks like an email address.
String? checkEmail(String value) =>
    RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(value.trim())
    ? null
    : 'Enter a valid email address';

class AuthFailure implements Exception {
  const AuthFailure(
    this.message, {
    this.kind = AuthFailureKind.general,
    this.field,
  });

  final String message;
  final AuthFailureKind kind;
  final AuthField? field;

  @override
  String toString() => message;
}

/// Account management. Each user's data lives under their own uid. Methods
/// added to an account (password, Google) keep that uid, which is how
/// accounts are merged without moving data.
abstract class AuthService {
  /// The signed-in user, whether or not their email is verified.
  AuthUser? get current;

  /// [current] whenever it changes, starting with the current value once the
  /// persisted session has been restored.
  Stream<AuthUser?> get changes;

  /// Whether Google sign-in can run on this platform.
  bool get googleAvailable;

  /// Email of the account a pending Google sign-in will be merged into, set
  /// after an [AuthFailureKind.linkRequired] failure.
  String? get pendingLinkEmail;

  /// Signs in. An unverified account stays signed in but must verify before
  /// it can use the app ([AuthUser.needsVerification]).
  Future<void> signInWithEmail(String email, String password);

  /// Creates an account and sends the verification email.
  Future<void> register(String email, String password);

  Future<void> signInWithGoogle();

  /// Sends the verification email to the signed-in user again.
  Future<void> sendVerificationEmail();

  /// Reloads the signed-in user; true once their email is verified.
  Future<bool> refreshVerification();

  /// Adds a password to the signed-in account. Accounts that already have an
  /// email keep it; an anonymous account takes [email] and must verify it.
  Future<void> linkEmail(String email, String password);

  /// Adds Google to the signed-in account.
  Future<void> linkGoogle();

  Future<void> sendPasswordReset(String email);

  Future<void> signOut();
}
