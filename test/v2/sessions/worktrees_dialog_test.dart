import 'package:codewalk/features/sessions/project_contexts_controller.dart';
import 'package:codewalk/features/sessions/worktrees_dialog.dart';
import 'package:codewalk/platform/sessions/project_workspace_store.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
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
  late TreeRig rig;
  late ProjectContextsController contexts;
  TreeSource source() => rig.sources.single as TreeSource;

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 2; i++) {
      await tester.runAsync(_settle);
      await tester.pump(const Duration(milliseconds: 400));
    }
  }

  Future<void> open(WidgetTester tester) async {
    await tester.runAsync(() async {
      rig = TreeRig(
        actions: FakeActionSource(
          endpointSupport: const SessionActionSupport(SessionActionReason.none),
        ),
      );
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
      source().respond([source().row('r1', directory: '/repo')]);
      await read;
      await _settle();
      source().projectReads.last.completion.complete([
        const ProjectInfo(
          ProjectRef(HostId('profile_a'), '/repo', upstreamProjectId: 'p1'),
        ),
      ]);
      await _settle();
    });
    addTearDown(rig.dispose);
    addTearDown(contexts.dispose);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: V2Localizations.localizationsDelegates,
        supportedLocales: V2Localizations.supportedLocales,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () =>
                  worktreesAction(context, contexts, '/repo')?.onTap(),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await settle(tester);
  }

  final remove = find.byKey(const ValueKey('worktree-remove-/t/one'));
  final confirm = find.byKey(const ValueKey('worktree-confirm-yes'));

  testWidgets('removes after a confirmation, and forces only after a second', (
    tester,
  ) async {
    await open(tester);
    source().remove = (force) {
      if (!force) {
        return const WorktreeRemoval(WorktreeOutcome.refused, needsForce: true);
      }
      source().trees = const [Worktree(directory: '/repo', removable: false)];
      return const WorktreeRemoval(WorktreeOutcome.done);
    };
    await tester.tap(remove);
    await settle(tester);
    expect(find.textContaining('on no branch will be lost'), findsOneWidget);
    expect(source().removals, isEmpty);
    await tester.tap(confirm);
    await settle(tester);
    expect(source().removals, [false]);
    expect(find.text('Discard uncommitted changes?'), findsOneWidget);
    await tester.tap(confirm);
    await settle(tester);
    expect(source().removals, [false, true]);
    expect(find.text('one removed'), findsOneWidget);
    expect(find.text('No worktrees'), findsOneWidget);
    // Its conversations stay in the project.
    expect(contexts.homeOf('/t/one'), '/repo');
  });

  testWidgets('sends nothing while one runs or the check fails', (
    tester,
  ) async {
    await open(tester);
    for (final (use, text) in [
      (
        const WorktreeUse(conversations: 1, complete: true, running: true),
        'A conversation is running there',
      ),
      (
        const WorktreeUse(conversations: 200, complete: false, running: null),
        'nothing was removed',
      ),
      (null, 'nothing was removed'),
    ]) {
      source().use = use;
      await tester.tap(remove);
      await settle(tester);
      expect(find.textContaining(text), findsOneWidget);
      expect(confirm, findsNothing);
    }
    expect(source().removals, isEmpty);
  });

  testWidgets('a turn begun during a question stops the removal', (
    tester,
  ) async {
    await open(tester);
    const running = WorktreeUse(
      conversations: 1,
      complete: true,
      running: true,
    );
    final idle = source().use;
    source().remove = (_) =>
        const WorktreeRemoval(WorktreeOutcome.refused, needsForce: true);
    for (final sent in [0, 1]) {
      source().use = idle;
      await tester.tap(remove);
      await settle(tester);
      if (sent == 1) {
        await tester.tap(confirm);
        await settle(tester);
      }
      source().use = running;
      await tester.tap(confirm);
      await settle(tester);
      expect(find.textContaining('is running there'), findsOneWidget);
      expect(source().removals, List.filled(sent, false));
    }
  });

  testWidgets('a lost answer is settled by the list, never resent', (
    tester,
  ) async {
    await open(tester);
    source().remove = (_) => const WorktreeRemoval(WorktreeOutcome.uncertain);
    await tester.tap(remove);
    await settle(tester);
    await tester.tap(confirm);
    await settle(tester);
    expect(find.textContaining("Couldn't confirm the removal"), findsOneWidget);
    expect(source().removals, [false]);
    source().trees = null;
    await tester.tap(find.byKey(const ValueKey('worktrees-refresh')));
    await settle(tester);
    expect(find.text("Couldn't read the worktrees."), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
  });
}
