import '../../../core/id_generator.dart';
import '../../../core/storage/collections.dart';
import '../../../core/storage/document_store.dart';
import '../domain/categories.dart';

class CategoryException implements Exception {
  const CategoryException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// The user's own spending categories. Every change is mirrored into
/// [Categories] so labels resolve throughout the app.
class CategoryRepository {
  CategoryRepository(this._store, this._collections, this._ids);

  static const int maxLength = 40;

  final DocumentStore _store;
  final Collections _collections;
  final IdGenerator _ids;

  Future<List<SpendingCategory>> custom() async {
    final documents = await _store.list(_collections.customCategories);
    return documents.map(SpendingCategory.fromJson).toList()
      ..sort((a, b) => a.label.toLowerCase().compareTo(b.label.toLowerCase()));
  }

  /// Loads the user's categories into [Categories].
  Future<void> load() async => Categories.useCustom(await custom());

  /// Creates a category named [name], or returns the existing one with the
  /// same name, ignoring case and surrounding space.
  Future<SpendingCategory> add(String name) async {
    final label = name.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (label.isEmpty) {
      throw const CategoryException('Enter a name for the category.');
    }
    if (label.length > maxLength) {
      throw const CategoryException(
        'Keep the name under $maxLength characters.',
      );
    }
    final existing = Categories.all
        .where((c) => c.label.toLowerCase() == label.toLowerCase())
        .firstOrNull;
    if (existing != null) return existing;
    final category = SpendingCategory(_ids.newId('c-'), label, custom: true);
    await _store.runTransaction((tx) async {
      tx.set(_collections.customCategories, category.id, category.toJson());
    });
    await load();
    return category;
  }
}
