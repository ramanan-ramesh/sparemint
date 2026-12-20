import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import '../json.dart';
import 'document_store.dart';

class InMemoryDocumentStore implements DocumentStore {
  /// Documents are kept encoded so callers can never mutate stored state.
  final Map<String, Map<String, String>> collections = {};
  final StreamController<Set<String>> _changes =
      StreamController<Set<String>>.broadcast();

  /// Transactions waiting for their turn. The lock is handed from one
  /// transaction straight to the next, so no future outlives a transaction
  /// and the store does not depend on the zone it was created in.
  final Queue<Completer<void>> _waiting = Queue<Completer<void>>();
  bool _busy = false;

  @override
  Stream<Set<String>> get changes => _changes.stream;

  @override
  Future<Json?> get(String collection, String id) async =>
      _decode(collections[collection]?[id]);

  @override
  Future<List<Json>> list(
    String collection, {
    bool Function(Json document)? where,
  }) async {
    final documents = <Json>[];
    for (final encoded in collections[collection]?.values ?? const <String>[]) {
      final document = _decode(encoded)!;
      if (where == null || where(document)) documents.add(document);
    }
    return documents;
  }

  @override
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
      final ops = transaction.ops;
      if (ops.isNotEmpty) {
        await beforeApply(ops);
        applyOps(ops);
        _changes.add({for (final op in ops) op.collection});
        await afterApply(ops);
      }
      return result;
    } finally {
      if (_waiting.isEmpty) {
        _busy = false;
      } else {
        _waiting.removeFirst().complete();
      }
    }
  }

  /// Hook for durable stores. Throwing here aborts the commit.
  Future<void> beforeApply(List<WriteOp> ops) async {}

  Future<void> afterApply(List<WriteOp> ops) async {}

  void applyOps(List<WriteOp> ops) {
    for (final op in ops) {
      if (op.data == null) {
        collections[op.collection]?.remove(op.id);
      } else {
        collections.putIfAbsent(op.collection, () => {})[op.id] = op.data!;
      }
    }
  }

  static Json? _decode(String? encoded) =>
      encoded == null ? null : jsonDecode(encoded) as Json;
}

class _BufferedTransaction implements StoreTransaction {
  _BufferedTransaction(this._store);

  final InMemoryDocumentStore _store;
  final Map<String, Map<String, String?>> _pending = {};

  List<WriteOp> get ops => [
    for (final collection in _pending.entries)
      for (final document in collection.value.entries)
        WriteOp(collection.key, document.key, document.value),
  ];

  @override
  Future<Json?> get(String collection, String id) async {
    final pending = _pending[collection];
    if (pending != null && pending.containsKey(id)) {
      return InMemoryDocumentStore._decode(pending[id]);
    }
    return _store.get(collection, id);
  }

  @override
  Future<List<Json>> list(
    String collection, {
    bool Function(Json document)? where,
  }) async {
    final merged = <String, String?>{
      ...?_store.collections[collection],
      ...?_pending[collection],
    };
    final documents = <Json>[];
    for (final encoded in merged.values) {
      if (encoded == null) continue;
      final document = InMemoryDocumentStore._decode(encoded)!;
      if (where == null || where(document)) documents.add(document);
    }
    return documents;
  }

  @override
  void set(String collection, String id, Json data) {
    _pending.putIfAbsent(collection, () => {})[id] = jsonEncode({
      ...data,
      'id': id,
    });
  }

  @override
  void delete(String collection, String id) {
    _pending.putIfAbsent(collection, () => {})[id] = null;
  }
}
