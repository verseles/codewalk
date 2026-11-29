import 'package:codewalk/platform/storage/storage.dart';
import 'package:flutter_test/flutter_test.dart';

import 'storage_fakes.dart';

void main() {
  test('credentials stay out of metadata', () async {
    // The browser factory and its persistence are checked in Chrome by
    // test/web/storage/storage_factory_web_test.dart.
    final backend = FakeMetadataBackend()..values['legacy.flag'] = false;
    final metadata = V2MetadataStore(backend: backend);
    final credentials = EndpointCredentialVault(
      backend: MemoryEndpointCredentialBackend(),
      beforeMutation: metadata.ensureSchema,
    );
    final endpoint = EndpointCredentialScope(
      endpoint: Uri.parse('https://example.com:49374/api'),
      profileId: 'profile',
    );
    await credentials.write(
      endpoint,
      EndpointCredentialKind.pairingToken,
      'browser-memory-secret',
    );
    expect(
      await credentials.read(endpoint, EndpointCredentialKind.pairingToken),
      'browser-memory-secret',
    );
    expect(backend.values, {'legacy.flag': false, 'cw2.schema': 1});
    expect(backend.values.values, isNot(contains('browser-memory-secret')));
  });
}
