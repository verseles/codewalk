import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'login_keychain_stub.dart'
    if (dart.library.io) 'login_keychain_io.dart'
    as keychain;

/// The device's own storage for secrets.
abstract interface class SecretStorage {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> remove(String key);
}

SecretStorage createSecretStorage() =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.macOS
    ? keychain.createLoginKeychain()
    : const PluginSecretStorage();

final class PluginSecretStorage implements SecretStorage {
  const PluginSecretStorage([this._storage = const FlutterSecureStorage()]);

  final FlutterSecureStorage _storage;

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);

  @override
  Future<void> remove(String key) => _storage.delete(key: key);
}
