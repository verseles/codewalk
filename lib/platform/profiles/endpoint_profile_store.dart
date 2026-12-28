import 'dart:async';
import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';

import '../storage/endpoint_credentials.dart';
import '../storage/metadata_store.dart';
import '../storage/origin_lock.dart';

/// One serialized catalog, published only after metadata and secure credentials
/// succeed. Importer-owned cw2.profiles.* records remain untouched.
final class EndpointProfileStore implements EndpointProfileRepository {
  EndpointProfileStore({
    required this.metadata,
    required this.credentials,
    this.catalog = openCodeCatalog,
  });

  /// The catalog every CodeWalk 2 build reads, each entry as OpenCode's.
  static const openCodeCatalog = 'cw2.endpointProfiles';

  /// The servers of every other harness. Builds before it never look here, so
  /// none opens one of them as OpenCode (#530).
  static const otherHarnessesCatalog = 'cw2.harnessProfiles';

  /// The servers of this computer, of every harness. Builds before it cannot
  /// read their address, which in a catalog they know would hide all of it
  /// (#763).
  static const localCatalog = 'cw2.localProfiles';

  /// The prefix of this store's records.
  final String catalog;
  final V2MetadataStore metadata;
  final EndpointCredentialVault credentials;
  static const indexKey = '$openCodeCatalog.index';
  static const removalKey = '$openCodeCatalog.removing';
  static const creationKey = '$openCodeCatalog.creating';
  static const maxProfiles = 100;
  Future<void> _tail = Future.value();

  static String itemKey(String id) => '$openCodeCatalog.item.$id';
  static String retiredKey(String id) => '$openCodeCatalog.retired.$id';
  static const _retiredMarker = 'retired-v1';

  String get _indexKey => '$catalog.index';
  String get _removalKey => '$catalog.removing';
  String get _creationKey => '$catalog.creating';
  String _itemKey(String id) => '$catalog.item.$id';
  String _retiredKey(String id) => '$catalog.retired.$id';

  Future<T> _run<T>(Future<T> Function() operation) {
    // In a browser, every tab shares this catalog: a tab must not read a
    // journal another tab is still completing as abandoned.
    final next = _tail.then((_) => runExclusive(catalog, operation));
    _tail = next.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return next;
  }

  Future<List<String>> _index() async {
    final value = await metadata.read(_indexKey);
    if (value == null) return [];
    if (value is! List<String> ||
        value.length > maxProfiles ||
        value.toSet().length != value.length ||
        value.any((id) => !RegExp(r'^[A-Za-z0-9_-]{8,64}$').hasMatch(id))) {
      throw const FormatException(
        'Profile catalog is unreadable; data preserved.',
      );
    }
    return List.of(value);
  }

  Future<EndpointProfile> _read(String id) async {
    final raw = await metadata.read(_itemKey(id));
    return _decodeProfile(raw, expectedId: id);
  }

  EndpointProfile _decodeProfile(Object? raw, {String? expectedId}) {
    if (raw is! String || raw.length > 8192) {
      throw const FormatException('Unreadable profile.');
    }
    final json = jsonDecode(raw);
    if (json is! Map ||
        json['id'] is! String ||
        (expectedId != null && json['id'] != expectedId) ||
        json['label'] is! String ||
        json['url'] is! String ||
        (json.containsKey('bindingRevision') &&
            (json['bindingRevision'] is! int ||
                (json['bindingRevision'] as int) < 0 ||
                (json['bindingRevision'] as int) >
                    EndpointProfile.maxBindingRevision)) ||
        // Absent means a profile saved before the harness choice (#504).
        (json.containsKey('harness') &&
            (json['harness'] is! String ||
                !EndpointProfile.isHarnessKind(json['harness'] as String)))) {
      throw const FormatException('Unreadable profile.');
    }
    return EndpointProfile(
      id: json['id'] as String,
      label: json['label'] as String,
      endpoint: Uri.parse(json['url'] as String),
      bindingRevision: json['bindingRevision'] as int? ?? 0,
      harnessKind: json['harness'] as String?,
    );
  }

  /// The origins this profile left behind, in its [raw] record: their
  /// credentials are kept until the profile is removed (#712).
  static List<String> _formerOrigins(Object? raw) => [
    if ((jsonDecode(raw! as String) as Map)['formerOrigins']
        case final List<Object?> origins)
      ...origins.whereType<String>(),
  ];

