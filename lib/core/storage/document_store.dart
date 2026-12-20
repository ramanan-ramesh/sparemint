import '../json.dart';

/// Read access to user-scoped document collections. Returned documents are
/// detached copies and always carry their `id`.
abstract class StoreReader {
  Future<Json?> get(String collection, String id);

  Future<List<Json>> list(
    String collection, {
    bool Function(Json document)? where,
  });
}

/// Writes are buffered and become visible to other readers only when the
/// surrounding transaction commits. Reads inside the transaction see them.
abstract class StoreTransaction implements StoreReader {
  void set(String collection, String id, Json data);

  void delete(String collection, String id);
}

/// A document database with Firestore-shaped collection paths. Transactions
/// run one at a time and commit atomically, or not at all when the body throws.
abstract class DocumentStore implements StoreReader {
  Future<T> runTransaction<T>(
    Future<T> Function(StoreTransaction transaction) body,
  );

  /// Emits the set of collection paths touched by each committed transaction.
  Stream<Set<String>> get changes;
}

class WriteOp {
  const WriteOp(this.collection, this.id, this.data);

  factory WriteOp.fromJson(Json json) => WriteOp(
    json['c'] as String,
    json['i'] as String,
    json['d'] as String?,
  );

  final String collection;
  final String id;

  /// Encoded document, or null for a delete.
  final String? data;

  Json toJson() => {'c': collection, 'i': id, 'd': data};
}
