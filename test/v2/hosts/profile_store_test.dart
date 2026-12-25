import 'dart:convert';

import 'package:codewalk/platform/profiles/endpoint_profile_store.dart';
import 'package:codewalk/platform/storage/endpoint_credentials.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:codewalk/platform/storage/preferences_backend.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

class Metadata implements MetadataBackend {
  final values = <String, Object>{};
  String? failWrite;
  bool failAfterWrite = false;
  String? failRemove;
  bool failIndexReadAfterWrite = false;
  bool indexReadsUnavailable = false;
  @override
  Future<Object?> read(String key) async {
    if (indexReadsUnavailable && key == EndpointProfileStore.indexKey) {
      throw StateError('controlled index read failure');
    }
    return values[key];
  }

  @override
  Future<void> write(String key, Object value) async {
    if (failWrite == key && !failAfterWrite) {
      throw StateError('controlled write failure');
    }
    values[key] = value;
    if (failWrite == key && failAfterWrite) {
      if (failIndexReadAfterWrite) indexReadsUnavailable = true;
      throw StateError('controlled post-write failure');
    }
  }

  @override
  Future<void> remove(String key) async {
    if (failRemove == key) throw StateError('controlled removal failure');
    values.remove(key);
  }
}

class Secrets implements EndpointCredentialBackend {
  final values = <String, String>{};
  bool failRemove = false;
  bool failAfterWrite = false;
  bool failRead = false;
  @override
  Future<String?> read(String key) async {
    if (failRead) throw StateError('controlled vault read failure');
    return values[key];
  }

  @override
  Future<void> write(String key, String value) async {
    values[key] = value;
    if (failAfterWrite) throw StateError('controlled post-vault-write failure');
  }

  @override
  Future<void> remove(String key) async {
    if (failRemove) throw StateError('controlled vault removal failure');
    values.remove(key);
  }
}

/// Files credentials by profile, as the browser vault does.
class ProfileSecrets extends Secrets implements ProfileCredentialBackend {
  final owners = <String, String>{};
  final forgotten = <String>[];

  @override
  Future<void> writeFor(String profileId, String key, String value) async {
    owners[key] = profileId;
    await write(key, value);
  }

  @override
  Future<void> removeProfile(String profileId) async {
    forgotten.add(profileId);
    for (final key in owners.keys.where((k) => owners[k] == profileId)) {
      values.remove(key);
    }
  }
}

