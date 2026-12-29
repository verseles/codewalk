import 'endpoint_credentials.dart';
import 'metadata_store.dart';
import 'secret_storage.dart';

final class SecureEndpointCredentialBackend
    implements EndpointCredentialBackend {
  SecureEndpointCredentialBackend({SecretStorage? storage})
    : _storage = storage ?? createSecretStorage();

  final SecretStorage _storage;

  @override
  Future<String?> read(String key) {
    requireEndpointCredentialKey(key);
    return _storage.read(key);
  }

  @override
  Future<void> write(String key, String value) {
    requireEndpointCredentialKey(key);
    return _storage.write(key, value);
  }

  @override
  Future<void> remove(String key) {
    requireEndpointCredentialKey(key);
    return _storage.remove(key);
  }
}

EndpointCredentialVault createEndpointCredentials(V2MetadataStore metadata) =>
    EndpointCredentialVault(
      backend: SecureEndpointCredentialBackend(),
      beforeMutation: metadata.ensureSchema,
    );
