import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sparemint/core/storage/document_store.dart';

void main() {
  late FakeFirebaseFirestore firestore;
  late DocumentStore store;

  Future<DocumentStore> open() =>
      DocumentStore.open(firestore, ['a', 'b'], marker: 'meta/commit');

  setUp(() async {
    firestore = FakeFirebaseFirestore();
    store = await open();
  });

  test('commits all writes of a transaction together', () async {
    await store.runTransaction((tx) async {
      tx.set('a', '1', {'value': 1});
      tx.set('b', '1', {'value': 2});
      expect(await tx.get('a', '1'), {'value': 1, 'id': '1'});
      expect(await tx.list('a'), hasLength(1));
      expect(await store.get('a', '1'), isNull);
    });
    expect(await store.get('a', '1'), {'value': 1, 'id': '1'});
    expect(await store.list('b'), hasLength(1));
  });

  test('discards every write when the body throws', () async {
    await expectLater(
      store.runTransaction((tx) async {
        tx.set('a', '1', {'value': 1});
        throw StateError('boom');
      }),
      throwsStateError,
    );
    await store.flush();
    expect(await store.list('a'), isEmpty);
    expect((await firestore.collection('a').get()).docs, isEmpty);
  });

  test('runs concurrent transactions one after another', () async {
    Future<void> increment() => store.runTransaction((tx) async {
      final current = (await tx.get('c', 'n'))?['value'] as int? ?? 0;
      await Future<void>.delayed(const Duration(milliseconds: 1));
      tx.set('c', 'n', {'value': current + 1});
    });
    await Future.wait([for (var i = 0; i < 20; i++) increment()]);
    expect((await store.get('c', 'n'))!['value'], 20);
  });

  test('a failed transaction releases the lock for the next one', () async {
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

  test('returned documents cannot mutate stored state', () async {
    await store.runTransaction((tx) async => tx.set('a', '1', {'value': 1}));
    (await store.get('a', '1'))!['value'] = 99;
    expect((await store.get('a', '1'))!['value'], 1);
  });

  test('announces the collections each commit touched', () async {
    final changes = store.changes.first;
    await store.runTransaction((tx) async {
      tx.set('a', '1', {'value': 1});
      tx.delete('b', '9');
    });
    expect(await changes, {'a', 'b'});
  });

  test('writes through to Firestore and reloads after a restart', () async {
    await store.runTransaction((tx) async {
      tx.set('a', '1', {
        'value': 1,
        'nested': {
          'list': [1, 2],
        },
      });
      tx.set('a', '2', {'value': 2});
    });
    await store.runTransaction((tx) async => tx.delete('a', '2'));
    await store.flush();

    final reopened = await open();
    expect(await reopened.list('a'), [
      {
        'value': 1,
        'nested': {
          'list': [1, 2],
        },
        'id': '1',
      },
    ]);
  });

  test('splits commits larger than one Firestore batch', () async {
    await store.runTransaction((tx) async {
      for (var i = 0; i < 1200; i++) {
        tx.set('a', '$i', {'value': i});
      }
    });
    await store.flush();
    expect((await firestore.collection('a').get()).docs, hasLength(1200));
  });
}
