import 'package:cloud_firestore/cloud_firestore.dart';

import '../domain/auth_service.dart';

/// The profile document at `users/{uid}`: who the account belongs to and how
/// it signs in. The user's financial data lives in sub-collections of the
/// same document, so it follows the uid, which linking never changes.
class UserProfileRepository {
  UserProfileRepository(this._firestore);

  final FirebaseFirestore _firestore;

  static const collection = 'users';

  DocumentReference<Map<String, dynamic>> document(String uid) =>
      _firestore.collection(collection).doc(uid);

  /// Writes the profile of a user that may use the app.
  Future<void> record(AuthUser user) =>
      document(user.uid).set(toDocument(user), SetOptions(merge: true));

  static Map<String, dynamic> toDocument(AuthUser user) => {
    'email': user.email,
    'displayName': user.displayName,
    'emailVerified': user.emailVerified,
    'signInMethods': [for (final method in user.methods) method.name]..sort(),
    'createdAt': user.createdAt == null
        ? null
        : Timestamp.fromDate(user.createdAt!),
    'lastSignInAt': user.lastSignInAt == null
        ? null
        : Timestamp.fromDate(user.lastSignInAt!),
  };
}
