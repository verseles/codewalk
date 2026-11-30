import 'endpoint_credentials.dart';
import 'metadata_store.dart';
import 'web_credential_backend.dart';

EndpointCredentialVault createEndpointCredentials(V2MetadataStore metadata) =>
    EndpointCredentialVault(
      backend: WebEndpointCredentialBackend(),
      beforeMutation: metadata.ensureSchema,
    );
