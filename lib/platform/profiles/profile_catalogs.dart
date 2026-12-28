import 'package:codewalk_core/codewalk_core.dart';

import '../storage/endpoint_credentials.dart';
import '../storage/metadata_store.dart';
import 'endpoint_profile_store.dart';

/// Every saved server, OpenCode's in the catalog all builds read and the
/// others in one that older builds never look at (#530): they treat whatever
/// they read as OpenCode. Those of this computer have a third, for the same
/// reason (#763).
final class ProfileCatalogs
    implements EndpointProfileRepository, PartialProfileRepository {
  ProfileCatalogs({
    required V2MetadataStore metadata,
    required EndpointCredentialVault credentials,
  }) : _openCode = EndpointProfileStore(
         metadata: metadata,
         credentials: credentials,
       ),
       _others = EndpointProfileStore(
         metadata: metadata,
         credentials: credentials,
         catalog: EndpointProfileStore.otherHarnessesCatalog,
       ),
       _local = EndpointProfileStore(
         metadata: metadata,
         credentials: credentials,
         catalog: EndpointProfileStore.localCatalog,
       );

  final EndpointProfileStore _openCode;
  final EndpointProfileStore _others;
  final EndpointProfileStore _local;

  /// Null is a server saved before the harness choice, which was OpenCode.
  EndpointProfileStore _of(EndpointProfile profile) => profile.isLocal
      ? _local
      : switch (profile.harnessKind) {
          null || 'opencode' => _openCode,
          _ => _others,
        };

  @override
  bool get partial => _partial;
  bool _partial = false;

  @override
  Future<List<EndpointProfile>> load() async {
    final openCode = await _openCode.load();
    var partial = false;
    final others = <EndpointProfile>[];
    for (final store in [_others, _local]) {
      try {
        others.addAll(await store.load());
      } on Object {
        // Its records are kept for the next launch, and the servers of the
        // other catalogs do not depend on them.
        partial = true;
      }
    }
    _partial = partial;
    return others.isEmpty
        ? openCode
        : List.unmodifiable([...openCode, ...others]);
  }

  @override
  Future<EndpointProfile> updateProfile(
    EndpointProfile expected, {
    required String label,
    required Uri endpoint,
  }) => _of(expected).updateProfile(expected, label: label, endpoint: endpoint);

  @override
  Future<void> save(EndpointProfile profile, String secret) =>
      _of(profile).save(profile, secret);

  @override
  Future<String?> readSecret(EndpointProfile profile) =>
      _of(profile).readSecret(profile);

  @override
  Future<EndpointCredential?> readCredential(EndpointProfile profile) =>
      _of(profile).readCredential(profile);

  @override
  Future<void> saveCredential(
    EndpointProfile profile,
    EndpointCredential credential,
  ) => _of(profile).saveCredential(profile, credential);

  @override
  Future<void> replaceCredential(
    EndpointProfile profile,
    EndpointCredential credential, {
    required EndpointCredential? expected,
  }) => _of(profile).replaceCredential(profile, credential, expected: expected);

  @override
  Future<void> remove(EndpointProfile profile) => _of(profile).remove(profile);
}
