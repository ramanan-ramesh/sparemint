import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:sparemint/core/storage/collections.dart';
import 'package:sparemint/core/storage/document_store.dart';

/// Opens the collections of the default user `local` on [firestore], an
/// empty in-memory Firestore unless given.
Future<DocumentStore> openTestStore([FakeFirebaseFirestore? firestore]) =>
    DocumentStore.open(
      firestore ?? FakeFirebaseFirestore(),
      const Collections('local').all,
      marker: const Collections('local').commitMarker,
    );
