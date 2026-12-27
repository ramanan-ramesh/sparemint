import '../../../core/clock.dart';
import '../../../core/id_generator.dart';
import '../../../core/storage/document_store.dart';
import '../data/saved_view_repository.dart';
import '../domain/insight_view.dart';

class SavedViewException implements Exception {
  const SavedViewException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Saves, renames, updates and deletes named views of Insights.
class SavedViewService {
  SavedViewService({
    required this._store,
    required this._repository,
    required this._clock,
    required this._ids,
  });

  final DocumentStore _store;
  final SavedViewRepository _repository;
  final Clock _clock;
  final IdGenerator _ids;

  /// By name.
  Future<List<SavedInsightView>> views() => _repository.views();

  Future<String> _nameFor(
    StoreTransaction tx,
    String name, {
    String? exceptId,
  }) async {
    final label = name.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (label.isEmpty) {
      throw const SavedViewException('Enter a name for the view.');
    }
    if (label.length > SavedInsightView.maxNameLength) {
      throw const SavedViewException(
        'Keep the name under ${SavedInsightView.maxNameLength} characters.',
      );
    }
    final taken = (await _repository.views(tx)).any(
      (view) =>
          view.id != exceptId && view.name.toLowerCase() == label.toLowerCase(),
    );
    if (taken) {
      throw SavedViewException('There is already a view called "$label".');
    }
    return label;
  }

  /// Saves [view] under a new [name].
  Future<SavedInsightView> save(String name, InsightsView view) =>
      _store.runTransaction((tx) async {
        final now = _clock.nowUtc();
        final saved = SavedInsightView(
          id: _ids.newId('view-'),
          name: await _nameFor(tx, name),
          view: view,
          createdAt: now,
          updatedAt: now,
        );
        _repository.put(tx, saved);
        return saved;
      });

  /// Renames the saved view [id], replaces what it shows, or both.
  Future<SavedInsightView> update(
    String id, {
    String? name,
    InsightsView? view,
  }) => _store.runTransaction((tx) async {
    final current = await _repository.view(id, tx);
    if (current == null) {
      throw const SavedViewException('This view no longer exists.');
    }
    final updated = SavedInsightView(
      id: id,
      name: name == null
          ? current.name
          : await _nameFor(tx, name, exceptId: id),
      view: view ?? current.view,
      createdAt: current.createdAt,
      updatedAt: _clock.nowUtc(),
    );
    _repository.put(tx, updated);
    return updated;
  });

  Future<void> delete(String id) =>
      _store.runTransaction((tx) async => _repository.delete(tx, id));
}
