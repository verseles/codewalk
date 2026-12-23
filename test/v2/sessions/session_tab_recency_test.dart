import 'package:codewalk/features/sessions/project_contexts_controller.dart';
import 'package:codewalk/features/sessions/session_tabs_controller.dart';
import 'package:codewalk/platform/sessions/project_workspace_store.dart';
import 'package:codewalk/platform/sessions/session_tabs_store.dart';
import 'package:codewalk/platform/sessions/workspace_store.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:codewalk/shared/sessions/session_activity.dart';
import 'package:codewalk/shared/sessions/session_catalog_source.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter_test/flutter_test.dart';

import '../storage/storage_fakes.dart';
import 'fakes.dart';

/// Lets the reads, the store writes and the reconciliations settle.
Future<void> settle() async {
  for (var i = 0; i < 20; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

final _noon = DateTime.utc(2026, 10, 12, 12);

/// [row] as last updated [hours] before noon.
SessionSummary _at(SessionSummary row, double hours) => SessionSummary(
  info: row.info,
  updatedAt: _noon.subtract(Duration(minutes: (hours * 60).round())),
);

final class _Rig {
  _Rig({MetadataBackend? tabsBackend}) {
    tabs = SessionTabsController(
      store: SessionTabsStore(
        store: V2MetadataStore(backend: tabsBackend ?? backend),
      ),
      catalog: catalog.sessions,
      workspace: projects,
      now: () => clock,
    );
    contexts = ProjectContextsController(
      catalog: catalog.sessions,
      store: projects,
      workspace: workspace,
      tabs: tabs,
    );
  }

  DateTime clock = _noon;
  late final catalog = CatalogRig(withFeed: false, now: () => clock);
  final backend = FakeMetadataBackend();
  late final projects = ProjectWorkspaceStore(
    store: V2MetadataStore(backend: backend),
  );
  late final workspace = WorkspaceStore(
    store: V2MetadataStore(backend: backend),
  );
  late SessionTabsController tabs;
  late final ProjectContextsController contexts;

  CatalogSource get source => catalog.sources.single;

  List<String> get ids => [
    for (final tab in tabs.tabs) tab.ref.nativeId.substring(4),
  ];

  /// Selects the server, whose activity is known and idle, and answers its
  /// whole-server list with [rows]; the most recent project opens.
  Future<void> open(
    List<SessionSummary> Function(CatalogSource source) rows,
  ) async {
    await catalog.save('a');
    await catalog.sessions.initialize();
    await tabs.initialize();
    await contexts.initialize();
    final read = catalog.sessions.selectProfile('profile_a');
    source.activityAnswer = const SessionActivity(running: {}, waiting: {});
    source.respond(rows(source));
    await read;
    await settle();
  }

  /// Reads the open projects again, each answered with its rows of [rows].
  Future<void> reread(List<SessionSummary> rows) async {
    source.autoContexts = false;
    final read = catalog.sessions.refresh();
    await settle();
    for (final (i, task) in source.tasks.indexed) {
      if (task.completion.isCompleted) continue;
      final directory = source.queries[i].project?.canonicalDirectory;
      task.completion.complete(
        Page(
          items: [
            for (final row in rows)
              if (row.info.project?.canonicalDirectory == directory) row,
          ],
        ),
      );
    }
    await read;
    await settle();
  }

  /// Opens the server on /p and then a tab for each session of it in [shown],
  /// and of /q, open but not shown, in [other]; all updated half an hour ago.
  Future<void> openTabs(
    List<String> shown, {
    List<String> other = const [],
  }) async {
    List<SessionSummary> rows(List<String> ids, String directory) => [
      for (final id in ids) _at(source.row(id, directory: directory), 0.5),
    ];
    await open((_) => [...rows(shown, '/p'), ...rows(other, '/q')]);
    if (other.isNotEmpty) {
      expect(await contexts.openContext('/q'), isTrue);
      await settle();
      expect(await contexts.activate('/p'), isTrue);
      await settle();
    }
    for (final row in [...rows(shown, '/p'), ...rows(other, '/q')]) {
      expect(await tabs.open(row), SessionTabOpen.opened);
    }
    await settle();
  }

  void dispose() {
    contexts.dispose();
    tabs.dispose();
    catalog.dispose();
    workspace.dispose();
  }
}

/// Fails the first three tab writes, then allows progress so a regression
/// cannot trap the test in an unbounded microtask retry loop.
final class _FailingTabsBackend implements MetadataBackend {
  final delegate = FakeMetadataBackend();
  bool fail = false;
  int attempts = 0;

  @override
  Future<Object?> read(String key) => delegate.read(key);

  @override
  Future<void> write(String key, Object value) async {
    if (key == SessionTabsStore.key && fail && ++attempts <= 3) {
      throw StateError('tab write failed');
    }
    await delegate.write(key, value);
  }

  @override
  Future<void> remove(String key) => delegate.remove(key);
}

void main() {
  late _Rig rig;
  setUp(() => rig = _Rig());
  tearDown(() => rig.dispose());

  test('no session becomes a tab by itself (#668)', () async {
    List<SessionSummary> rows() => [
      _at(rig.source.row('recent', directory: '/p'), 0.1),
      _at(rig.source.row('waits', directory: '/p'), 0.2),
      _at(rig.source.row('q_runs', directory: '/q'), 0.1),
      _at(rig.source.row('q_old', directory: '/q'), 10),
    ];
    await rig.open((_) => rows());
    expect(rig.catalog.sessions.directory, '/p');
    expect(rig.ids, isEmpty);
    rig.source.activityAnswer = SessionActivity(
      running: {rows()[2].info.ref},
      waiting: {rows()[1].info.ref},
    );
    await rig.reread(rows());
    // Neither opening a project nor showing one again adds one.
    expect(await rig.contexts.openContext('/q'), isTrue);
    await rig.reread(rows());
    expect(await rig.contexts.activate('/p'), isTrue);
    await rig.reread(rows());
    expect(rig.catalog.sessions.busy(rows()[2]), isTrue);
    expect(rig.ids, isEmpty);
    // What the user opens does.
    expect(await rig.tabs.open(rows()[3]), SessionTabOpen.opened);
    await settle();
    expect(rig.ids, ['q_old']);
  });

  group('an app start (#668)', () {
    SessionTab tab(String id, {double? openedHoursAgo}) => SessionTab(
      ref: SessionRef(
        const HostId('profile_a'),
        const HarnessInstanceId('profile_a'),
        'ses_$id',
      ),
      project: const ProjectRef(HostId('profile_a'), '/p'),
      title: id,
      lastOpenedAtMs: openedHoursAgo == null
          ? 0
          : _noon
                .subtract(Duration(minutes: (openedHoursAgo * 60).round()))
                .millisecondsSinceEpoch,
    );
    final saved = [
      tab('auto'),
      tab('old', openedHoursAgo: 30),
      tab('pin', openedHoursAgo: 40),
      tab('more', openedHoursAgo: 0.5),
      tab('last', openedHoursAgo: 2),
    ];

    /// Saves [saved] with `last` selected and `pin` pinned, as an earlier run
    /// left them.
    Future<void> seed(FakeMetadataBackend tabs) async {
      tabs.values[SessionTabsStore.key] = SessionTabsStore.encode(
        SessionTabsState(
          tabs: saved,
          selected: {const HostId('profile_a'): saved.last.ref},
        ),
      );
      final earlier = ProjectWorkspaceStore(
        store: V2MetadataStore(backend: rig.backend),
      );
      await earlier.initialize();
      await earlier.open('profile_a', '/p');
      expect(
        await earlier.setPinned(
          'profile_a',
          '/p',
          saved[2].ref.storageKey,
          pinned: true,
        ),
        ProjectStoreResult.saved,
      );
      earlier.dispose();
    }

    test('brings back the last tab, one of the last hour and pins', () async {
      await seed(rig.backend);
      await rig.tabs.initialize();
      expect(rig.ids, ['pin', 'more', 'last']);
      expect(
        rig.tabs.selectedFor(const HostId('profile_a'))?.nativeId,
        'ses_last',
      );
      // The strip asks again when it shows; only the start closes tabs.
      rig.clock = _noon.add(const Duration(hours: 3));
      await rig.tabs.initialize();
      expect(rig.ids, ['pin', 'more', 'last']);
    });

    test('keeps every tab while the pins cannot be read', () async {
      rig.dispose();
      final tabs = FakeMetadataBackend();
      rig = _Rig(tabsBackend: tabs);
      await seed(tabs);
      rig.backend.failRead = true;
      await rig.tabs.initialize();
      expect(rig.ids, ['auto', 'old', 'pin', 'more', 'last']);
    });

    test('keeps every tab when the change cannot be saved', () async {
      await seed(rig.backend);
      rig.backend.failWrite = SessionTabsStore.key;
      await rig.tabs.initialize();
      expect(rig.ids, ['auto', 'old', 'pin', 'more', 'last']);
      rig.backend.failWrite = null;
    });
  });

  test('a failed automatic tab write waits for external input', () async {
    rig.dispose();
    final backend = _FailingTabsBackend();
    rig = _Rig(tabsBackend: backend);
    await rig.openTabs(['s', 'shown']);
    backend.fail = true;
    rig.clock = _noon.add(const Duration(hours: 25));
    // One input after the catalog settles triggers expiry. Subsequent
    // failure notifications must not cause additional write attempts.
    await rig.projects.setPinned('profile_a', '/p', 'other', pinned: true);
    await settle();
    expect(backend.attempts, 1);
    expect(rig.tabs.hasPersistenceError, isTrue);
    expect(rig.ids, ['s', 'shown']);
  });

  test('a cached project cannot resurrect an authoritative deletion', () async {
    await rig.open((source) => [_at(source.row('p', directory: '/p'), 1)]);
    final q = _at(rig.source.row('q', directory: '/q'), 1.5);
    await rig.tabs.open(q);
    await rig.reread([_at(rig.source.row('p', directory: '/p'), 1)]);
    final ref = q.info.ref;
    final read = rig.source.reads.firstWhere((entry) => entry.$1 == ref).$2;
    // The direct read began before this context had a snapshot. A later
    // snapshot must not override its subsequent authoritative not-found.
    expect(await rig.contexts.openContext('/q'), isTrue);
    await settle();
    for (final (i, task) in rig.source.tasks.indexed) {
      if (!task.completion.isCompleted &&
          rig.source.queries[i].project?.canonicalDirectory == '/q') {
        task.completion.complete(Page(items: [q]));
      }
    }
    await settle();
    expect(await rig.contexts.activate('/p'), isTrue);
    await settle();
    expect(rig.catalog.sessions.contextRows('/q'), isNotEmpty);
    read.completion.completeError(
      const SessionCatalogException(SessionCatalogFailure.notFound),
    );
    await settle();
    expect(rig.tabs.deleted(ref), isTrue);
    expect(rig.ids, isNot(contains('q')));
    // Another input must not admit the stale snapshot either.
    expect(await rig.contexts.setPinned(q, pinned: true), isTrue);
    await settle();
    expect(rig.ids, isNot(contains('q')));
  });

  test('known context rows do not need a full session read', () async {
    await rig.openTabs(['p'], other: ['q']);
    expect(rig.ids, ['p', 'q']);
    expect(rig.source.reads, isEmpty);
  });

  test('a tab leaves once idle for 24 hours (#668)', () async {
    await rig.openTabs(['idle', 'shown']);
    List<SessionSummary> rows() => [
      _at(rig.source.row('idle', directory: '/p'), 0.5),
      _at(rig.source.row('shown', directory: '/p'), 0.5),
    ];
    rig.clock = _noon.add(const Duration(hours: 23, minutes: 59));
    await rig.reread(rows());
    expect(rig.ids, ['idle', 'shown']);
    // The selected tab stays whatever its age.
    rig.clock = _noon.add(const Duration(hours: 25));
    await rig.reread(rows());
    expect(rig.ids, ['shown']);
  });

  test('a tab of a project not shown leaves on time, not when shown', () async {
    // #608: an idle tab of a project in the background lingered past its
    // window and then left with the others the moment its project showed.
    await rig.openTabs(['p'], other: ['q']);
    await rig.tabs.open(_at(rig.source.row('p', directory: '/p'), 0.5));
    rig.clock = _noon.add(const Duration(hours: 25));
    await rig.reread([
      _at(rig.source.row('p', directory: '/p'), 0.5),
      _at(rig.source.row('q', directory: '/q'), 0.5),
    ]);
    expect(rig.ids, ['p']);
    expect(await rig.contexts.activate('/q'), isTrue);
    await settle();
    expect(rig.ids, ['p']);
  });

  for (final directory in ['/p', '/q']) {
    test('a session of $directory that may wait keeps its idle tab', () async {
      // /p is shown and /q is not (#668).
      List<SessionSummary> rows() => [
        _at(rig.source.row('s', directory: directory), 0.5),
        _at(rig.source.row('shown', directory: '/p'), 0.5),
      ];
      await rig.openTabs(
        [if (directory == '/p') 's', 'shown'],
        other: [if (directory == '/q') 's'],
      );
      await rig.tabs.open(rows()[1]);
      rig.clock = _noon.add(const Duration(hours: 25));
      // The running read answered and the pending lists of its location did
      // not: unknown is not idle.
      rig.source.activityAnswer = SessionActivity(
        running: const {},
        directories: {directory == '/p' ? '/q' : '/p'},
        waiting: const {},
      );
      await rig.reread(rows());
      expect(rig.ids, containsAll(['s', 'shown']));
      rig.source.activityAnswer = SessionActivity(
        running: const {},
        waiting: {rows()[0].info.ref},
      );
      await rig.reread(rows());
      expect(rig.ids, containsAll(['s', 'shown']));
      // Once known and answered, the idle tab leaves.
      rig.source.activityAnswer = const SessionActivity(
        running: {},
        waiting: {},
      );
      await rig.reread(rows());
      expect(rig.ids, ['shown']);
    });
  }

  test('an idle tab stays while a sub-agent works (#685)', () async {
    await rig.openTabs(['main', 'shown']);
    final rows = [
      _at(rig.source.row('main', directory: '/p'), 0.5),
      _at(rig.source.row('shown', directory: '/p'), 0.5),
      _at(rig.source.row('kid', directory: '/p', parent: 'main'), 0.5),
    ];
    rig.clock = _noon.add(const Duration(hours: 25));
    rig.source.activityAnswer = SessionActivity(
      running: {rows.last.info.ref},
      waiting: const {},
    );
    await rig.reread(rows);
    expect(rig.ids, ['main', 'shown']);
    rig.source.activityAnswer = const SessionActivity(running: {}, waiting: {});
    await rig.reread(rows);
    expect(rig.ids, ['shown']);
  });

  test('showing a project after an hour away changes no tab (#668)', () async {
    await rig.openTabs(['p1', 'p2'], other: ['q1', 'q2']);
    expect(rig.ids, ['p1', 'p2', 'q1', 'q2']);
    rig.clock = _noon.add(const Duration(hours: 5));
    expect(await rig.contexts.activate('/q'), isTrue);
    await rig.reread([
      for (final id in ['q1', 'q2', 'q3'])
        _at(rig.source.row(id, directory: '/q'), id == 'q3' ? -4.9 : 0.5),
      for (final id in ['p1', 'p2'])
        _at(rig.source.row(id, directory: '/p'), 0.5),
    ]);
    expect(rig.ids, ['p1', 'p2', 'q1', 'q2']);
  });

  test('an archived session opens without a tab (#609)', () async {
    await rig.openTabs(['live']);
    final row = _at(rig.source.row('gone', directory: '/p'), 0.1);
    final archived = SessionSummary(
      info: row.info,
      updatedAt: row.updatedAt,
      archivedAt: _noon,
    );
    expect(await rig.tabs.open(archived), SessionTabOpen.archived);
    await settle();
    expect(rig.ids, ['live']);
  });

  test('an archived session is never a tab (#609)', () async {
    SessionSummary archived(SessionSummary row) => SessionSummary(
      info: row.info,
      updatedAt: row.updatedAt,
      archivedAt: _noon,
    );
    await rig.open(
      (source) => [
        _at(source.row('live', directory: '/p'), 0.5),
        archived(_at(source.row('gone', directory: '/p'), 0.2)),
      ],
    );
    final [live, gone] = rig.catalog.sessions.loadedSessions;
    await rig.tabs.open(live);
    expect(await rig.contexts.setPinned(gone, pinned: true), isTrue);
    await settle();
    expect(rig.ids, ['live']);
    await rig.reread([
      archived(_at(rig.source.row('live', directory: '/p'), 0.5)),
    ]);
    expect(rig.ids, isEmpty);
  });

  test('a closed tab stays closed until it is opened again', () async {
    await rig.openTabs(['s']);
    final (:removed, next: _, :unpinned) = await rig.tabs.close(
      rig.tabs.tabs.single.ref,
    );
    expect(removed, isTrue);
    expect(unpinned, isFalse);
    // A newer update does not bring it back (#668).
    await rig.reread([_at(rig.source.row('s', directory: '/p'), 0)]);
    expect(rig.ids, isEmpty);
    final row = rig.catalog.sessions.loadedSessions.single;
    expect(await rig.tabs.open(row), SessionTabOpen.opened);
    await settle();
    expect(rig.tabs.tabs.single.lastOpenedAtMs, _noon.millisecondsSinceEpoch);
    expect(rig.tabs.tabs.single.updatedAtMs, isNotNull);
  });

  /// Opens a project holding a recent session and an old pinned one.
  Future<SessionSummary> pinnedOld() async {
    await rig.open(
      (source) => [
        _at(source.row('r', directory: '/p'), 1),
        _at(source.row('s', directory: '/p'), 30),
      ],
    );
    final row = rig.catalog.sessions.loadedSessions.last;
    await rig.tabs.open(rig.catalog.sessions.loadedSessions.first);
    expect(await rig.contexts.setPinned(row, pinned: true), isTrue);
    await settle();
    // A pin keeps its tab whatever its age.
    expect(rig.ids, ['r', 's']);
    return row;
  }

  test('closing a pinned tab unpins it; undo pins it back first', () async {
    final row = await pinnedOld();
    final tab = rig.tabs.tabs.last;
    final (:removed, next: _, :unpinned) = await rig.tabs.close(tab.ref);
    expect((removed, unpinned), (true, true));
    expect(rig.contexts.isPinned(row), isFalse);
    await settle();
    expect(rig.ids, ['r']);
    expect(
      await rig.tabs.reopen(tab, index: 1, select: false, pin: true),
      isTrue,
    );
    await settle();
    expect(rig.contexts.isPinned(row), isTrue);
    expect(rig.ids, ['r', 's']);
  });

  for (final unreadable in [false, true]) {
    test(
      'close refuses an unknown pin catalog, unreadable=$unreadable',
      () async {
        final row = await pinnedOld();
        final ref = row.info.ref;
        rig.tabs.dispose();
        final projects = ProjectWorkspaceStore(
          store: V2MetadataStore(
            backend: unreadable
                ? (FakeMetadataBackend()..failRead = true)
                : rig.backend,
          ),
        );
        addTearDown(projects.dispose);
        if (unreadable) await projects.initialize();
        final store = SessionTabsStore(
          store: V2MetadataStore(backend: rig.backend),
        );
        rig.tabs = SessionTabsController(store: store, workspace: projects);
        await store.initialize();
        expect((await rig.tabs.close(ref)).removed, isFalse);
        expect(rig.tabs.tabs.any((tab) => tab.ref == ref), isTrue);
        expect(rig.contexts.isPinned(row), isTrue);
      },
    );
  }

  test('a close that cannot be saved puts the pin back', () async {
    final row = await pinnedOld();
    rig.backend.failWrite = SessionTabsStore.key;
    final (:removed, next: _, unpinned: _) = await rig.tabs.close(
      rig.tabs.tabs.last.ref,
    );
    expect(removed, isFalse);
    expect(rig.contexts.isPinned(row), isTrue);
    rig.backend.failWrite = null;
    await settle();
    expect(rig.ids, ['r', 's']);
  });

  test('a concurrent second close leaves the pin alone', () async {
    final row = await pinnedOld();
    final ref = rig.tabs.tabs.last.ref;
    final first = rig.tabs.close(ref);
    final second = await rig.tabs.close(ref);
    expect(second.removed, isFalse);
    expect((await first).removed, isTrue);
    await settle();
    expect(rig.contexts.isPinned(row), isFalse);
    expect(rig.ids, ['r']);
  });

  test('a project closed and opened again has no tab', () async {
    await rig.openTabs(['p'], other: ['q']);
    expect(await rig.contexts.close('/q'), isTrue);
    await settle();
    expect(rig.ids, ['p']);
    expect(await rig.contexts.openContext('/q'), isTrue);
    await settle();
    expect(rig.ids, ['p']);
  });

  test('a tab closed here is not a session the server lost', () async {
    await rig.openTabs(['s']);
    final ref = rig.tabs.tabs.single.ref;
    await rig.tabs.close(ref);
    expect(rig.tabs.deleted(ref), isFalse);
  });
}
