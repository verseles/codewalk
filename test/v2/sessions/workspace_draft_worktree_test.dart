import 'dart:async';

import 'package:codewalk/features/sessions/project_contexts_controller.dart';
import 'package:codewalk/features/sessions/workspace_draft_controller.dart';
import 'package:codewalk/features/sessions/workspace_draft_worktree.dart';
import 'package:codewalk/features/sessions/workspace_draft_worktree_flow.dart';
import 'package:codewalk/platform/sessions/project_workspace_store.dart';
import 'package:codewalk/platform/sessions/workspace_draft_store.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:codewalk/platform/storage/payload_store.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/sessions/session_actions.dart';
import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../storage/storage_fakes.dart';
import 'fakes.dart';
import 'worktree_fakes.dart';

Future<void> _settle() async {
  for (var i = 0; i < 40; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  late FakeActionSource actions;
  late TreeRig rig;
  late FakeMetadataBackend backend;
  late WorkspaceDraftStore store;
  late WorkspaceDraftController draft;
  const key = WorkspaceDraftKey(
    profileId: 'profile_a',
    harnessId: 'profile_a',
    canonicalDirectory: '/repo',
  );
  TreeSource source() => rig.sources.single as TreeSource;
  WorkspaceDraftWorktreeFlow flow() => draft.worktree;

  WorkspaceDraftController controller() {
    final metadata = V2MetadataStore(backend: backend);
    store = WorkspaceDraftStore(
      payloads: PreferencesPayloadStore(metadata),
      index: metadata,
      delay: Duration.zero,
    );
    return WorkspaceDraftController(catalog: rig.sessions, store: store);
  }

  Future<void> start([void Function(TreeSource source)? prepare]) async {
    rig.prepare = prepare;
    await rig.save('a');
    await rig.sessions.initialize();
    final read = rig.sessions.selectProfile('profile_a');
    source().respond([source().row('r1', directory: '/repo')]);
    await read;
    await draft.openDraft(directory: '/repo');
    await _settle();
  }

  setUp(() {
    actions = FakeActionSource(
      endpointSupport: const SessionActionSupport(SessionActionReason.none),
    );
    rig = TreeRig(actions: actions);
    backend = FakeMetadataBackend();
    draft = controller();
  });
  tearDown(() {
    draft.dispose();
    rig.dispose();
  });

  Future<bool> send() {
    draft.draft.text = 'Fix it';
    actions.createdSessionRef = source().row('new', directory: '/t/x').info.ref;
    return draft.sendFirstPrompt(onBound: (_, _, _) {});
  }

  Future<void> bind() async {
    for (var i = 0; i < 100 && source().reads.isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
    source().reads.last.$2.completion.complete(
      source().row('new', directory: '/t/x'),
    );
  }

  test(
    'nothing is made before the send, then the session starts there',
    () async {
      await start((s) => s.trees = const []);
      expect(flow().offered, DraftWorktreeOffer.offered);
      await flow().enable();
      expect(flow().choice?.branch, 'dev');
      await flow().pick('main');
      expect(source().made, isEmpty);
      final answer = Completer<WorktreeCreation>();
      source().make = (_) => answer.future;
      final sending = send();
      await _settle();
      // Asked once, from the picked branch, its name already on record.
      final asked = source().made.single;
      expect((asked.from, asked.branch), ('/repo', 'main'));
      expect(asked.name, matches(RegExp(r'^main-[0-9a-f]{6}$')));
      expect((await store.read(key))?.worktree?.name, asked.name);
      expect(draft.sending, isTrue);
      expect(actions.created, isEmpty);
      answer.complete(
        const WorktreeCreation(WorktreeOutcome.done, directory: '/t/x'),
      );
      await bind();
      expect(await sending, isTrue);
      expect(actions.created, ['/t/x']);
    },
  );

  test('the project read again for its new worktree holds no send', () async {
    // The app's own wiring: the list waits before it reads again.
    draft.dispose();
    rig.dispose();
    rig = TreeRig(
      actions: actions,
      liveDebounce: const Duration(milliseconds: 60),
    );
    final projects = ProjectWorkspaceStore(
      store: V2MetadataStore(backend: backend),
    );
    draft = WorkspaceDraftController(
      catalog: rig.sessions,
      store: store,
      projects: projects,
    );
    final contexts = ProjectContextsController(
      catalog: rig.sessions,
      store: projects,
    );
    addTearDown(contexts.dispose);
    await contexts.initialize();
    await start();
    expect(contexts.active, '/repo');
    await flow().enable();
    source().make = (_) async =>
        const WorktreeCreation(WorktreeOutcome.done, directory: '/t/x');
    source().autoContexts = false;
    final sending = send();
    for (var i = 0; i < 40; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    // Not refused and not sent: it waits for the list.
    expect(rig.sessions.createReason, isNot(SessionActionReason.none));
    expect(actions.created, isEmpty);
    expect(draft.sending, isTrue);
    expect(contexts.homeOf('/t/x'), '/repo');
    expect(draft.worktree.preparing(draft.currentKey), isTrue);
    // An app closed here finds the draft as it was, not sent in doubt (#720).
    expect((await store.read(key))?.status, WorkspaceDraftStatus.ready);
    source().respond([source().row('r1', directory: '/repo')]);
    await bind();
    expect(await sending, isTrue);
    expect(actions.created, ['/t/x']);
  });

  test('a worktree removed before its send is not used', () async {
    await start((s) => s.trees = const []);
    await store.setWorktree(
      key,
      const DraftWorktree(branch: 'dev', name: 'x', directory: '/t/x'),
    );
    await draft.openDraft(directory: '/repo');
    await _settle();
    expect(await send(), isFalse);
    expect(flow().notice, DraftWorktreeNotice.gone);
    expect(flow().choice, const DraftWorktree(branch: 'dev'));
    expect(actions.created, isEmpty);
    expect(draft.canSend, isTrue);
  });

  test('a draft left meanwhile keeps the worktree for the next send', () async {
    await start();
    await flow().enable();
    final answer = Completer<WorktreeCreation>();
    source().make = (_) => answer.future;
    final sending = send();
    await _settle();
    // Another draft is usable while this one waits.
    await draft.openDraft(directory: '/clone');
    expect(draft.currentKey?.canonicalDirectory, '/clone');
    expect(draft.sending, isFalse);
    answer.complete(
      const WorktreeCreation(WorktreeOutcome.done, directory: '/t/x'),
    );
    expect(await sending, isFalse);
    expect(actions.created, isEmpty);
    source().trees = const [Worktree(directory: '/t/x', removable: true)];
    await draft.openDraft(directory: '/repo');
    await _settle();
    expect(draft.status, WorkspaceDraftStatus.ready);
    expect(flow().choice?.directory, '/t/x');
    final next = send();
    await bind();
    expect(await next, isTrue);
    expect(source().made, hasLength(1));
    expect(actions.created, ['/t/x']);
  });

  test('a lost answer is looked up, never repeated', () async {
    await start();
    await flow().enable();
    source().make = (name) async {
      source().trees = [Worktree(directory: '/t/$name', removable: true)];
      return const WorktreeCreation(WorktreeOutcome.uncertain);
    };
    expect(await send(), isFalse);
    expect(flow().check, DraftWorktreeCheck.found);
    expect(draft.canSend, isFalse);
    expect(draft.draft.text, 'Fix it');
    await flow().useFound();
    expect(flow().choice?.directory, '/t/${source().made.single.name}');
    expect(draft.canSend, isTrue);
    expect(source().made, hasLength(1));
  });

  test('one made at another address is not kept for this draft', () async {
    await start();
    await flow().enable();
    final answer = Completer<WorktreeCreation>();
    source().make = (_) => answer.future;
    final sending = send();
    await _settle();
    final hosts = rig.hosts;
    final saved = hosts.profiles.single;
    expect(
      await hosts.updateProfile(
        saved,
        label: saved.label,
        endpoint: saved.endpoint.resolve('/other/'),
        expectedRevision: hosts.catalogRevision,
      ),
      isTrue,
    );
    answer.complete(
      const WorktreeCreation(WorktreeOutcome.done, directory: '/t/x'),
    );
    expect(await sending, isFalse);
    expect(
      (await store.read(key))?.worktree,
      const DraftWorktree(branch: 'dev'),
    );
    expect(actions.created, isEmpty);
  });

  test('turning it off leaves no record of an empty draft', () async {
    await start();
    await flow().enable();
    expect(await store.read(key), isNotNull);
    await flow().disable();
    expect(await store.read(key), isNull);
  });

  test('a restart while it was made leaves it to be looked for', () async {
    await start();
    await flow().enable();
    source().make = (_) => Completer<WorktreeCreation>().future;
    unawaited(send());
    await _settle();
    draft.dispose();
    source().trees = const [];
    draft = controller();
    await draft.openDraft(directory: '/repo');
    await _settle();
    expect(draft.status, WorkspaceDraftStatus.ready);
    expect(flow().check, DraftWorktreeCheck.missing);
    expect(draft.canSend, isFalse);
    await flow().discard();
    expect(draft.canSend, isTrue);
    expect(flow().choice, const DraftWorktree(branch: 'dev'));
  });

  test(
    'no second send gets in while the worktree is handed over (#720)',
    () async {
      await start((s) => s.trees = const []);
      await flow().enable();
      source().make = (_) async =>
          const WorktreeCreation(WorktreeOutcome.done, directory: '/t/x');
      final others = <Future<bool>>[];
      void again() {
        if (actions.created.isEmpty && draft.canSend) others.add(send());
      }

      final sending = send();
      draft.addListener(again);
      await bind();
      expect(await sending, isTrue);
      draft.removeListener(again);
      expect(others, isEmpty);
      expect(actions.created, ['/t/x']);
    },
  );

  test('a refusal says why and leaves the draft to be sent again', () async {
    await start((s) => s.trees = const []);
    await flow().enable();
    source().make = (_) async =>
        const WorktreeCreation(WorktreeOutcome.refused, reason: 'bad script');
    expect(await send(), isFalse);
    expect(flow().notice, DraftWorktreeNotice.refused);
    expect(flow().reason, 'bad script');
    expect(draft.canSend, isTrue);
    expect(actions.created, isEmpty);
  });

  test('a session refused after it was made reuses the worktree', () async {
    await start();
    await flow().enable();
    source().make = (_) async =>
        const WorktreeCreation(WorktreeOutcome.done, directory: '/t/x');
    actions.outcomes['create'] = SessionActionOutcome.rejected;
    expect(await send(), isFalse);
    expect(draft.status, WorkspaceDraftStatus.failed);
    await draft.discardAttempt();
    expect(flow().choice?.directory, '/t/x');
    expect(draft.canSend, isTrue);
  });

  test('what cannot have one is told apart', () async {
    CheckoutInfo at({bool repository = true, String root = '/repo'}) =>
        CheckoutInfo(
          directory: '/repo',
          projectId: 'p1',
          root: root,
          origin: root,
          repository: repository,
          branch: 'main',
        );
    await start((s) => s.info = null);
    expect(flow().offered, DraftWorktreeOffer.unread);
    // A send asks again instead of refusing for good.
    await store.setWorktree(key, const DraftWorktree(branch: 'dev'));
    await draft.openDraft(directory: '/repo');
    await _settle();
    expect(await send(), isFalse);
    expect(flow().notice, DraftWorktreeNotice.unavailable);
    expect(source().made, isEmpty);
    expect(draft.canSend, isTrue);
    await flow().disable();
    for (final info in [at(repository: false), at(root: '/')]) {
      source().info = (_) => info;
      await flow().read();
      expect(flow().offered, DraftWorktreeOffer.none);
    }
    source().info = (_) => at();
    await flow().read();
    expect(flow().offered, DraftWorktreeOffer.offered);
    source().choices = const BranchChoices();
    await flow().enable();
    expect(flow().notice, DraftWorktreeNotice.noCommits);
    expect(flow().choice, isNull);
    source().choices = null;
    await flow().enable();
    expect(flow().notice, DraftWorktreeNotice.branchesUnread);
    expect(flow().choice, isNull);
  });

  testWidgets('the chip turns it on and picks where it starts', (tester) async {
    await tester.runAsync(start);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: V2Localizations.localizationsDelegates,
        supportedLocales: V2Localizations.supportedLocales,
        home: Scaffold(
          body: ListenableBuilder(
            listenable: draft,
            builder: (_, _) => WorkspaceDraftWorktree(controller: draft),
          ),
        ),
      ),
    );
    Future<void> settle() async {
      await tester.runAsync(_settle);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.runAsync(_settle);
      await tester.pump(const Duration(milliseconds: 400));
    }

    await tester.tap(find.byKey(const ValueKey('draft-worktree')));
    await settle();
    expect(find.text('Starts from dev'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('draft-worktree-branch')));
    await settle();
    source().choices = null;
    await tester.enterText(
      find.byKey(const ValueKey('searchable_picker_search')),
      'ma',
    );
    await settle();
    expect(source().asked.last, 'branches ma');
    source().choices = const BranchChoices(branches: ['main']);
    await tester.tap(find.byKey(const ValueKey('searchable_picker_retry')));
    await settle();
    await tester.tap(find.text('main'));
    await settle();
    expect(find.text('Starts from main'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('draft-worktree')));
    await settle();
    expect(find.byKey(const ValueKey('draft-worktree-branch')), findsNothing);
  });
}