  /// Null for a damaged entry, which names no credential and must not hold
  /// the removal, and with it the whole catalog.
  static EndpointCredentialScope? _formerScope(String origin, String id) {
    final uri = Uri.tryParse(origin);
    if (uri == null) return null;
    try {
      return EndpointCredentialScope(endpoint: uri, profileId: id);
    } on ArgumentError {
      return null;
    }
  }

  @override
  Future<List<EndpointProfile>> load() => _run(() async {
    await _finishCreation();
    await _finishRemoval();
    final result = <EndpointProfile>[];
    for (final id in await _index()) {
      result.add(await _read(id));
    }
    return List.unmodifiable(result);
  });

  @override
  Future<EndpointProfile> updateProfile(
    EndpointProfile expected, {
    required String label,
    required Uri endpoint,
  }) => _run(() async {
    await metadata.ensureSchema();
    await _finishCreation();
    await _finishRemoval();
    if (!(await _index()).contains(expected.id)) {
      throw const FormatException('Profile changed; edit preserved.');
    }
    final raw = await metadata.read(_itemKey(expected.id));
    final stored = _decodeProfile(raw, expectedId: expected.id);
    if (!stored.sameBinding(expected) || stored.label != expected.label) {
      throw const FormatException('Profile changed; edit preserved.');
    }
    final validated = EndpointProfile.validateLike(endpoint, stored.endpoint);
    final next = EndpointProfile(
      id: stored.id,
      label: label,
      endpoint: validated,
      bindingRevision:
          stored.bindingRevision + (stored.endpoint == validated ? 0 : 1),
      harnessKind: stored.harnessKind,
    );
    final patch = jsonDecode(raw! as String) as Map<String, Object?>;
    patch['label'] = next.label;
    patch['url'] = next.endpoint.toString();
    patch['bindingRevision'] = next.bindingRevision;
    final left = _scope(stored).origin;
    if (left != _scope(next).origin) {
      patch['formerOrigins'] = {..._formerOrigins(raw), '$left'}.toList();
    }
    final payload = jsonEncode(patch);
    if (payload.length > 8192) {
      throw const FormatException('Profile is too large; data preserved.');
    }
    try {
      await metadata.write(_itemKey(next.id), payload);
    } on Object {
      if (await metadata.read(_itemKey(next.id)) == payload) return next;
      throw StateError('Profile update unconfirmed; data preserved.');
    }
    if (await metadata.read(_itemKey(next.id)) != payload) {
      throw StateError('Profile update unconfirmed; data preserved.');
    }
    return next;
  });

  EndpointCredentialScope _scope(EndpointProfile profile) =>
      EndpointCredentialScope(
        endpoint: profile.endpoint,
        profileId: profile.id,
      );

  @override
  Future<String?> readSecret(EndpointProfile profile) async =>
      (await readCredential(profile))?.secret;

  @override
  Future<EndpointCredential?> readCredential(EndpointProfile profile) =>
      _run(() async {
        if (!(await _index()).contains(profile.id)) return null;
        final stored = await _read(profile.id);
        if (!stored.sameBinding(profile)) return null;
        return _readCredential(stored);
      });

  Future<EndpointCredential?> _readCredential(EndpointProfile profile) async {
    final active = await credentials.read(
      _scope(profile),
      EndpointCredentialKind.activeCredential,
    );
    if (active != null) return _decodeCredential(active);
    // Only absence authorizes reading the retained local password slot.
    final password = await credentials.read(
      _scope(profile),
      EndpointCredentialKind.endpointPassword,
    );
    return password == null
        ? null
        : EndpointCredential(kind: EndpointAuthKind.password, secret: password);
  }

  String _encodeCredential(EndpointCredential credential) => jsonEncode({
    'version': 1,
    'kind': credential.kind.name,
    'secret': credential.secret,
    'expiresAt': credential.expiresAt?.millisecondsSinceEpoch,
  });

  EndpointCredential _decodeCredential(String raw) {
    if (raw.length > 32768) {
      throw const FormatException('Unreadable credential; preserved.');
    }
    final data = jsonDecode(raw);
    if (data is! Map ||
        data['version'] != 1 ||
        data['secret'] is! String ||
        !EndpointAuthKind.values.any((kind) => kind.name == data['kind']) ||
        data.keys.any(
          (key) => !{'version', 'kind', 'secret', 'expiresAt'}.contains(key),
        ) ||
        (data['expiresAt'] != null &&
            (data['expiresAt'] is! int ||
                (data['expiresAt'] as int).abs() > 8640000000000000))) {
      throw const FormatException('Unreadable credential; preserved.');
    }
    return EndpointCredential(
      kind: EndpointAuthKind.values.byName(data['kind'] as String),
      secret: data['secret'] as String,
      expiresAt: data['expiresAt'] == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(
              data['expiresAt'] as int,
              isUtc: true,
            ),
    );
  }

