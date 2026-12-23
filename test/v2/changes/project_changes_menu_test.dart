import 'dart:async';

import 'package:codewalk/features/changes/project_changes_page.dart';
import 'package:codewalk/features/files/project_files_page.dart';
import 'package:codewalk/shared/sessions/session_live_source.dart';
import 'package:codewalk/shared/sessions/session_project_files.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../files/files_fakes.dart';
import '../sessions/composer_fakes.dart';
import '../sessions/live_fakes.dart';
import '../sessions/workspace_live_support.dart';
import 'changes_fakes.dart';

final _menu = find.byKey(const ValueKey('workspace-actions'));
final _entry = find.byKey(const ValueKey('workspace-changes'));
final _screen = find.byType(ProjectChangesView);

/// Opens session one, whose harness reads [changes] when given.
Future<LiveHandle> _openSession(
  WidgetTester tester,
  WorkspaceApp app,
  ChangesFake? changes, {
  ProjectFiles? files,
}) async {
  final source = app.rig.sources.single;
  final ref = source.row('one').info.ref;
  for (final (read, task) in source.reads.toList()) {
    if (read != ref || task.completion.isCompleted) continue;
    task.completion.complete(
      source.served.firstWhere((row) => row.info.ref == ref),
    );
    await settleWorkspace(tester);
  }
  final handle = app.directory.grant(ref, outbox: FakeOutbox())
    ..projectChangesPort = changes
    ..projectFilesPort = files;
  await tester.pump();
  handle.emit(
    SessionLiveView(
      session: ref,
      phase: SessionLivePhase.live,
      state: liveState(ref),
    ),
  );
  await settleWorkspace(tester);
  return handle;
}

Future<void> _openChanges(WidgetTester tester) async {
  await tester.tap(_menu);
  await settleWorkspace(tester);
  await tester.tap(_entry);
  await settleWorkspace(tester);
  expect(_screen, findsOneWidget);
}

void main() {
  testWidgets('a harness that cannot read them lists no Changes', (
    tester,
  ) async {
    final app = await launchWorkspace(tester);
    await _openSession(tester, app, null);
    await tester.tap(_menu);
    await settleWorkspace(tester);
    expect(
      find.byKey(const ValueKey('workspace-display-menu')),
      findsOneWidget,
    );
    expect(_entry, findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('the menu lists Changes after Files', (tester) async {
    final app = await launchWorkspace(tester);
    await _openSession(
      tester,
      app,
      ChangesFake(),
      files: ProjectFake(const {'lib/a.dart': 'a'}, root: '/w'),
    );
    await tester.tap(_menu);
    await settleWorkspace(tester);
    expect(
      tester.getTopLeft(_entry).dy,
      greaterThan(
        tester.getTopLeft(find.byKey(const ValueKey('workspace-files'))).dy,
      ),
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Open in Files opens the file over the list', (tester) async {
    final app = await launchWorkspace(tester);
    final changes = ChangesFake(root: '/w')
      ..uncommitted = [change('lib/a.dart', patch: hunk(1, 1))];
    final files = ProjectFake(const {'lib/a.dart': 'a'}, root: '/w');
    await _openSession(tester, app, changes, files: files);
    await _openChanges(tester);
    await tester.tap(find.byKey(const ValueKey('changes-file-lib/a.dart')));
    await settleWorkspace(tester);
    await tester.tap(find.byKey(const ValueKey('changes-open-file')));
    await settleWorkspace(tester);
    expect(find.byType(ProjectFilesView), findsOneWidget);
    expect(files.reads.map((read) => read.$1), contains('lib/a.dart'));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final (name, go) in <(String, void Function(WorkspaceApp))>[
    (
      'a push to the settings',
      (app) => unawaited(app.dependencies.router.push<void>('/settings')),
    ),
    (
      'a push to the servers',
      (app) => unawaited(app.dependencies.router.push<void>('/hosts')),
    ),
    (
      'another conversation, as a notification opens it',
      (app) => app.dependencies.router.go('/s/profile_a/ses_two'),
    ),
  ]) {
    testWidgets('$name closes the screen and drops its read', (tester) async {
      final app = await launchWorkspace(tester);
      final changes = ChangesFake(root: '/w')..held = Completer();
      await _openSession(tester, app, changes);
      await _openChanges(tester);
      expect(changes.reads, hasLength(1));
      go(app);
      await settleWorkspace(tester);
      expect(
        find.byType(ProjectChangesView, skipOffstage: false),
        findsNothing,
      );
      expect(changes.cancelled, hasLength(1));
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
