import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Encrypted key-value tier for sensitive financial data.
///
/// Android: EncryptedSharedPreferences (AES). iOS: Keychain.
/// Web is unsupported by the plugin — callers must fail over to the
/// non-encrypted tier rather than crashing (see [FinanceCache]).
abstract class SecureStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
  Future<bool> containsKey(String key);

  Future<Map<String, String>> readAll();

  /// True only when the backing store actually encrypts at rest.
  bool get isEncryptedStore;
}

/// Production implementation over [FlutterSecureStorage].
class FlutterSecureStore implements SecureStore {
  final FlutterSecureStorage _storage;
  FlutterSecureStore([FlutterSecureStorage? storage])
      : _storage = storage ?? const FlutterSecureStorage();

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);

  @override
  Future<void> delete(String key) => _storage.delete(key: key);

  @override
  Future<bool> containsKey(String key) => _storage.containsKey(key: key);

  @override
  Future<Map<String, String>> readAll() => _storage.readAll();

  @override
  bool get isEncryptedStore => true;
}

/// In-memory stand-in for tests. Never reports itself as encrypted.
class MemorySecureStore implements SecureStore {
  final Map<String, String> _map = {};

  @override
  Future<String?> read(String key) async => _map[key];

  @override
  Future<void> write(String key, String value) async {
    _map[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    _map.remove(key);
  }

  @override
  Future<bool> containsKey(String key) async => _map.containsKey(key);

  @override
  Future<Map<String, String>> readAll() async => Map.of(_map);

  @override
  bool get isEncryptedStore => false;
}
