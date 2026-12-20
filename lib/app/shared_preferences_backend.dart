import 'package:shared_preferences/shared_preferences.dart';

import '../core/storage/key_value_backend.dart';

/// Stores the journaled document store in the platform's preferences, which
/// is available on Android, the web and Windows alike.
class SharedPreferencesBackend implements KeyValueBackend {
  SharedPreferencesBackend(this._preferences);

  final SharedPreferences _preferences;

  @override
  Future<String?> read(String key) async => _preferences.getString(key);

  @override
  Future<void> write(String key, String value) async {
    if (!await _preferences.setString(key, value)) {
      throw StateError('Could not persist $key');
    }
  }

  @override
  Future<void> remove(String key) async {
    await _preferences.remove(key);
  }
}
