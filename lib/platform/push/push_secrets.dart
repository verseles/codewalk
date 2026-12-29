import '../storage/secret_storage.dart';
import 'push_store.dart';

final class SecurePushSecrets implements PushSecrets {
  SecurePushSecrets({SecretStorage? storage})
    : _storage = storage ?? createSecretStorage();

  final SecretStorage _storage;

  @override
  Future<String?> read(String key) => _storage.read(key);

  @override
  Future<void> write(String key, String value) => _storage.write(key, value);

  @override
  Future<void> remove(String key) => _storage.remove(key);
}