  @override
  Future<void> save(EndpointProfile profile, String secret) => _save(
    profile,
    EndpointCredential(kind: EndpointAuthKind.password, secret: secret),
    legacy: true,
  );

  @override
  Future<void> saveCredential(
    EndpointProfile profile,
    EndpointCredential credential,
  ) => _save(profile, credential, legacy: false);

  Future<void> _save(
    EndpointProfile profile,
    EndpointCredential credential, {
    required bool legacy,
  }) => _run(() async {
    final secret = credential.secret;
    if (secret.isEmpty || secret.runes.any((c) => c < 32 || c == 127)) {
      throw const FormatException('Invalid endpoint credential.');
    }
    // An address older builds cannot read would hide every server there.
    if (catalog == openCodeCatalog) {
      EndpointProfile.validateLike(profile.endpoint);
    }
    if (profile.isLocal != (catalog == localCatalog)) {
      throw const FormatException('Another catalog.');
    }
    await metadata.ensureSchema();
    await _finishCreation();
    await _finishRemoval();
    final index = await _index();
    if (profile.bindingRevision != 0 ||
        await metadata.read(_retiredKey(profile.id)) != null) {
      throw const FormatException('Profile identity cannot be reused.');
    }
    for (final id in index) {
      await _read(id);
    }
    if (index.length >= maxProfiles ||
        index.contains(profile.id) ||
        await metadata.read(_itemKey(profile.id)) != null ||
        await _hasCredential(profile)) {
      throw const FormatException(
        'Profile identity exists or catalog is full.',
      );
    }
    // This non-secret intent owns the exact keys even if a backend commits a
    // write and then throws. Unknown outcomes remain recoverable after restart.
    await metadata.write(
      _creationKey,
      jsonEncode({
        'id': profile.id,
        'label': profile.label,
        'url': profile.endpoint.toString(),
        'credentialFormat': legacy ? 'legacy' : 'active',
      }),
    );
    try {
      await metadata.write(
        _itemKey(profile.id),
        jsonEncode({
          'id': profile.id,
          'label': profile.label,
          'url': profile.endpoint.toString(),
          'harness': ?profile.harnessKind,
          if (catalog == openCodeCatalog)
            'compatibility': 'needsOpenCode2Check',
        }),
      );
      await credentials.write(
        _scope(profile),
        legacy
            ? EndpointCredentialKind.endpointPassword
            : EndpointCredentialKind.activeCredential,
        legacy ? secret : _encodeCredential(credential),
      );
      await metadata.write(_indexKey, [...index, profile.id]);
      await metadata.remove(_creationKey);
    } on Object {
      if (await _finishCreation()) return;
      rethrow;
    }
  });

  Future<bool> _hasCredential(EndpointProfile profile) async {
    for (final kind in EndpointCredentialKind.values) {
      if (await credentials.read(_scope(profile), kind) != null) return true;
    }
    return false;
  }

  @override
  Future<void> replaceCredential(
    EndpointProfile profile,
    EndpointCredential credential, {
    required EndpointCredential? expected,
  }) => _run(() async {
    await metadata.ensureSchema();
    await _finishCreation();
    await _finishRemoval();
    if (!(await _index()).contains(profile.id) ||
        !(await _read(profile.id)).sameBinding(profile)) {
      throw const FormatException('Profile changed; credentials preserved.');
    }
    final current = await _readCredential(profile);
    if (!(current == null ? expected == null : current.matches(expected))) {
      throw const FormatException('Credential changed; preserved.');
    }
    final encoded = _encodeCredential(credential);
    try {
      await credentials.write(
        _scope(profile),
        EndpointCredentialKind.activeCredential,
        encoded,
      );
    } on Object {
      // A failed write can already be committed. Never overwrite or roll back
      // an unknown outcome; the one secure record is authoritative after restart.
      if (await credentials.read(
            _scope(profile),
            EndpointCredentialKind.activeCredential,
          ) ==
          encoded) {
        return;
      }
      throw StateError('Credential update unconfirmed; data preserved.');
    }
    if (await credentials.read(
          _scope(profile),
          EndpointCredentialKind.activeCredential,
        ) !=
        encoded) {
      throw StateError('Credential update unconfirmed; data preserved.');
    }
  });

