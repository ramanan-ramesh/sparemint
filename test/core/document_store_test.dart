import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:sparemint/core/storage/in_memory_document_store.dart';
import 'package:sparemint/core/storage/journaled_document_store.dart';
import 'package:sparemint/core/storage/key_value_backend.dart';

void main() {
  group('InMemoryDocumentStore', () {
    test('commits all writes of a transaction together', () async {
      final store = InMemoryDocumentStore();
      await store.runTransaction((tx) async {
        tx.set('a', '1', {'value': 1});
        tx.set('b', '1', {'value': 2});
        expect(await tx.get('a', '1'), {'value': 1, 'id': '1'});
        expect(await store.get('a', '1'), isNull);
      });
      expect(await store.get('a', '1'), {'value': 1, 'id': '1'});
      expect(await store.list('b'), hasLength(1));
    });

    test('discards every write when the body throws', () async {
      final store = InMemoryDocumentStore();
      await expectLater(
        store.runTransaction((tx) async {
          tx.set('a', '1', {'value': 1});
          throw StateError('boom');
        }),
        throwsStateError,
      );
      expect(await store.list('a'), isEmpty);
    });

    test('runs concurrent transactions one after another', () async {
      final store = InMemoryDocumentStore();
      Future<void> increment() => store.runTransaction((tx) async {
        final current = (await tx.get('c', 'n'))?['value'] as int? ?? 0;
        await Future<void>.delayed(const Duration(milliseconds: 1));
        tx.set('c', 'n', {'value': current + 1});
      });
      await Future.wait([for (var i = 0; i < 20; i++) increment()]);
      expect((await store.get('c', 'n'))!['value'], 20);
    });

    test('returned documents cannot mutate stored state', () async {
      final store = InMemoryDocumentStore();
      await store.runTransaction((tx) async => tx.set('a', '1', {'value': 1}));
      (await store.get('a', '1'))!['value'] = 99;
      expect((await store.get('a', '1'))!['value'], 1);
    });

    test('works in a different zone than the one it was created in', () async {
      // Microtasks of this zone never run, like a fake-async zone that is
      // not being pumped.
      final store = runZoned(
        InMemoryDocumentStore.new,
        zoneSpecification: ZoneSpecification(
          scheduleMicrotask: (self, parent, zone, callback) {},
        ),
      );
      await store
          .runTransaction((tx) async => tx.set('a', '1', {'value': 1}))
          .timeout(const Duration(seconds: 2));
      expect((await store.get('a', '1'))!['value'], 1);
    });

    test('a failed transaction releases the lock for the next one', () async {
      final store = InMemoryDocumentStore();
      final failing = store.runTransaction<void>((tx) async {
        await Future<void>.delayed(const Duration(milliseconds: 1));
        throw StateError('boom');
      });
      final next = store.runTransaction(
        (tx) async => tx.set('a', '1', {'value': 1}),
      );
      await expectLater(failing, throwsStateError);
      await next;
      expect(await store.list('a'), hasLength(1));
    });
  });

  group('JournaledDocumentStore', () {
    test('restores committed data after a restart', () async {
      final backend = MemoryKeyValueBackend();
      final first = await JournaledDocumentStore.open(backend);
      await first.runTransaction((tx) async {
        tx.set('a', '1', {'value': 1});
        tx.set('a', '2', {'value': 2});
      });
      await first.runTransaction((tx) async => tx.delete('a', '2'));

      final second = await JournaledDocumentStore.open(backend);
      expect(await second.list('a'), [
        {'value': 1, 'id': '1'},
      ]);
    });

    test('replays the journal when a flush was interrupted', () async {
      final backend = MemoryKeyValueBackend();
      final first = await JournaledDocumentStore.open(backend);
      backend.failWriteWhen = (key) => key.endsWith('/c/b');
      await first.runTransaction((tx) async {
        tx.set('a', '1', {'value': 1});
        tx.set('b', '1', {'value': 2});
      });

      backend.failWriteWhen = null;
      final second = await JournaledDocumentStore.open(backend);
      expect((await second.get('a', '1'))!['value'], 1);
      expect((await second.get('b', '1'))!['value'], 2);
      expect(backend.values.containsKey('sparemint/journal'), isFalse);
    });

    test('rejects the commit when the journal cannot be written', () async {
      final backend = MemoryKeyValueBackend();
      final store = await JournaledDocumentStore.open(backend);
      backend.failWriteWhen = (key) => key.endsWith('/journal');
      await expectLater(
        store.runTransaction((tx) async => tx.set('a', '1', {'value': 1})),
        throwsStateError,
      );
      expect(await store.get('a', '1'), isNull);

      backend.failWriteWhen = null;
      final reopened = await JournaledDocumentStore.open(backend);
      expect(await reopened.get('a', '1'), isNull);
    });
  });
}