void main() {
  late Metadata backend;
  late Secrets secrets;
  late EndpointProfileStore store;
  EndpointProfile profile(String id, [int port = 4096]) => EndpointProfile(
    id: id,
    label: 'Server',
    endpoint: Uri.parse('http://127.0.0.1:$port/proxy/'),
  );
  EndpointProfileStore openStore(MetadataBackend backend) {
    final metadata = V2MetadataStore(backend: backend);
    return EndpointProfileStore(
      metadata: metadata,
      credentials: EndpointCredentialVault(
        backend: secrets,
        beforeMutation: metadata.ensureSchema,
      ),
    );
  }

  setUp(() {
    backend = Metadata();
    secrets = Secrets();
    store = openStore(backend);
  });

  test(
    'removing a profile forgets the credentials it saved under every endpoint',
    () async {
      secrets = ProfileSecrets();
      store = openStore(backend);
      final original = profile('endpoint_moves');
      await store.save(original, 'first-secret');
      final moved = await store.updateProfile(
        original,
        label: 'Moved',
        endpoint: Uri.parse('http://127.0.0.1:4097/proxy/'),
      );
      expect(secrets.values, isNotEmpty);
      await store.remove(moved);
      expect((secrets as ProfileSecrets).forgotten, ['endpoint_moves']);
      expect(secrets.values, isEmpty);
    },
  );

  test(
    'a backend that files nothing by profile forgets every origin too (#712)',
    () async {
      final other = profile('endpoint_other');
      await store.save(other, 'other-secret');
      var moving = profile('endpoint_moves');
      await store.save(moving, 'first-secret');
      Future<void> move(String url) async {
        moving = await store.updateProfile(
          moving,
          label: 'Moved',
          endpoint: Uri.parse(url),
        );
      }

      await move('http://127.0.0.1:4097/proxy/');
      await store.replaceCredential(
        moving,
        EndpointCredential(
          kind: EndpointAuthKind.password,
          secret: 'second-secret',
        ),
        expected: null,
      );
      await move('http://127.0.0.1:4097/other/');
      await move('https://example.test/');
      expect(secrets.values.values, hasLength(3));
      // A damaged entry does not hold the removal.
      final key = EndpointProfileStore.itemKey(moving.id);
      final item = jsonDecode(backend.values[key]! as String) as Map;
      (item['formerOrigins'] as List).insertAll(0, ['', 'http://[', 'abc', 7]);
      backend.values[key] = jsonEncode(item);
      // Interrupted after the server was hidden: the retry finishes it.
      secrets.failRemove = true;
      await expectLater(store.remove(moving), throwsStateError);
      secrets.failRemove = false;
      expect((await store.load()).single.id, other.id);
      expect(secrets.values.values, ['other-secret']);
    },
  );

  test('the harness kind is stored and kept on edit and removal', () async {
    final original = EndpointProfile(
      id: 'endpoint_kind',
      label: 'Server',
      endpoint: Uri.parse('http://127.0.0.1:4096/'),
      harnessKind: 'opencode',
    );
    await store.save(original, 'fake-secret');
    final key = EndpointProfileStore.itemKey(original.id);
    expect(jsonDecode(backend.values[key]! as String)['harness'], 'opencode');
    expect((await store.load()).single.harnessKind, 'opencode');
    final moved = await store.updateProfile(
      original,
      label: 'Renamed',
      endpoint: Uri.parse('http://127.0.0.1:4097/'),
    );
    expect(moved.harnessKind, 'opencode');
    expect(jsonDecode(backend.values[key]! as String)['harness'], 'opencode');
    expect((await store.load()).single.sameBinding(moved), isTrue);
    await store.remove(moved);
    expect(await store.load(), isEmpty);
    expect(backend.values[EndpointProfileStore.removalKey], isNull);
  });

  test(
    'a profile saved before the harness choice reads without a kind',
    () async {
      final legacy = profile('endpoint_legacy');
      await store.save(legacy, 'fake-secret');
      final key = EndpointProfileStore.itemKey(legacy.id);
      expect(
        (jsonDecode(backend.values[key]! as String) as Map).containsKey(
          'harness',
        ),
        isFalse,
      );
      final loaded = (await store.load()).single;
      expect(loaded.harnessKind, isNull);
      expect(loaded.sameBinding(legacy), isTrue);
      await store.remove(loaded);
      expect(await store.load(), isEmpty);
    },
  );

  test('a malformed harness kind keeps the record unreadable', () async {
    final original = profile('endpoint_bad_kind');
    await store.save(original, 'fake-secret');
    final key = EndpointProfileStore.itemKey(original.id);
    final raw =
        jsonDecode(backend.values[key]! as String) as Map<String, dynamic>;
    for (final bad in <Object>[42, 'Open Code', '']) {
      raw['harness'] = bad;
      backend.values[key] = jsonEncode(raw);
      await expectLater(store.load(), throwsFormatException);
    }
    raw['harness'] = 'future-harness';
    backend.values[key] = jsonEncode(raw);
    expect((await store.load()).single.harnessKind, 'future-harness');
  });

  test(
    'rename preserves binding and unknown fields without reading the vault',
    () async {
      final original = profile('endpoint_one');
      await store.save(original, 'fake-secret');
      final key = EndpointProfileStore.itemKey(original.id);
      final raw =
          jsonDecode(backend.values[key]! as String) as Map<String, dynamic>;
      raw['futurePreference'] = {'retained': true};
      backend.values[key] = jsonEncode(raw);
      final vaultBefore = Map.of(secrets.values);
      secrets.failRead = true;
      final renamed = await store.updateProfile(
        original,
        label: 'Renamed',
        endpoint: original.endpoint,
      );
      expect(renamed.sameBinding(original), isTrue);
      expect(renamed.label, 'Renamed');
      expect(secrets.values, vaultBefore);
      expect(jsonDecode(backend.values[key]! as String)['futurePreference'], {
        'retained': true,
      });
      secrets.failRead = false;
      expect(await store.readSecret(renamed), 'fake-secret');
      await expectLater(
        store.updateProfile(
          original,
          label: 'Stale',
          endpoint: original.endpoint,
        ),
        throwsFormatException,
      );
    },
  );

  test(
    'URL ABA advances binding and rejects stale credential and removal operations',
    () async {
      final original = profile('endpoint_one');
      await store.save(original, 'fake-secret');
      final vaultBefore = Map.of(secrets.values);
      final moved = await store.updateProfile(
        original,
        label: original.label,
        endpoint: original.endpoint.resolve('/another-proxy/'),
      );
      expect(moved.bindingRevision, 1);
      expect(await store.readSecret(moved), 'fake-secret');
      final returned = await store.updateProfile(
        moved,
        label: original.label,
        endpoint: original.endpoint,
      );
      expect(returned.bindingRevision, 2);
      expect(returned.sameBinding(original), isFalse);
      expect(await store.readCredential(original), isNull);
      await expectLater(store.remove(original), throwsFormatException);
      await expectLater(
        store.replaceCredential(
          original,
          EndpointCredential(
            kind: EndpointAuthKind.password,
            secret: 'replacement',
          ),
          expected: EndpointCredential(
            kind: EndpointAuthKind.password,
            secret: 'fake-secret',
          ),
        ),
        throwsFormatException,
      );
      expect(secrets.values, vaultBefore);
      expect((await openStore(backend).load()).single.bindingRevision, 2);
    },
  );

  test(
    'changing origin leaves credentials untouched and uses only destination scope',
    () async {
      final original = profile('endpoint_one');
      await store.save(original, 'origin-a-secret');
      final destination = Uri.parse('https://destination.example/proxy/');
      await store.credentials.write(
        EndpointCredentialScope(endpoint: destination, profileId: original.id),
        EndpointCredentialKind.endpointPassword,
        'origin-b-secret',
      );
      final vaultBefore = Map.of(secrets.values);
      final moved = await store.updateProfile(
        original,
        label: 'B',
        endpoint: destination,
      );
      expect(await store.readSecret(moved), 'origin-b-secret');
      expect(secrets.values, vaultBefore);
      final missing = await store.updateProfile(
        moved,
        label: 'C',
        endpoint: Uri.parse('https://missing.example/'),
      );
      expect(await store.readCredential(missing), isNull);
      expect(secrets.values, vaultBefore);
    },
  );

  test(
    'revision overflow refuses URL edits but still permits rename',
    () async {
      final original = profile('endpoint_one');
      await store.save(original, 'fake-secret');
      final key = EndpointProfileStore.itemKey(original.id);
      final raw =
          jsonDecode(backend.values[key]! as String) as Map<String, dynamic>;
      raw['bindingRevision'] = EndpointProfile.maxBindingRevision;
      backend.values[key] = jsonEncode(raw);
      final current = (await store.load()).single;
      final before = backend.values[key];
      await expectLater(
        store.updateProfile(
          current,
          label: current.label,
          endpoint: Uri.parse('https://other.example/'),
        ),
        throwsFormatException,
      );
      expect(backend.values[key], before);
      final renamed = await store.updateProfile(
        current,
        label: 'Renamed',
        endpoint: current.endpoint,
      );
      expect(renamed.bindingRevision, EndpointProfile.maxBindingRevision);
    },
  );

  test(
    'an unreadable retirement marker blocks identity reuse without overwriting it',
    () async {
      final original = profile('endpoint_one');
      final key = EndpointProfileStore.retiredKey(original.id);
      backend.values[key] = 'future-retirement-version';
      await expectLater(
        store.save(original, 'fake-secret'),
        throwsFormatException,
      );
      expect(backend.values[key], 'future-retirement-version');
      expect(await store.load(), isEmpty);
      expect(secrets.values, isEmpty);
    },
  );

  for (final committed in [false, true]) {
    test(
      'profile edit reconciles failed write, committed=$committed',
      () async {
        final original = profile('endpoint_one');
        await store.save(original, 'fake-secret');
        backend.failWrite = EndpointProfileStore.itemKey(original.id);
        backend.failAfterWrite = committed;
        final editing = store.updateProfile(
          original,
          label: 'Renamed',
          endpoint: original.endpoint,
        );
        if (committed) {
          expect((await editing).label, 'Renamed');
        } else {
          await expectLater(editing, throwsStateError);
        }
        expect(
          (await openStore(backend).load()).single.label,
          committed ? 'Renamed' : 'Server',
        );
      },
    );
  }

  test(
    'removed profile IDs cannot be recreated against another endpoint',
    () async {
      final original = profile('endpoint_one');
      await store.save(original, 'fake-secret');
      await store.remove(original);
      expect(await openStore(backend).load(), isEmpty);
      final replacement = EndpointProfile(
        id: original.id,
        label: 'Another server',
        endpoint: Uri.parse('https://other.example/'),
      );
      await expectLater(
        store.save(replacement, 'other-secret'),
        throwsFormatException,
      );
      expect(await store.load(), isEmpty);
      expect(secrets.values, isEmpty);
      expect(
        backend.values[EndpointProfileStore.retiredKey(original.id)],
        'retired-v1',
      );
    },
  );

  test(
    'retirement must be acknowledged before hiding a removed profile',
    () async {
      final original = profile('endpoint_one');
      await store.save(original, 'fake-secret');
      backend.failWrite = EndpointProfileStore.retiredKey(original.id);
      await expectLater(store.remove(original), throwsStateError);
      expect(
        backend.values[EndpointProfileStore.indexKey],
        contains(original.id),
      );
      expect(
        backend.values[EndpointProfileStore.itemKey(original.id)],
        isNotNull,
      );
      backend.failWrite = null;
      expect(await openStore(backend).load(), isEmpty);
      await expectLater(
        store.save(original, 'new-secret'),
        throwsFormatException,
      );
    },
  );

  for (final revision in [
    null,
    -1,
    '0',
    EndpointProfile.maxBindingRevision + 1,
  ]) {
    test(
      'malformed explicit binding $revision is preserved unreadable',
      () async {
        final original = profile('endpoint_one');
        await store.save(original, 'fake-secret');
        final key = EndpointProfileStore.itemKey(original.id);
        final raw =
            jsonDecode(backend.values[key]! as String) as Map<String, dynamic>;
        raw['bindingRevision'] = revision;
        final payload = jsonEncode(raw);
        backend.values[key] = payload;
        await expectLater(store.load(), throwsFormatException);
        await expectLater(
          store.updateProfile(
            original,
            label: 'Edit',
            endpoint: original.endpoint,
          ),
          throwsFormatException,
        );
        expect(backend.values[key], payload);
      },
    );
  }

  test(
    'paired credential survives restart without secrets in metadata',
    () async {
      final credential = EndpointCredential(
        kind: EndpointAuthKind.paired,
        secret: 'fake-paired-secret',
        expiresAt: DateTime.utc(2026, 11),
      );
      await store.saveCredential(profile('endpoint_one'), credential);
      final reopened = openStore(backend);
      expect(
        (await reopened.readCredential(
          profile('endpoint_one'),
        ))!.matches(credential),
        isTrue,
      );
      expect(
        await reopened.readSecret(profile('endpoint_one')),
        'fake-paired-secret',
      );
      expect(
        backend.values.values.join(),
        isNot(contains('fake-paired-secret')),
      );
      await reopened.remove(profile('endpoint_one'));
      expect(secrets.values, isEmpty);
    },
  );

  test(
    'repair and failed post-write reconciliation retain the same profile and other credentials',
    () async {
      await store.save(profile('endpoint_one'), 'fake-old');
      await store.save(profile('endpoint_two'), 'fake-other');
      final old = (await store.readCredential(profile('endpoint_one')))!;
      final paired = EndpointCredential(
        kind: EndpointAuthKind.paired,
        secret: 'fake-new',
      );
      secrets.failAfterWrite = true;
      await store.replaceCredential(
        profile('endpoint_one'),
        paired,
        expected: old,
      );
      expect((await store.load()).map((p) => p.id), [
        'endpoint_one',
        'endpoint_two',
      ]);
      expect(
        (await store.readCredential(profile('endpoint_one')))!.matches(paired),
        isTrue,
      );
      expect(await store.readSecret(profile('endpoint_two')), 'fake-other');
      await expectLater(
        store.replaceCredential(profile('endpoint_one'), old, expected: old),
        throwsFormatException,
      );
      expect(await store.readSecret(profile('endpoint_one')), 'fake-new');
    },
  );

  test(
    'present corrupt or future active record never falls back to the previous password',
    () async {
      await store.save(profile('endpoint_one'), 'fake-old');
      final scope = EndpointCredentialScope(
        endpoint: profile('endpoint_one').endpoint,
        profileId: 'endpoint_one',
      );
      for (final raw in [
        'broken JSON',
        jsonEncode({'version': 99, 'kind': 'paired', 'secret': 'fake-future'}),
      ]) {
        secrets.values[scope.key(EndpointCredentialKind.activeCredential)] =
            raw;
        final before = Map.of(secrets.values);
        await expectLater(
          store.readSecret(profile('endpoint_one')),
          throwsFormatException,
        );
        await expectLater(
          store.replaceCredential(
            profile('endpoint_one'),
            EndpointCredential(
              kind: EndpointAuthKind.password,
              secret: 'fake-repair',
            ),
            expected: null,
          ),
          throwsFormatException,
        );
        expect(secrets.values, before);
        expect((await store.load()).single.id, 'endpoint_one');
      }
    },
  );

  test(
    'catalog persists profiles and ports, but no password in metadata',
    () async {
      backend.values['cw2.profiles.legacy-record'] = 'owned importer record';
      await store.save(profile('endpoint_one'), 'fake-test-secret');
      final loaded = await store.load();
      expect(loaded.single.endpoint.port, 4096);
      expect(await store.readSecret(loaded.single), 'fake-test-secret');
      expect(backend.values.values.join(), isNot(contains('fake-test-secret')));
      expect(
        backend.values['cw2.profiles.legacy-record'],
        'owned importer record',
      );
      expect(await store.readSecret(profile('endpoint_one', 49374)), isNull);
      await store.remove(loaded.single);
      expect(await store.load(), isEmpty);
      expect(secrets.values, isEmpty);
    },
  );

  test('failed index commit rolls back only the newly owned records', () async {
    await store.save(profile('endpoint_old'), 'fake-old-secret');
    backend.failWrite = EndpointProfileStore.indexKey;
    await expectLater(
      store.save(profile('endpoint_new'), 'fake-new-secret'),
      throwsStateError,
    );
    expect((await store.load()).single.id, 'endpoint_old');
    expect(await store.readSecret(profile('endpoint_old')), 'fake-old-secret');
    expect(
      backend.values.containsKey(EndpointProfileStore.itemKey('endpoint_new')),
      isFalse,
    );
    expect(secrets.values.values, ['fake-old-secret']);
  });

  test(
    'post-write failure reconciles visible commit without deleting its credential',
    () async {
      backend.failWrite = EndpointProfileStore.indexKey;
      backend.failAfterWrite = true;
      await store.save(profile('endpoint_one'), 'fake-test-secret');
      expect((await store.load()).single.id, 'endpoint_one');
      expect(
        await store.readSecret(profile('endpoint_one')),
        'fake-test-secret',
      );
    },
  );

  test(
    'corrupt index and future schema stay intact and block new mutation',
    () async {
      backend.values[EndpointProfileStore.indexKey] = 'not a catalog';
      await expectLater(
        store.save(profile('endpoint_one'), 'fake-test-secret'),
        throwsFormatException,
      );
      expect(backend.values[EndpointProfileStore.indexKey], 'not a catalog');
      expect(secrets.values, isEmpty);
      backend.values.remove(EndpointProfileStore.indexKey);
      backend.values['cw2.schema'] = 99;
      await expectLater(
        store.save(profile('endpoint_one'), 'fake-test-secret'),
        throwsA(isA<StorageSchemaException>()),
      );
      expect(backend.values['cw2.schema'], 99);
      expect(secrets.values, isEmpty);
    },
  );

  test(
    'concurrent authored profiles are serialized without lost catalog entries',
    () async {
      await Future.wait([
        store.save(profile('endpoint_one'), 'fake-one'),
        store.save(profile('endpoint_two', 49374), 'fake-two'),
      ]);
      expect((await store.load()).map((p) => p.id), [
        'endpoint_one',
        'endpoint_two',
      ]);
    },
  );

  for (final encodedIndex in ['["endpoint_one"]', '[]']) {
    test(
      'Linux JSON reload accepts catalog $encodedIndex without rewriting',
      () async {
        final original = SharedPreferencesAsyncPlatform.instance;
        addTearDown(() => SharedPreferencesAsyncPlatform.instance = original);
        SharedPreferencesAsyncPlatform.instance =
            InMemorySharedPreferencesAsync.withData({
              'cw2.schema': 1,
              EndpointProfileStore.indexKey: jsonDecode(encodedIndex) as Object,
              EndpointProfileStore.itemKey('endpoint_one'): jsonEncode({
                'id': 'endpoint_one',
                'label': 'Saved server',
                'url': 'http://127.0.0.1:4096/proxy/',
              }),
              'legacy.unchanged': 'preserve legacy preferences',
            });
        final preferences = SharedPreferencesAsync();
        final before = await preferences.getAll();
        expect(
          before[EndpointProfileStore.indexKey],
          isNot(isA<List<String>>()),
        );
        final reopened = openStore(
          PreferencesMetadataBackend(preferences: preferences),
        );
        final profiles = await reopened.load();
        expect(profiles.map((p) => p.id), jsonDecode(encodedIndex));
        if (profiles.isNotEmpty) expect(profiles.single.endpoint.port, 4096);
        expect(await preferences.getAll(), before);
      },
    );
  }

  for (final encodedIndex in ['["endpoint_one",7]', '["endpoint_one",null]']) {
    test('Linux JSON corrupt catalog $encodedIndex stays intact', () async {
      final original = SharedPreferencesAsyncPlatform.instance;
      addTearDown(() => SharedPreferencesAsyncPlatform.instance = original);
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.withData({
            'cw2.schema': 1,
            EndpointProfileStore.indexKey: jsonDecode(encodedIndex) as Object,
          });
      final preferences = SharedPreferencesAsync();
      final before = await preferences.getAll();
      final reopened = openStore(
        PreferencesMetadataBackend(preferences: preferences),
      );
      await expectLater(reopened.load(), throwsFormatException);
      await expectLater(
        reopened.save(profile('endpoint_new'), 'fake-new-secret'),
        throwsFormatException,
      );
      expect(await preferences.getAll(), before);
      expect(secrets.values, isEmpty);
    });
  }

  for (final failure in ['index', 'secret', 'item', 'intent']) {
    test(
      'restart retries only the requested deletion after $failure failure',
      () async {
        await store.save(profile('endpoint_one'), 'fake-one');
        await store.save(profile('endpoint_two', 49374), 'fake-two');
        secrets.values['legacy.unchanged'] = 'fake-legacy';
        switch (failure) {
          case 'index':
            backend.failWrite = EndpointProfileStore.indexKey;
          case 'secret':
            secrets.failRemove = true;
          case 'item':
            backend.failRemove = EndpointProfileStore.itemKey('endpoint_one');
          case 'intent':
            backend.failRemove = EndpointProfileStore.removalKey;
        }
        await expectLater(
          store.remove(profile('endpoint_one')),
          throwsStateError,
        );
        expect(backend.values[EndpointProfileStore.removalKey], isNotNull);
        expect(backend.values.values.join(), isNot(contains('fake-one')));
        backend.failWrite = null;
        backend.failRemove = null;
        secrets.failRemove = false;
        final reopened = openStore(backend);
        expect((await reopened.load()).single.id, 'endpoint_two');
        expect(
          await reopened.readSecret(profile('endpoint_two', 49374)),
          'fake-two',
        );
        expect(secrets.values.values, containsAll(['fake-two', 'fake-legacy']));
        expect(secrets.values.values, isNot(contains('fake-one')));
        expect(
          backend.values[EndpointProfileStore.itemKey('endpoint_one')],
          isNull,
        );
        expect(backend.values[EndpointProfileStore.removalKey], isNull);
      },
    );
  }

  test(
    'pending deletion preserves corrupt catalog, future schema and changed origin',
    () async {
      await store.save(profile('endpoint_one'), 'fake-one');
      secrets.failRemove = true;
      await expectLater(
        store.remove(profile('endpoint_one')),
        throwsStateError,
      );
      secrets.failRemove = false;
      backend.values['cw2.schema'] = 99;
      var before = Map.of(backend.values);
      await expectLater(
        openStore(backend).load(),
        throwsA(isA<StorageSchemaException>()),
      );
      expect(backend.values, before);
      expect(secrets.values.values, ['fake-one']);

      backend.values['cw2.schema'] = 1;
      backend.values[EndpointProfileStore.indexKey] = 'corrupt catalog';
      before = Map.of(backend.values);
      await expectLater(openStore(backend).load(), throwsFormatException);
      expect(backend.values, before);
      expect(secrets.values.values, ['fake-one']);

      backend.values[EndpointProfileStore.indexKey] = <String>[];
      backend.values[EndpointProfileStore.itemKey(
        'endpoint_one',
      )] = jsonEncode({
        'id': 'endpoint_one',
        'label': 'Changed origin',
        'url': 'http://127.0.0.1:49374/',
      });
      before = Map.of(backend.values);
      await expectLater(openStore(backend).load(), throwsFormatException);
      expect(backend.values, before);
      expect(secrets.values.values, ['fake-one']);
    },
  );

  test('persisted secret whose write reports failure is rolled back', () async {
    await store.save(profile('endpoint_old'), 'fake-old');
    secrets.failAfterWrite = true;
    await expectLater(
      store.save(profile('endpoint_new'), 'fake-new'),
      throwsStateError,
    );
    expect((await store.load()).single.id, 'endpoint_old');
    expect(secrets.values.values, ['fake-old']);
    expect(
      backend.values[EndpointProfileStore.itemKey('endpoint_new')],
      isNull,
    );
    expect(backend.values[EndpointProfileStore.creationKey], isNull);
  });

  test(
    'failed secret rollback retains intent for targeted restart cleanup',
    () async {
      await store.save(profile('endpoint_old'), 'fake-old');
      secrets.failAfterWrite = true;
      secrets.failRemove = true;
      await expectLater(
        store.save(profile('endpoint_new'), 'fake-new'),
        throwsStateError,
      );
      expect(backend.values[EndpointProfileStore.creationKey], isNotNull);
      expect(backend.values.values.join(), isNot(contains('fake-new')));
      expect(secrets.values.values, containsAll(['fake-old', 'fake-new']));
      secrets.failRemove = false;
      secrets.failAfterWrite = false;
      expect((await openStore(backend).load()).single.id, 'endpoint_old');
      expect(secrets.values.values, ['fake-old']);
      expect(backend.values[EndpointProfileStore.creationKey], isNull);
    },
  );

  test(
    'index publish then failed confirmation is reconciled on restart without deleting secret',
    () async {
      backend.failWrite = EndpointProfileStore.indexKey;
      backend.failAfterWrite = true;
      backend.failIndexReadAfterWrite = true;
      await expectLater(
        store.save(profile('endpoint_one'), 'fake-one'),
        throwsStateError,
      );
      expect(backend.values[EndpointProfileStore.creationKey], isNotNull);
      expect(secrets.values.values, ['fake-one']);
      backend.indexReadsUnavailable = false;
      final reopened = openStore(backend);
      expect((await reopened.load()).single.id, 'endpoint_one');
      expect(await reopened.readSecret(profile('endpoint_one')), 'fake-one');
      expect(backend.values[EndpointProfileStore.creationKey], isNull);
    },
  );

  test(
    'pending creation never bypasses future schema or changed identity',
    () async {
      secrets.failAfterWrite = true;
      secrets.failRemove = true;
      await expectLater(
        store.save(profile('endpoint_one'), 'fake-one'),
        throwsStateError,
      );
      secrets.failRemove = false;
      backend.values['cw2.schema'] = 99;
      var before = Map.of(backend.values);
      await expectLater(
        openStore(backend).load(),
        throwsA(isA<StorageSchemaException>()),
      );
      expect(backend.values, before);
      expect(secrets.values.values, ['fake-one']);
      backend.values['cw2.schema'] = 1;
      backend.values[EndpointProfileStore.itemKey(
        'endpoint_one',
      )] = jsonEncode({
        'id': 'endpoint_one',
        'label': 'Changed server',
        'url': 'http://127.0.0.1:49374/',
      });
      before = Map.of(backend.values);
      await expectLater(openStore(backend).load(), throwsFormatException);
      expect(backend.values, before);
      expect(secrets.values.values, ['fake-one']);
    },
  );
}
