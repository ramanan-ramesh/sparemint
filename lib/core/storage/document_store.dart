import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';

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

/// The user's Cloud Firestore collections.
///
/// The accounting rules need transactions that query collections and read
/// their own writes. Firestore client transactions cannot do either and fail
/// offline, so [open] loads the user's collections once and transactions run
/// one at a time against that copy. Each commit is written as Firestore
/// batches; Firestore's offline persistence makes them durable on the device
/// and syncs them to the server when a connection is available.
///
/// Some platform plugins (Android) hand concurrent batches to the native SDK
/// in any order, so a batch is only submitted once the previous one has
/// reached the local cache, which a marker document written with every batch
/// reveals.
class DocumentStore implements StoreReader {
  DocumentStore._(this.firestore, this._marker);

  /// Firestore accepts at most this many writes in one batch, and each batch
  /// also rewrites the marker.
  static const _maxBatchWrites = 499;

  final FirebaseFirestore firestore;
  final DocumentReference<Json> _marker;
  final String _session = DateTime.now().microsecondsSinceEpoch.toString();
  int _sequence = 0;
  Future<void> _writer = Future<void>.value();

  /// Documents are kept encoded so callers can never mutate stored state.
  final Map<String, Map<String, String>> _documents = {};
  final Map<String, int> _revisions = {};
  final StreamController<Set<String>> _changes =
      StreamController<Set<String>>.broadcast();
  final Set<Future<void>> _inFlight = {};

  /// Transactions waiting for their turn. The lock is handed from one
  /// transaction straight to the next, so no future outlives a transaction
  /// and the store does not depend on the zone it was created in.
  final Queue<Completer<void>> _waiting = Queue<Completer<void>>();
  bool _busy = false;

  /// Loads [collections] (full paths such as `users/<uid>/accounts`). [marker]
  /// is a document path outside them that the store may overwrite.
  static Future<DocumentStore> open(
    FirebaseFirestore firestore,
    Iterable<String> collections, {
    required String marker,
  }) async {
    final store = DocumentStore._(firestore, firestore.doc(marker));
    await Future.wait([
      for (final collection in collections)
        firestore.collection(collection).get().then((snapshot) {
          store._documents[collection] = {
            for (final document in snapshot.docs)
              document.id: jsonEncode(document.data()),
          };
        }),
    ]);
    return store;
  }

  /// Emits the set of collection paths touched by each committed transaction.
  Stream<Set<String>> get changes => _changes.stream;

  /// How many commits have touched [collection] since the store was opened.
  /// It changes with the commit itself, so a value derived from the
  /// collection can be reused for as long as this number stays the same.
  int revisionOf(String collection) => _revisions[collection] ?? 0;

  /// Completes when every commit so far has been acknowledged by Firestore,
  /// which offline means once a connection is back.
  Future<void> flush() async {
    await _writer;
    await Future.wait(_inFlight.toList());
  }

  @override
  Future<Json?> get(String collection, String id) async =>
      _decode(_documents[collection]?[id]);

  @override
  Future<List<Json>> list(
    String collection, {
    bool Function(Json document)? where,
  }) async => _filter(_documents[collection]?.values, where);

  /// Runs [body] and commits its writes atomically, or not at all when it
  /// throws.
  Future<T> runTransaction<T>(
    Future<T> Function(StoreTransaction transaction) body,
  ) async {
    if (_busy) {
      final turn = Completer<void>();
      _waiting.add(turn);
      await turn.future;
    } else {
      _busy = true;
    }
    try {
      final transaction = _BufferedTransaction(this);
      final result = await body(transaction);
      if (transaction.pending.isNotEmpty) _commit(transaction.pending);
      return result;
    } finally {
      if (_waiting.isEmpty) {
        _busy = false;
      } else {
        _waiting.removeFirst().complete();
      }
    }
  }

  /// Applies [pending] locally and queues it for Firestore. The commit is not
  /// awaited: offline it would only complete once a connection is back.
  void _commit(Map<String, Map<String, String?>> pending) {
    final batches = [firestore.batch()];
    var writes = 0;
    pending.forEach((collection, documents) {
      final local = _documents.putIfAbsent(collection, () => {});
      _revisions[collection] = revisionOf(collection) + 1;
      final reference = firestore.collection(collection);
      documents.forEach((id, encoded) {
        if (writes == _maxBatchWrites) {
          batches.add(firestore.batch());
          writes = 0;
        }
        writes++;
        if (encoded == null) {
          local.remove(id);
          batches.last.delete(reference.doc(id));
        } else {
          local[id] = encoded;
          batches.last.set(reference.doc(id), jsonDecode(encoded) as Json);
        }
      });
    });
    for (final batch in batches) {
      _writer = _writer.then((_) => _submit(batch));
    }
    _changes.add(pending.keys.toSet());
  }

  /// Commits [batch] and completes once it is in the local cache or has been
  /// acknowledged, whichever happens first.
  Future<void> _submit(WriteBatch batch) async {
    final mark = {'session': _session, 'sequence': ++_sequence};
    batch.set(_marker, mark);
    final commit = batch.commit();
    _inFlight.add(commit);
    unawaited(commit.whenComplete(() => _inFlight.remove(commit)));
    var done = false;
    unawaited(commit.then((_) => done = true, onError: (_) => done = true));
    while (!done) {
      try {
        final cached = await _marker.get(
          const GetOptions(source: Source.cache),
        );
        final data = cached.data();
        if (data?['session'] == _session &&
            data?['sequence'] == mark['sequence']) {
          return;
        }
      } on FirebaseException {
        // Not in the cache yet.
      }
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
  }

  static List<Json> _filter(
    Iterable<String?>? encoded,
    bool Function(Json document)? where,
  ) {
    final documents = <Json>[];
    for (final value in encoded ?? const <String?>[]) {
      if (value == null) continue;
      final document = _decode(value)!;
      if (where == null || where(document)) documents.add(document);
    }
    return documents;
  }

  static Json? _decode(String? encoded) =>
      encoded == null ? null : jsonDecode(encoded) as Json;
}

class _BufferedTransaction implements StoreTransaction {
  _BufferedTransaction(this._store);

  final DocumentStore _store;

  /// Encoded documents by collection and id; null marks a delete.
  final Map<String, Map<String, String?>> pending = {};

  @override
  Future<Json?> get(String collection, String id) async {
    final documents = pending[collection];
    if (documents != null && documents.containsKey(id)) {
      return DocumentStore._decode(documents[id]);
    }
    return _store.get(collection, id);
  }

  @override
  Future<List<Json>> list(
    String collection, {
    bool Function(Json document)? where,
  }) async => DocumentStore._filter(
    {...?_store._documents[collection], ...?pending[collection]}.values,
    where,
  );

  @override
  void set(String collection, String id, Json data) {
    pending.putIfAbsent(collection, () => {})[id] = jsonEncode({
      ...data,
      'id': id,
    });
  }

  @override
  void delete(String collection, String id) {
    pending.putIfAbsent(collection, () => {})[id] = null;
  }
}
