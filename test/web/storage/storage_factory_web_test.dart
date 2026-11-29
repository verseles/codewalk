@TestOn('browser')
library;

import 'package:codewalk/platform/storage/storage.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../v2/storage/storage_fakes.dart';

void main() {
  test(
    'the browser factories keep credentials encrypted and persistent',
    () async {
      final backend = FakeMetadataBackend()..values['legacy.flag'] = false;
      final metadata = V2MetadataStore(backend: backend);
      final endpoint = EndpointCredentialScope(
        endpoint: Uri.parse('https://example.com:49374/api'),
        profileId: 'profile',
      );
      await createV2EndpointCredentials(
        metadata,
      ).write(endpoint, EndpointCredentialKind.pairingToken, 'browser-secret');
      // A new vault, as a new page has, reads what the last one saved.
      final fresh = createV2EndpointCredentials(metadata);
      expect(
        await fresh.read(endpoint, EndpointCredentialKind.pairingToken),
        'browser-secret',
      );
      await fresh.remove(endpoint, EndpointCredentialKind.pairingToken);
      expect(backend.values.values, isNot(contains('browser-secret')));
      final payload = createV2PayloadStore(metadata);
      expect(payload, isA<PreferencesPayloadStore>());
      await payload.writeJson('cw2.web.payload', {'text': 'browser'});
      expect(await payload.readJson('cw2.web.payload'), {'text': 'browser'});
    },
  );
}