  @override
  Future<void> remove(EndpointProfile profile) => _run(() async {
    await metadata.ensureSchema();
    await _finishCreation();
    await _finishRemoval();
    final index = await _index();
    if (!index.contains(profile.id)) return;
    final stored = await _read(profile.id);
    if (!stored.sameBinding(profile)) {
      throw const FormatException('Profile changed.');
    }
    final former = _formerOrigins(await metadata.read(_itemKey(stored.id)));
    // Persist explicit intent before hiding the row. A restart can retry only
    // this known identity and its origins, without scanning or guessing vault keys.
    await metadata.write(
      _removalKey,
      jsonEncode({
        'id': stored.id,
        'label': stored.label,
        'url': stored.endpoint.toString(),
        'bindingRevision': stored.bindingRevision,
        if (former.isNotEmpty) 'formerOrigins': former,
      }),
    );
    await _finishRemoval();
  });

  Future<bool> _finishCreation() async {
    final raw = await metadata.read(_creationKey);
    if (raw == null) return false;
    await metadata.ensureSchema();
    final pending = _decodeProfile(raw);
    if (await metadata.read(_retiredKey(pending.id)) != null) {
      throw const FormatException(
        'Profile identity retired; creation preserved.',
      );
    }
    final format = (jsonDecode(raw as String) as Map)['credentialFormat'];
    if (format != null && format != 'legacy' && format != 'active') {
      throw const FormatException('Unknown creation format; preserved.');
    }
    final kind = format == 'active'
        ? EndpointCredentialKind.activeCredential
        : EndpointCredentialKind.endpointPassword;
    final index = await _index();
    final item = await metadata.read(_itemKey(pending.id));
    if (item != null &&
        !_decodeProfile(item, expectedId: pending.id).sameBinding(pending)) {
      throw const FormatException('Profile changed; creation preserved.');
    }
    final committed = index.contains(pending.id);
    if (committed) {
      if (item == null ||
          await credentials.read(_scope(pending), kind) == null) {
        throw const FormatException('Incomplete published profile; preserved.');
      }
      if (kind == EndpointCredentialKind.activeCredential) {
        await _readCredential(pending);
      }
    } else {
      if (credentials.removesByProfile) {
        // In a browser every record of the never-published profile goes at
        // once. Best effort: when the browser's storage fails the id is
        // never reused, so a failure must not keep the catalog from loading.
        try {
          await credentials.removeProfile(pending.id);
        } on Object {
          // Left for the browser's own storage cleanup.
        }
      } else {
        await credentials.remove(_scope(pending), kind);
      }
      await metadata.remove(_itemKey(pending.id));
    }
    await metadata.remove(_creationKey);
    return committed;
  }

  Future<void> _finishRemoval() async {
    final raw = await metadata.read(_removalKey);
    if (raw == null) return;
    await metadata.ensureSchema();
    final pending = _decodeProfile(raw);
    final index = await _index();
    if (await metadata.read(_itemKey(pending.id)) != null) {
      final stored = await _read(pending.id);
      if (!stored.sameBinding(pending)) {
        throw const FormatException('Profile changed; removal preserved.');
      }
    }
    // Outboxes survive removal. Persist non-reuse before hiding the profile,
    // so its old revision-zero commands cannot belong to a recreated ID.
    final markerKey = _retiredKey(pending.id);
    final marker = await metadata.read(markerKey);
    if (marker != null && marker != _retiredMarker) {
      throw const FormatException('Unreadable retirement marker; preserved.');
    }
    try {
      await metadata.write(markerKey, _retiredMarker);
    } on Object {
      if (await metadata.read(markerKey) != _retiredMarker) rethrow;
    }
    if (await metadata.read(markerKey) != _retiredMarker) {
      throw StateError('Profile retirement unconfirmed; data preserved.');
    }
    await metadata.write(
      _indexKey,
      index.where((id) => id != pending.id).toList(),
    );
    for (final scope in [
      _scope(pending),
      for (final origin in _formerOrigins(raw))
        ?_formerScope(origin, pending.id),
    ]) {
      for (final kind in EndpointCredentialKind.values) {
        await credentials.remove(scope, kind);
      }
    }
    await credentials.removeProfile(pending.id);
    await metadata.remove(_itemKey(pending.id));
    await metadata.remove(_removalKey);
  }
}
