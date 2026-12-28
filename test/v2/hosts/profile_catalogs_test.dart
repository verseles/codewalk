import 'package:codewalk/features/hosts/hosts_controller.dart';
import 'package:codewalk/platform/profiles/endpoint_profile_store.dart';
import 'package:codewalk/platform/profiles/profile_catalogs.dart';
import 'package:codewalk/platform/storage/endpoint_credentials.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';
import 'profile_store_test.dart' show Metadata, Secrets;

const _others = EndpointProfileStore.otherHarnessesCatalog;

void main() {
  late Metadata backend;
  late Secrets secrets;

  EndpointProfile server(String id, String? kind, {int port = 4096}) =>
      EndpointProfile(
        id: id,
        label: id,
        endpoint: Uri.parse('http://127.0.0.1:$port/'),
        harnessKind: kind,
      );
  V2MetadataStore metadata() => V2MetadataStore(backend: backend);
  EndpointCredentialVault vault(V2MetadataStore metadata) =>
      EndpointCredentialVault(
        backend: secrets,
        beforeMutation: metadata.ensureSchema,
      );
  ProfileCatalogs open() {
    final store = metadata();
    return ProfileCatalogs(metadata: store, credentials: vault(store));
  }

  /// What a build before #530 runs: one catalog, every entry is OpenCode's.
  EndpointProfileStore olderBuild() {
    final store = metadata();
    return EndpointProfileStore(metadata: store, credentials: vault(store));
  }

  setUp(() {
    backend = Metadata();
    secrets = Secrets();
  });

  test('an older build never sees a server of another harness, and keeps it '
      'for the newer one (#530)', () async {
    final store = open();
    await store.save(server('legacy_00', null), 'one');
    await store.save(server('opencode_0', 'opencode', port: 2), 'two');
    final before = {...backend.values};
    await store.save(server('codex_0000', 'codex', port: 3), 'three');
    // Not one record the older builds read changed.
    for (final MapEntry(:key, :value) in before.entries) {
      expect(backend.values[key], value, reason: key);
    }
    expect(
      backend.values.keys.where((key) => !before.containsKey(key)),
      everyElement(startsWith('$_others.')),
    );

    final older = olderBuild();
    expect((await older.load()).map((p) => p.id), ['legacy_00', 'opencode_0']);
    // It goes on adding and removing servers of its own.
    await older.save(server('later_0000', 'opencode', port: 4), 'four');
    await older.remove(server('legacy_00', null));

    final back = open();
    final all = await back.load();
    expect(all.map((p) => p.id), ['opencode_0', 'later_0000', 'codex_0000']);
    expect(all.last.harnessKind, 'codex');
    expect(await back.readSecret(all.last), 'three');
  });

  test(
    'an edit, a new credential and a removal reach its own catalog',
    () async {
      final store = open();
      await store.save(server('opencode_0', 'opencode'), 'one');
      final codex = server('codex_0000', 'codex', port: 3);
      await store.saveCredential(
        codex,
        EndpointCredential(kind: EndpointAuthKind.password, secret: 'two'),
      );
      final edited = await store.updateProfile(
        codex,
        label: 'Desk',
        endpoint: Uri.parse('http://127.0.0.1:3/'),
      );
      expect((edited.label, edited.harnessKind), ('Desk', 'codex'));
      await store.replaceCredential(
        edited,
        EndpointCredential(kind: EndpointAuthKind.password, secret: 'new'),
        expected: await store.readCredential(edited),
      );
      expect(await store.readSecret(edited), 'new');
      await store.remove(edited);
      expect((await store.load()).map((p) => p.id), ['opencode_0']);
      expect(backend.values['$_others.item.codex_0000'], isNull);
      expect(secrets.values, hasLength(1));
    },
  );

  test('an unreadable one keeps its records and hides no OpenCode '
      'server', () async {
    final store = open();
    await store.save(server('opencode_0', 'opencode'), 'one');
    expect(store.partial, isFalse);
    backend.values['$_others.index'] = 'not a catalog';
    final some = open();
    expect((await some.load()).map((p) => p.id), ['opencode_0']);
    // What is missing may come back: nothing of it is cleaned up.
    expect(some.partial, isTrue);
    final hosts = HostsController(repository: some, prober: FakeProber());
    addTearDown(hosts.dispose);
    await hosts.load();
    expect((hosts.loaded, hosts.storageError), (true, false));
    expect(hosts.complete, isFalse);
    expect(backend.values['$_others.index'], 'not a catalog');
    await expectLater(
      open().save(server('codex_0000', 'codex'), 'two'),
      throwsFormatException,
    );
  });

  group('a server of this computer (#763)', () {
    const local = EndpointProfileStore.localCatalog;
    EndpointProfile here(String id, String kind) => EndpointProfile(
      id: id,
      label: id,
      endpoint: EndpointProfile.localEndpoint,
      harnessKind: kind,
    );
    final desk = EndpointProfile(
      id: 'codex_0000',
      label: 'Desk',
      endpoint: Uri.parse('ssh://desk/'),
      harnessKind: 'codex',
    );

    test('hides none from a build that cannot read it', () async {
      final store = open();
      await store.save(server('opencode_0', 'opencode'), 'one');
      await store.save(desk, 'two');
      final before = {...backend.values};
      await store.save(here('local_open', 'opencode'), 'local');
      await store.save(here('local_code', 'codex'), 'local');

      // Every record that build reads is as it left it, and the new ones are
      // where it never looks: it knows the two catalogs loaded below.
      for (final MapEntry(:key, :value) in before.entries) {
        expect(backend.values[key], value, reason: key);
      }
      expect(
        backend.values.keys.where((key) => !before.containsKey(key)),
        everyElement(startsWith('$local.')),
      );
      final older = [
        olderBuild(),
        EndpointProfileStore(
          metadata: metadata(),
          credentials: vault(metadata()),
          catalog: _others,
        ),
      ];
      expect(
        [for (final store in older) ...(await store.load()).map((p) => p.id)],
        ['opencode_0', 'codex_0000'],
      );
      await older.first.save(server('later_0000', 'opencode', port: 4), 'x');

      expect((await open().load()).map((p) => p.id), [
        'opencode_0',
        'later_0000',
        'codex_0000',
        'local_open',
        'local_code',
      ]);
    });

    test('is renamed and removed there, and moves nowhere else', () async {
      final store = open();
      final saved = here('local_code', 'codex');
      await store.save(saved, 'local');
      final named = await store.updateProfile(
        saved,
        label: 'Mine',
        endpoint: saved.endpoint,
      );
      expect((named.label, named.bindingRevision), ('Mine', 0));
      expect(await store.readSecret(named), 'local');
      await expectLater(
        store.updateProfile(
          named,
          label: 'Mine',
          endpoint: Uri.parse('ssh://desk'),
        ),
        throwsFormatException,
      );
      await store.remove(named);
      expect(await store.load(), isEmpty);
      expect(secrets.values, isEmpty);
    });

    test('unread ones hide no other server', () async {
      final store = open();
      await store.save(server('opencode_0', 'opencode'), 'one');
      await store.save(desk, 'two');
      await store.save(here('local_code', 'codex'), 'local');
      backend.values['$local.index'] = 'not a catalog';
      final some = open();
      expect((await some.load()).map((p) => p.id), [
        'opencode_0',
        'codex_0000',
      ]);
      expect(some.partial, isTrue);
      backend.values['$local.index'] = ['local_code'];
      backend.values['$_others.index'] = 'not a catalog';
      expect((await some.load()).map((p) => p.id), [
        'opencode_0',
        'local_code',
      ]);
      expect(some.partial, isTrue);
    });
  });

  test('an address older builds cannot read never enters their '
      'catalog', () async {
    final store = open();
    final saved = server('opencode_0', 'opencode');
    await store.save(saved, 'one');
    final before = {...backend.values};
    await expectLater(
      store.updateProfile(saved, label: 'x', endpoint: Uri.parse('ssh://desk')),
      throwsFormatException,
    );
    await expectLater(
      store.save(
        EndpointProfile(
          id: 'opencode_1',
          label: 'x',
          endpoint: Uri.parse('ssh://desk'),
          harnessKind: 'opencode',
        ),
        'two',
      ),
      throwsFormatException,
    );
    expect(backend.values, before);
  });
}
