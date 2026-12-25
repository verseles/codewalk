import 'dart:convert';

import 'package:codewalk/platform/sessions/project_workspace_store.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:flutter_test/flutter_test.dart';

final class _MemoryBackend implements MetadataBackend {
  final values = <String, Object>{};
  bool failRead = false;
  bool throwAfterWrite = false;
  bool unreadableAfterWrite = false;
  int writes = 0;

  @override
  Future<Object?> read(String key) async {
    if (failRead) throw StateError('unreadable');
    return values[key];
  }

  @override
  Future<void> write(String key, Object value) async {
    values[key] = value;
    if (key != ProjectWorkspaceStore.key) return;
    writes++;
    if (throwAfterWrite) {
      throwAfterWrite = false;
      if (unreadableAfterWrite) failRead = true;
      throw StateError('committed without acknowledgement');
    }
  }

  @override
  Future<void> remove(String key) async => values.remove(key);
}

Future<ProjectWorkspaceStore> _open(_MemoryBackend backend) async {
  final store = ProjectWorkspaceStore(store: V2MetadataStore(backend: backend));
  addTearDown(store.dispose);
  await store.initialize();
  return store;
}

const _a = 'profile_a';

void main() {
  test(
    'open contexts, the active one and the history survive restart',
    () async {
      final backend = _MemoryBackend();
      final store = await _open(backend);
      expect(await store.open(_a, '/work/one'), ProjectStoreResult.saved);
      expect(await store.open(_a, '/work/two'), ProjectStoreResult.saved);
      expect(
        await store.open(_a, '/work/three', activate: false),
        ProjectStoreResult.saved,
      );
      expect(await store.open(_a, '/work/two'), ProjectStoreResult.unchanged);
      // Closing the active context hands over to the first remaining one.
      expect(await store.close(_a, '/work/two'), ProjectStoreResult.saved);
      expect(await store.close(_a, '/work/three'), ProjectStoreResult.saved);
      final reloaded = (await _open(backend)).workspace(_a);
      expect(reloaded.open, ['/work/one']);
      expect(reloaded.active, '/work/one');
      expect(reloaded.closed, ['/work/three', '/work/two']);
      expect(store.workspace('profile_b'), same(ProjectWorkspace.empty));
    },
  );

  test('the sole open context stays open; a reopen leaves history', () async {
    final store = await _open(_MemoryBackend());
    await store.open(_a, '/work/one');
    expect(await store.close(_a, '/work/one'), ProjectStoreResult.soleContext);
    expect(await store.close(_a, '/work/none'), ProjectStoreResult.notOpen);
    await store.open(_a, '/work/two');
    await store.close(_a, '/work/one');
    expect(store.workspace(_a).closed, ['/work/one']);
    await store.open(_a, '/work/one');
    expect(store.workspace(_a).closed, isEmpty);
    expect(store.workspace(_a).active, '/work/one');
    await store.close(_a, '/work/two');
    expect(await store.forgetClosed(_a, '/work/two'), ProjectStoreResult.saved);
    expect(store.workspace(_a).closed, isEmpty);
    expect(
      await store.forgetClosed(_a, '/work/two'),
      ProjectStoreResult.unchanged,
    );
  });

  test('pins belong to one open context and leave with its close', () async {
    final backend = _MemoryBackend();
    final store = await _open(backend);
    await store.open(_a, '/work/one');
    await store.open(_a, '/work/two');
    expect(
      await store.setPinned(_a, '/work/one', 'ses-key', pinned: true),
      ProjectStoreResult.saved,
    );
    expect(
      await store.setPinned(_a, '/work/none', 'ses-key', pinned: true),
      ProjectStoreResult.notOpen,
    );
    expect(store.workspace(_a).isPinned('/work/one', 'ses-key'), isTrue);
    expect(store.workspace(_a).isPinned('/work/two', 'ses-key'), isFalse);
    final writes = backend.writes;
    await store.close(_a, '/work/one');
    // One write closes the context and drops its pins.
    expect(backend.writes, writes + 1);
    await store.open(_a, '/work/one');
    expect(store.workspace(_a).isPinned('/work/one', 'ses-key'), isFalse);
    expect((await _open(backend)).workspace(_a).pins, isEmpty);
  });

  test('a moved conversation keeps its pin in the new folder (#677)', () async {
    final backend = _MemoryBackend();
    final store = await _open(backend);
    await store.open(_a, '/work/one');
    await store.setPinned(_a, '/work/one', 's1', pinned: true);
    await store.setPinned(_a, '/work/one', 's2', pinned: true);
    expect(
      await store.movePin(_a, '/work/one', '/work/two', 's1'),
      ProjectStoreResult.notOpen,
    );
    expect(store.workspace(_a).isPinned('/work/one', 's1'), isTrue);
    await store.open(_a, '/work/two', activate: false);
    final writes = backend.writes;
    expect(
      await store.movePin(_a, '/work/one', '/work/two', 's1'),
      ProjectStoreResult.saved,
    );
    expect(backend.writes, writes + 1);
    expect(
      await store.movePin(_a, '/work/one', '/work/two', 's3'),
      ProjectStoreResult.unchanged,
    );
    await store.movePin(_a, '/work/one', '/work/two', 's2');
    final reloaded = (await _open(backend)).workspace(_a);
    expect(reloaded.pins, {
      '/work/two': {'s1', 's2'},
    });
    expect(reloaded.active, '/work/one');
  });

  test('a project keeps its worktrees, each under one project', () async {
    final backend = _MemoryBackend();
    final store = await _open(backend);
    await store.open(_a, '/repo');
    await store.open(_a, '/clone');
    expect(
      await store.addCheckouts(_a, '/repo', 'p1', ['/repo', '/t/one']),
      ProjectStoreResult.saved,
    );
    expect(
      await store.addCheckouts(_a, '/clone', 'p1', ['/t/one', '/t/two']),
      ProjectStoreResult.saved,
    );
    // One the server no longer lists stays known.
    expect(
      await store.addCheckouts(_a, '/repo', 'p1', const []),
      ProjectStoreResult.unchanged,
    );
    expect(
      await store.addCheckouts(_a, '/gone', 'p1', ['/t/x']),
      ProjectStoreResult.notOpen,
    );
    await store.setPinned(_a, '/repo', 's1', pinned: true);
    await store.activate(_a, '/repo');
    var state = (await _open(backend)).workspace(_a);
    expect(state.homeOf('/t/one'), '/repo');
    expect(state.homeOf('/t/two'), '/clone');
    expect(state.homeOf('/elsewhere'), '/elsewhere');
    // Opened as a project of its own, it is its own.
    await store.open(_a, '/t/one', activate: false);
    state = store.workspace(_a);
    expect(state.homeOf('/t/one'), '/t/one');
    await store.close(_a, '/clone');
    state = (await _open(backend)).workspace(_a);
    expect(state.homeOf('/t/two'), '/t/two');
    expect(state.checkouts.keys, ['/repo']);
    // Opened again, it has them back.
    await store.open(_a, '/clone');
    state = (await _open(backend)).workspace(_a);
    expect(state.homeOf('/t/two'), '/clone');
    expect(state.closedCheckouts, isEmpty);
    // One proven to be of another project moves there.
    await store.addCheckouts(_a, '/repo', 'p1', ['/t/two'], move: true);
    state = store.workspace(_a);
    expect(state.homeOf('/t/two'), '/repo');
    expect(state.checkouts.keys, ['/repo']);
  });

  test('past the bound the oldest removed worktree is forgotten', () async {
    final store = await _open(_MemoryBackend());
    await store.open(_a, '/repo');
    const max = ProjectWorkspaceStore.maxCheckouts;
    await store.addCheckouts(_a, '/repo', 'p1', [
      for (var i = 0; i < max; i++) '/t/$i',
    ]);
    await store.addCheckouts(
      _a,
      '/repo',
      'p1',
      ['/t/new'],
      listed: const {'/t/0', '/t/new'},
    );
    final kept = store.workspace(_a).checkouts['/repo']!.directories;
    expect(kept, hasLength(max));
    expect(kept, containsAll(['/t/0', '/t/new']));
    expect(kept, isNot(contains('/t/1')));
  });

  test('a bad worktree entry is dropped, never unreadable', () async {
    final backend = _MemoryBackend();
    final store = await _open(backend);
    await store.open(_a, '/repo');
    final record =
        jsonDecode(backend.values[ProjectWorkspaceStore.key]! as String)
            as Map<String, Object?>;
    ((record['servers']! as Map)[_a] as Map)['checkouts'] = {
      '/repo': {
        'project': 'p1',
        'dirs': [1, '', '/t/one'],
      },
      '/closed': {
        'project': 'p1',
        'dirs': ['/t/two'],
      },
      'bad': 3,
    };
    backend.values[ProjectWorkspaceStore.key] = jsonEncode(record);
    final reloaded = await _open(backend);
    expect(reloaded.unreadable, isFalse);
    expect(reloaded.workspace(_a).checkouts, {
      '/repo': const ProjectCheckouts(projectId: 'p1', directories: {'/t/one'}),
    });
  });

  test('a bound refuses the change instead of dropping a choice', () async {
    final store = await _open(_MemoryBackend());
    for (var i = 0; i < ProjectWorkspaceStore.maxOpen; i++) {
      expect(await store.open(_a, '/work/$i'), ProjectStoreResult.saved);
    }
    expect(await store.open(_a, '/work/extra'), ProjectStoreResult.capacity);
    expect(store.workspace(_a).open, hasLength(ProjectWorkspaceStore.maxOpen));
    for (var i = 0; i < ProjectWorkspaceStore.maxPins; i++) {
      await store.setPinned(_a, '/work/${i % 4}', 'ses-$i', pinned: true);
    }
    expect(
      await store.setPinned(_a, '/work/5', 'ses-extra', pinned: true),
      ProjectStoreResult.capacity,
    );
    expect(
      await store.setListPreferences(SessionListPreferences(query: 'q' * 257)),
      ProjectStoreResult.capacity,
    );
  });

  test(
    'list preferences persist and tolerate legacy filter and sort keys',
    () async {
      final backend = _MemoryBackend();
      final store = await _open(backend);
      const prefs = SessionListPreferences(query: 'fix');
      expect(await store.setListPreferences(prefs), ProjectStoreResult.saved);
      expect(
        await store.setListPreferences(prefs),
        ProjectStoreResult.unchanged,
      );
      expect((await _open(backend)).listPreferences, prefs);
      backend.values[ProjectWorkspaceStore.key] = jsonEncode({
        'v': 1,
        'list': {'query': 'x', 'filter': 'hidden', 'sort': 'title'},
      });
      final legacy = await _open(backend);
      expect(legacy.unreadable, isFalse);
      expect(legacy.listPreferences, const SessionListPreferences(query: 'x'));
    },
  );

  test('an unreadable state is never overwritten', () async {
    for (final raw in [
      '{',
      jsonEncode({'v': 2}),
      jsonEncode({
        'v': 1,
        'servers': {
          _a: {
            'open': ['/a'],
            'active': '/b',
          },
        },
      }),
      jsonEncode({
        'v': 1,
        'servers': {
          _a: {
            'open': ['/a'],
            'active': '/a',
            'pins': {
              '/closed': ['k'],
            },
          },
        },
      }),
    ]) {
      final backend = _MemoryBackend()..values[ProjectWorkspaceStore.key] = raw;
      final store = await _open(backend);
      expect(store.unreadable, isTrue, reason: raw);
      expect(await store.open(_a, '/c'), ProjectStoreResult.unavailable);
      expect(backend.values[ProjectWorkspaceStore.key], raw);
    }
    final failing = _MemoryBackend()..failRead = true;
    expect((await _open(failing)).unreadable, isTrue);
  });

  test('a change of project stamps when each was shown (#534)', () async {
    final backend = _MemoryBackend();
    final store = await _open(backend);
    // Without a clock nothing is stamped.
    expect(await store.open(_a, '/one'), ProjectStoreResult.saved);
    expect(store.workspace(_a).shown, isEmpty);
    expect(await store.open(_a, '/two', nowMs: 1000), ProjectStoreResult.saved);
    // The project left keeps the moment it stopped being shown; the one
    // shown comes right after.
    expect(store.workspace(_a).shown, {'/one': 1000, '/two': 1001});
    // Showing the shown project again writes nothing.
    final writes = backend.writes;
    expect(
      await store.activate(_a, '/two', nowMs: 5000),
      ProjectStoreResult.unchanged,
    );
    expect(backend.writes, writes);
    // A clock that went back still orders the stamps.
    expect(
      await store.activate(_a, '/one', nowMs: 10),
      ProjectStoreResult.saved,
    );
    expect(store.workspace(_a).shown, {'/one': 1003, '/two': 1002});
    // Opening in the background stamps nothing; a close drops its stamp.
    expect(
      await store.open(_a, '/three', activate: false, nowMs: 9000),
      ProjectStoreResult.saved,
    );
    expect(store.workspace(_a).shown.containsKey('/three'), isFalse);
    expect(await store.close(_a, '/two'), ProjectStoreResult.saved);
    expect(store.workspace(_a).shown, {'/one': 1003});
    final reloaded = (await _open(backend)).workspace(_a);
    expect(reloaded.shown, {'/one': 1003});
  });

  test('a stamp from a clock that jumped ahead is dropped (#534)', () async {
    final store = await _open(_MemoryBackend());
    await store.open(_a, '/one');
    // A clock a year ahead stamps the projects...
    const year = 365 * Duration.millisecondsPerDay;
    await store.open(_a, '/two', nowMs: year);
    expect(store.workspace(_a).shown, {'/one': year, '/two': year + 1});
    // Showing the shown project again keeps every stamp and writes nothing.
    expect(
      await store.activate(_a, '/two', nowMs: 1000),
      ProjectStoreResult.unchanged,
    );
    // ...and once it is right again, those stamps no longer rule.
    await store.activate(_a, '/one', nowMs: 1000);
    expect(store.workspace(_a).shown, {'/one': 1001, '/two': 1000});
  });

  test('a bad shown stamp is dropped, never unreadable (#534)', () async {
    final backend = _MemoryBackend()
      ..values[ProjectWorkspaceStore.key] = jsonEncode({
        'v': 1,
        'servers': {
          _a: {
            'open': ['/a', '/b', '/far', '/edge'],
            'active': '/a',
            'shown': {
              '/a': 7,
              '/b': -1,
              '/closed': 9,
              '/x': 'late',
              // Past what a DateTime holds: it would break the drawer.
              '/far': ProjectWorkspaceStore.maxShownMs + 1,
              '/edge': ProjectWorkspaceStore.maxShownMs,
            },
          },
          'profile_b': {
            'open': ['/c'],
            'active': '/c',
            'shown': ['not', 'a', 'map'],
          },
        },
      });
    final store = await _open(backend);
    expect(store.unreadable, isFalse);
    expect(store.workspace(_a).shown, {
      '/a': 7,
      '/edge': ProjectWorkspaceStore.maxShownMs,
    });
    expect(store.workspace('profile_b').shown, isEmpty);
    // A record from before the stamps reads as none.
    final legacy = _MemoryBackend()
      ..values[ProjectWorkspaceStore.key] = jsonEncode({
        'v': 1,
        'servers': {
          _a: {
            'open': ['/a'],
            'active': '/a',
          },
        },
      });
    expect((await _open(legacy)).workspace(_a).shown, isEmpty);
  });

  test('unknown fields of the record and of a server are kept', () async {
    final backend = _MemoryBackend()
      ..values[ProjectWorkspaceStore.key] = jsonEncode({
        'v': 1,
        'future': {'kept': true},
        'servers': {
          _a: {
            'open': ['/a'],
            'active': '/a',
            'icon': 'kept',
          },
        },
      });
    final store = await _open(backend);
    await store.open(_a, '/b');
    final saved =
        jsonDecode(backend.values[ProjectWorkspaceStore.key]! as String)
            as Map<String, Object?>;
    expect(saved['future'], {'kept': true});
    expect((saved['servers']! as Map)[_a]['icon'], 'kept');
    expect(await store.forget(_a), ProjectStoreResult.saved);
    expect(store.workspace(_a), same(ProjectWorkspace.empty));
  });

  test('a lost acknowledgment is settled by reading the state back', () async {
    final backend = _MemoryBackend();
    final store = await _open(backend);
    await store.open(_a, '/a');
    backend.throwAfterWrite = true;
    expect(await store.open(_a, '/b'), ProjectStoreResult.saved);
    expect(store.hasPersistenceError, isFalse);
    backend
      ..throwAfterWrite = true
      ..unreadableAfterWrite = true;
    expect(await store.open(_a, '/c'), ProjectStoreResult.failed);
    expect(store.unreadable, isTrue);
    expect(store.hasPersistenceError, isTrue);
    expect(await store.open(_a, '/d'), ProjectStoreResult.unavailable);
  });
}
