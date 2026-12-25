import 'dart:async';

import 'package:codewalk/features/sessions/project_contexts_controller.dart';
import 'package:codewalk/features/sessions/session_tabs_controller.dart';
import 'package:codewalk/platform/sessions/project_workspace_store.dart';
import 'package:codewalk/platform/sessions/session_tabs_store.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter_test/flutter_test.dart';

import '../storage/storage_fakes.dart';
import 'worktree_fakes.dart';

const _host = HostId('profile_a');

Future<void> _settle() async {
  for (var i = 0; i < 30; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  late TreeRig rig;
  late FakeMetadataBackend backend;
  late ProjectContextsController contexts;
  TreeSource source() => rig.sources.single as TreeSource;

  Future<void> projects(List<String> directories) async {
    source().projectReads.last.completion.complete([
      for (final directory in directories)
        ProjectInfo(ProjectRef(_host, directory, upstreamProjectId: 'p1')),
    ]);
    await _settle();
  }

  setUp(() async {
    rig = TreeRig();
    backend = FakeMetadataBackend();
    contexts = ProjectContextsController(
      catalog: rig.sessions,
      store: ProjectWorkspaceStore(store: V2MetadataStore(backend: backend)),
    );
    await rig.save('a');
    await rig.sessions.initialize();
    await contexts.initialize();
    final read = rig.sessions.selectProfile('profile_a');
    source().respond([
      source().row('r1', directory: '/repo'),
      source().row('t1', directory: '/t/one'),
      source().row('c1', directory: '/clone'),
    ]);
    await read;
    await _settle();
    source().asked.clear();
  });

  tearDown(() {
    contexts.dispose();
    rig.dispose();
  });

  List<String?> shown() => [
    for (final row in rig.sessions.sessions)
      row.info.project?.canonicalDirectory,
  ];

  test('the shown project lists the conversations of its worktrees', () async {
    expect(shown(), ['/repo']);
    // The next reads of the project name its worktrees.
    source().autoContexts = false;
    await projects(['/repo']);
    expect(contexts.homeOf('/t/one'), '/repo');
    expect(source().asked, ['list p1']);
    final query = source().queries.last;
    expect(query.project?.canonicalDirectory, '/repo');
    expect(query.family?.projectId, 'p1');
    expect(query.family?.checkouts, {'/t/one'});
    source().respond([
      source().row('r1', directory: '/repo'),
      source().row('t1', directory: '/t/one'),
    ]);
    await _settle();
    expect(shown(), ['/repo', '/t/one']);
    expect(rig.sessions.failure, isNull);
    // The worktree is no project of its own.
    expect(contexts.open, ['/repo']);
  });

  test('one the server lost stays known, and a failed read too', () async {
    await projects(['/repo']);
    expect(contexts.worktrees.removable('profile_a', '/repo'), hasLength(1));
    expect(contexts.worktrees.removed('/repo', '/t/one'), isFalse);
    source().trees = null;
    await contexts.worktrees.refresh('profile_a');
    expect(contexts.worktrees.removed('/repo', '/t/one'), isFalse);
    source().trees = const [Worktree(directory: '/repo', removable: false)];
    await contexts.worktrees.refresh('profile_a');
    expect(contexts.homeOf('/t/one'), '/repo');
    expect(contexts.worktrees.removed('/repo', '/t/one'), isTrue);
    expect(contexts.worktrees.removable('profile_a', '/repo'), isEmpty);
  });

  test('one made here is not called removed before the next answer', () async {
    await projects(['/repo']);
    await contexts.worktrees.store.addCheckouts('profile_a', '/repo', 'p1', [
      '/t/new',
    ]);
    expect(contexts.homeOf('/t/new'), '/repo');
    expect(contexts.worktrees.removed('/repo', '/t/new'), isFalse);
    // Learned here, so the list is read again by itself, once.
    await _settle();
    expect(source().asked, ['list p1', 'list p1']);
    expect(contexts.worktrees.removed('/repo', '/t/new'), isTrue);
  });

  test('with two clones open each worktree is under its own', () async {
    await contexts.openContext('/clone');
    source().trees = const [
      Worktree(directory: '/repo', removable: false),
      Worktree(directory: '/clone', removable: false),
      Worktree(directory: '/t/one', removable: true),
      Worktree(directory: '/t/two', removable: true),
    ];
    await projects(['/repo', '/clone']);
    expect(contexts.homeOf('/t/one'), '/repo');
    expect(contexts.homeOf('/t/two'), '/clone');
  });

  test('one learned under another clone moves to its own', () async {
    source()
      ..origins = const {'/t/one': '/clone'}
      ..trees = const [Worktree(directory: '/t/one', removable: true)];
    await projects(['/repo', '/clone']);
    expect(contexts.homeOf('/t/one'), '/repo');
    await contexts.openContext('/clone');
    await _settle();
    expect(contexts.homeOf('/t/one'), '/clone');
    // Each is asked about once.
    await contexts.worktrees.refresh('profile_a');
    expect(source().asked.where((a) => a == 'origin /t/one'), hasLength(1));
  });

  test('a server starts in the project of its latest conversation', () async {
    contexts.dispose();
    rig.dispose();
    rig = TreeRig()
      ..prepare = (source) => source.origins = const {'/t/new': '/repo'};
    contexts = ProjectContextsController(
      catalog: rig.sessions,
      store: ProjectWorkspaceStore(
        store: V2MetadataStore(backend: FakeMetadataBackend()),
      ),
    );
    await rig.save('a');
    await rig.sessions.initialize();
    await contexts.initialize();
    final read = rig.sessions.selectProfile('profile_a');
    source().respond([source().row('n1', directory: '/t/new')]);
    await read;
    await _settle();
    expect(contexts.open, ['/repo']);
  });

  test('a link to a worktree of a server without projects yet opens the '
      'project it is of (#720)', () async {
    contexts.dispose();
    rig.dispose();
    rig = TreeRig()
      ..prepare = (source) => source.origins = const {'/t/new': '/repo'};
    contexts = ProjectContextsController(
      catalog: rig.sessions,
      store: ProjectWorkspaceStore(
        store: V2MetadataStore(backend: FakeMetadataBackend()),
      ),
    );
    await rig.save('a');
    await rig.sessions.initialize();
    await contexts.initialize();
    final read = rig.sessions.selectProfile('profile_a');
    contexts.recordView(source().row('n1', directory: '/t/new'));
    await _settle();
    expect(contexts.open, ['/repo']);
    expect(contexts.active, '/repo');
    expect(contexts.viewOf('/repo')?.nativeId, 'ses_n1');
    source().respond([source().row('n1', directory: '/t/new')]);
    await read;
    await _settle();
    expect(contexts.open, ['/repo']);
  });

  test(
    'a folder read while the server was loading it is read again (#720)',
    () async {
      source().info = (directory) => CheckoutInfo(
        directory: directory,
        projectId: 'global',
        root: '/',
        origin: '/',
        repository: false,
      );
      await projects(const ['/elsewhere']);
      expect(contexts.worktrees.projectId('/repo'), isNull);
      source().info = (directory) => CheckoutInfo(
        directory: directory,
        projectId: 'p1',
        root: directory,
        origin: directory,
        repository: true,
      );
      await contexts.worktrees.refresh('profile_a');
      expect(contexts.worktrees.projectId('/repo'), 'p1');
      // Known by now, it is not asked about again.
      source().asked.clear();
      await contexts.worktrees.refresh('profile_a');
      expect(source().asked, isNot(contains('checkout /repo')));
    },
  );

  test('a link chooses the project of a server that has none, not its latest '
      'conversation (#720)', () async {
    contexts.dispose();
    rig.dispose();
    final gate = Completer<void>();
    rig = TreeRig()
      ..prepare = (source) => source
        ..origins = const {'/t/new': '/repo'}
        ..originGate = gate;
    contexts = ProjectContextsController(
      catalog: rig.sessions,
      store: ProjectWorkspaceStore(
        store: V2MetadataStore(backend: FakeMetadataBackend()),
      ),
    );
    await rig.save('a');
    await rig.sessions.initialize();
    await contexts.initialize();
    final read = rig.sessions.selectProfile('profile_a');
    contexts.recordView(source().row('n1', directory: '/t/new'));
    source().respond([source().row('x1', directory: '/latest')]);
    await read;
    await _settle();
    expect(contexts.open, isEmpty);
    gate.complete();
    await _settle();
    expect(contexts.open, ['/repo']);
  });

  test('an unknown worktree is asked about until the server tells', () async {
    await projects(['/repo']);
    source()
      ..origins = const {'/t/new': '/clone'}
      ..originUnread = true;
    final row = source().row('n1', directory: '/t/new');
    contexts.recordView(row);
    await _settle();
    expect(contexts.open, ['/repo']);
    source().originUnread = false;
    contexts.recordView(row);
    await _settle();
    expect(contexts.open, ['/repo', '/clone']);
    // Its project closed and the worktree removed: this device remembers.
    await contexts.openContext('/repo');
    await contexts.close('/clone');
    source().origins = const {};
    contexts.recordView(row);
    await _settle();
    expect(contexts.active, '/clone');
    expect(contexts.open, ['/repo', '/clone']);
  });

  test('two views of an unknown worktree keep the last one', () async {
    await projects(['/repo']);
    source().origins = const {'/t/new': '/repo'};
    await contexts.openContext('/clone');
    contexts
      ..recordView(source().row('n1', directory: '/t/new'))
      ..recordView(source().row('n2', directory: '/t/new'));
    await _settle();
    expect(contexts.active, '/repo');
    expect(contexts.viewOf('/repo')?.nativeId, 'ses_n2');
  });

  test('a conversation in an unknown worktree opens its project', () async {
    await projects(['/repo']);
    source().origins = const {'/t/new': '/clone'};
    contexts.recordView(source().row('n1', directory: '/t/new'));
    await _settle();
    expect(contexts.active, '/clone');
    expect(contexts.homeOf('/t/new'), '/clone');
    expect(contexts.open, ['/repo', '/clone']);
    // Any other folder opens as a project, as before.
    contexts.recordView(source().row('o1', directory: '/other'));
    await _settle();
    expect(contexts.active, '/other');
    // Leaving meanwhile opens nothing.
    contexts.recordView(source().row('p1', directory: '/late'));
    contexts.recordHome();
    await _settle();
    expect(contexts.active, '/other');
  });

  test('a project picked while a worktree is asked about stays', () async {
    await projects(['/repo']);
    final gate = Completer<void>();
    source()
      ..origins = const {'/t/new': '/repo'}
      ..originGate = gate;
    await contexts.openContext('/clone');
    contexts.recordView(source().row('n1', directory: '/t/new'));
    await contexts.openContext('/picked');
    gate.complete();
    await _settle();
    expect(contexts.active, '/picked');
  });

  test('a tab follows its worktree conversation while not shown', () async {
    final tabs = SessionTabsController(
      catalog: rig.sessions,
      store: SessionTabsStore(store: V2MetadataStore(backend: backend)),
    );
    addTearDown(tabs.dispose);
    await tabs.initialize();
    await projects(['/repo']);
    await tabs.open(source().row('t1', directory: '/t/one'));
    expect(tabs.tabs.single.project?.canonicalDirectory, '/repo');
    await contexts.openContext('/clone');
    source().serve([
      source().row('r1', directory: '/repo'),
      source().row('t1', directory: '/t/one', title: 'Renamed'),
    ]);
    unawaited(rig.sessions.refresh());
    await _settle();
    expect(tabs.tabs.single.title, 'Renamed');
    expect(tabs.tabs.single.project?.canonicalDirectory, '/repo');
  });

  test('an unread folder leaves a worktree without a guess', () async {
    await contexts.openContext('/clone');
    source()
      ..info = null
      ..trees = const [Worktree(directory: '/t/two', removable: true)];
    // Only one of the two clones is known to be of the repository.
    source().projectReads.last.completion.complete([
      const ProjectInfo(ProjectRef(_host, '/repo', upstreamProjectId: 'p1')),
    ]);
    await _settle();
    expect(contexts.homeOf('/t/two'), '/t/two');
  });

  test('a worktree opened as a project is its own', () async {
    await projects(['/repo']);
    await contexts.openContext('/t/one');
    await _settle();
    expect(contexts.homeOf('/t/one'), '/t/one');
    expect(
      source().contextQueries.last.family?.checkouts ?? const <String>{},
      isNot(contains('/t/one')),
    );
  });
}
