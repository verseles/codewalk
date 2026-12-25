import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'push_store.dart';

final class SecurePushSecrets implements PushSecrets {
  SecurePushSecrets({FlutterSecureStorage? storage})
    : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);

  @override
  Future<void> remove(String key) => _storage.delete(key: key);
}
