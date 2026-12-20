/// Minimal durable string storage used by [JournaledDocumentStore].
abstract class KeyValueBackend {
  Future<String?> read(String key);

  Future<void> write(String key, String value);

  Future<void> remove(String key);
}

class MemoryKeyValueBackend implements KeyValueBackend {
  final Map<String, String> values = {};

  /// Lets tests simulate a crash by throwing for selected keys.
  bool Function(String key)? failWriteWhen;

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async {
    if (failWriteWhen?.call(key) ?? false) {
      throw StateError('Simulated write failure for $key');
    }
    values[key] = value;
  }

  @override
  Future<void> remove(String key) async => values.remove(key);
}
