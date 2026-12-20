import 'dart:convert';

import '../json.dart';
import 'document_store.dart';
import 'in_memory_document_store.dart';
import 'key_value_backend.dart';

/// Durable local store. Every commit is first appended to a write-ahead
/// journal, then flushed to one key per collection. A commit interrupted
/// after the journal write is replayed on the next [open], so a transaction
/// is either fully visible after a restart or not at all.
class JournaledDocumentStore extends InMemoryDocumentStore {
  JournaledDocumentStore._(this._backend, this._namespace);

  final KeyValueBackend _backend;
  final String _namespace;
  final List<WriteOp> _journal = [];
  final Set<String> _dirty = {};
  final Set<String> _persistedCollections = {};

  String get _journalKey => '$_namespace/journal';
  String get _manifestKey => '$_namespace/manifest';
  String _collectionKey(String collection) => '$_namespace/c/$collection';

  static Future<JournaledDocumentStore> open(
    KeyValueBackend backend, {
    String namespace = 'sparemint',
  }) async {
    final store = JournaledDocumentStore._(backend, namespace);
    await store._load();
    return store;
  }

  Future<void> _load() async {
    final manifest = await _backend.read(_manifestKey);
    if (manifest != null) {
      for (final collection in List<String>.from(
        jsonDecode(manifest) as List,
      )) {
        _persistedCollections.add(collection);
        final encoded = await _backend.read(_collectionKey(collection));
        if (encoded == null) continue;
        collections[collection] = Map<String, String>.from(
          jsonDecode(encoded) as Map,
        );
      }
    }
    final journal = await _backend.read(_journalKey);
    if (journal == null) return;
    final ops = [
      for (final op in jsonDecode(journal) as List)
        WriteOp.fromJson(op as Json),
    ];
    applyOps(ops);
    _journal.addAll(ops);
    _dirty.addAll(ops.map((op) => op.collection));
    await _flush();
  }

  @override
  Future<void> beforeApply(List<WriteOp> ops) async {
    _journal.addAll(ops);
    try {
      await _backend.write(_journalKey, jsonEncode(_journal));
    } catch (_) {
      _journal.removeRange(_journal.length - ops.length, _journal.length);
      rethrow;
    }
  }

  @override
  Future<void> afterApply(List<WriteOp> ops) async {
    _dirty.addAll(ops.map((op) => op.collection));
    try {
      await _flush();
    } catch (_) {
      // The journal still holds the commit and is replayed by the next
      // successful flush or the next open.
    }
  }

  Future<void> _flush() async {
    if (!_persistedCollections.containsAll(_dirty)) {
      final manifest = {..._persistedCollections, ..._dirty}.toList()..sort();
      await _backend.write(_manifestKey, jsonEncode(manifest));
      _persistedCollections.addAll(_dirty);
    }
    for (final collection in _dirty.toList()) {
      await _backend.write(
        _collectionKey(collection),
        jsonEncode(collections[collection] ?? const <String, String>{}),
      );
      _dirty.remove(collection);
    }
    await _backend.remove(_journalKey);
    _journal.clear();
  }
}
