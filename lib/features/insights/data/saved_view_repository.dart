import '../../../core/storage/collections.dart';
import '../../../core/storage/document_store.dart';
import '../domain/insight_view.dart';

class SavedViewRepository {
  SavedViewRepository(this._store, this._collections);

  final DocumentStore _store;
  final Collections _collections;

  /// By name.
  Future<List<SavedInsightView>> views([StoreReader? reader]) async {
    final documents = await (reader ?? _store).list(
      _collections.savedInsightViews,
    );
    return documents.map(SavedInsightView.fromJson).toList()..sort((a, b) {
      final byName = a.name.toLowerCase().compareTo(b.name.toLowerCase());
      return byName != 0 ? byName : a.id.compareTo(b.id);
    });
  }

  Future<SavedInsightView?> view(String id, StoreReader reader) async {
    final document = await reader.get(_collections.savedInsightViews, id);
    return document == null ? null : SavedInsightView.fromJson(document);
  }

  void put(StoreTransaction tx, SavedInsightView view) =>
      tx.set(_collections.savedInsightViews, view.id, view.toJson());

  void delete(StoreTransaction tx, String id) =>
      tx.delete(_collections.savedInsightViews, id);
}
