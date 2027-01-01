import 'dart:async';
import 'dart:convert';

import 'package:codewalk/app/app_preferences_controller.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:codewalk/shared/rendering/file_path_markdown.dart';
import 'package:codewalk/shared/sessions/session_live_source.dart';
import 'package:codewalk/shared/sessions/session_project_files.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/gestures.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../sessions/composer_fakes.dart';
import '../sessions/live_fakes.dart';
import '../sessions/workspace_live_support.dart';
import '../storage/storage_fakes.dart';

const _host = HostId('profile_a');

final class _Read<T> implements ProjectFileRead<T> {
  _Read(this.result);
  @override
  final Future<T> result;
  @override
  void cancel() {}
}

/// The project of session one (`/w`): folders map to their children.
final class _Files implements ProjectFiles {
  final folders = <String?, List<(String, FileKind)>>{
    null: [('lib/', FileKind.directory), ('README.md', FileKind.file)],
    'lib': [('lib/main.dart', FileKind.file)],
  };
  final contents = <String, List<int>>{
    'README.md': utf8.encode('# Hello'),
    'lib/main.dart': utf8.encode('void main() {}\n'),
  };
  final lists = <String?>[];
  final reads = <String>[];

  /// A listing of a folder waits for it.
  Completer<void>? held;

  @override
  String get root => '/w';

  @override
  bool get canFind => true;

  @override
  ProjectFileRead<List<FileEntry>> list({String? path}) {
    lists.add(path);
    return _Read(
      Future.value(path == null ? null : held?.future).then(
        (_) => [
          for (final (name, kind)
              in folders[path] ?? const <(String, FileKind)>[])
            FileEntry(
              ref: FileRef(project: ProjectRef(_host, root), path: name),
              kind: OpenValue.known(kind),
            ),
        ],
      ),
    );
  }

  @override
  ProjectFileRead<List<FileEntry>> find(String query) =>
      _Read(Future.value(const <FileEntry>[]));

  @override
  ProjectFileRead<ProjectFileBytes> read(String path, {required int maxBytes}) {
    reads.add(path);
    final bytes = contents[path];
    return _Read(
      bytes == null
          ? Future.error(
              const ProjectFileException(ProjectFileFailure.notFound),
            )
          : Future.value(ProjectFileBytes(bytes: Uint8List.fromList(bytes))),
    );
  }
}

/// Opens the live view of session one, whose harness reads [files] when
/// given and no project files otherwise.
Future<void> _openSession(
  WidgetTester tester,
  WorkspaceApp app,
  ProjectFiles? files, {
  List<TimelineItem> items = const [],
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
    ..projectFilesPort = files;
  await tester.pump();
  handle.emit(
    SessionLiveView(
      session: ref,
      phase: SessionLivePhase.live,
      state: liveState(ref, items: items),
    ),
  );
  await settleWorkspace(tester);
}

final _sidebar = find.byKey(const ValueKey('workspace-files-sidebar'));
final _handle = find.byKey(const ValueKey('workspace-files-sidebar-handle'));
final _toggle = find.byKey(const ValueKey('workspace-files-sidebar-toggle'));

double _width(WidgetTester tester) => tester.getSize(_sidebar).width;

void main() {
  for (final width in const [1100.0, 1280.0]) {
    testWidgets('a $width dp workspace shows the project tree at the start', (
      tester,
    ) async {
      final app = await launchWorkspace(tester, size: Size(width, 800));
      await _openSession(tester, app, _Files());
      expect(_sidebar, findsOneWidget);
      expect(_toggle, findsOneWidget);
      expect(
        find.byKey(const ValueKey('files-sidebar-entry-lib/')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('files-sidebar-entry-README.md')),
        findsOneWidget,
      );
      // Conversations | files | chat.
      final conversations = tester.getRect(
        find.byKey(const ValueKey('workspace-sidebar')),
      );
      final files = tester.getRect(_sidebar);
      final chat = tester.getRect(
        find.byKey(const ValueKey('workspace-files-sidebar-chat')),
      );
      expect(conversations.right, lessThanOrEqualTo(files.left));
      expect(files.right, lessThanOrEqualTo(chat.left));
      expect(_width(tester), AppPreferencesController.filePaneDefault);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('a narrower workspace keeps only the Files action', (
    tester,
  ) async {
    final app = await launchWorkspace(tester, size: const Size(1099, 800));
    await _openSession(tester, app, _Files());
    expect(_sidebar, findsNothing);
    expect(_toggle, findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a harness without project files has no sidebar or toggle', (
    tester,
  ) async {
    final app = await launchWorkspace(tester);
    await _openSession(tester, app, null);
    expect(_sidebar, findsNothing);
    expect(_toggle, findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a session the server reports gone drops the sidebar', (
    tester,
  ) async {
    final app = await launchWorkspace(tester);
    await _openSession(tester, app, _Files());
    expect(_sidebar, findsOneWidget);
    final handle = app.directory.handles.last;
    handle.emit(
      SessionLiveView(
        session: handle.session,
        phase: SessionLivePhase.evicted,
        failure: SessionLiveFailure.notFound,
      ),
    );
    await settleWorkspace(tester);
    expect(_sidebar, findsNothing);
    expect(_toggle, findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('the header hides the sidebar and the toolbar shows it again', (
    tester,
  ) async {
    final app = await launchWorkspace(tester);
    final preferences = app.dependencies.preferences;
    await _openSession(tester, app, _Files());
    final composer = find.byKey(const ValueKey('live-composer-input'));
    expect(composer, findsOneWidget);
    await tester.enterText(composer, 'kept draft');
    await tester.pump();

    await tester.tap(find.byKey(const ValueKey('files-sidebar-hide')));
    await settleWorkspace(tester);
    expect(preferences.filePaneHidden, isTrue);
    expect(_sidebar, findsNothing);
    expect(
      tester.widget<IconButton>(_toggle).tooltip,
      app.l10n.filesSidebarShow,
    );
    // The conversation stays as it was.
    expect(find.text('kept draft'), findsOneWidget);

    await tester.tap(_toggle);
    await settleWorkspace(tester);
    expect(preferences.filePaneHidden, isFalse);
    expect(_sidebar, findsOneWidget);
    expect(
      tester.widget<IconButton>(_toggle).tooltip,
      app.l10n.filesSidebarHide,
    );
    expect(find.text('kept draft'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('the sidebar resizes at once and saves when the drag ends', (
    tester,
  ) async {
    final app = await launchWorkspace(tester);
    final preferences = app.dependencies.preferences;
    await _openSession(tester, app, _Files());

    final gesture = await tester.startGesture(tester.getCenter(_handle));
    await gesture.moveBy(const Offset(40, 0));
    await gesture.moveBy(const Offset(20, 0));
    await tester.pump();
    expect(_width(tester), closeTo(340, 1));
    expect(preferences.filePaneWidth, isNull);
    await gesture.up();
    await settleWorkspace(tester);
    expect(preferences.filePaneWidth, closeTo(340, 1));

    await tester.drag(_handle, const Offset(400, 0));
    await settleWorkspace(tester);
    expect(preferences.filePaneWidth, AppPreferencesController.filePaneMax);
    await tester.drag(_handle, const Offset(-600, 0));
    await settleWorkspace(tester);
    expect(preferences.filePaneWidth, AppPreferencesController.filePaneMin);

    // A double tap restores the default.
    await tester.tap(_handle);
    await tester.pump(kDoubleTapMinTime);
    await tester.tap(_handle);
    await settleWorkspace(tester);
    expect(preferences.filePaneWidth, isNull);
    expect(_width(tester), AppPreferencesController.filePaneDefault);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a narrow room narrows the shown sidebar, not the saved width', (
    tester,
  ) async {
    final app = await launchWorkspace(tester, size: const Size(1100, 800));
    final preferences = app.dependencies.preferences;
    preferences.setFilePaneWidth(500);
    await _openSession(tester, app, _Files());
    final chat = tester.getSize(
      find.byKey(const ValueKey('workspace-files-sidebar-chat')),
    );
    expect(_width(tester), lessThan(500));
    expect(chat.width, greaterThanOrEqualTo(320));
    expect(preferences.filePaneWidth, 500);
    final shown = _width(tester);
    await tester.drag(_handle, const Offset(40, 0));
    await settleWorkspace(tester);
    expect(preferences.filePaneWidth, 500);
    await tester.drag(_handle, const Offset(-40, 0));
    await settleWorkspace(tester);
    expect(_width(tester), closeTo(shown - 40, 1));
    expect(preferences.filePaneWidth, closeTo(shown - 40, 1));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a file opens in the Files dialog, revealed in its tree', (
    tester,
  ) async {
    final app = await launchWorkspace(tester);
    final files = _Files();
    await _openSession(tester, app, files);

    await tester.tap(find.byKey(const ValueKey('files-sidebar-entry-lib/')));
    await settleWorkspace(tester);
    expect(files.lists, contains('lib'));
    await tester.tap(
      find.byKey(const ValueKey('files-sidebar-entry-lib/main.dart')),
    );
    await settleWorkspace(tester);

    expect(files.reads, contains('lib/main.dart'));
    expect(
      find.byKey(const ValueKey('files-pane-lib/main.dart')),
      findsOneWidget,
    );
    final row = find.byKey(const ValueKey('files-entry-lib/main.dart'));
    expect(row, findsOneWidget);
    expect(tester.widget<ListTile>(row).selected, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a press on the sidebar drops the scroll it would restore', (
    tester,
  ) async {
    final app = await launchWorkspace(tester);
    final files = _Files();
    files.folders[null] = [
      ('lib/', FileKind.directory),
      for (var i = 10; i < 80; i++) ('z$i.txt', FileKind.file),
    ];
    await _openSession(tester, app, files);
    final tree = find.descendant(
      of: _sidebar,
      matching: find.byKey(const PageStorageKey<String>('files-tree')),
    );
    double offset() => tester
        .state<ScrollableState>(
          find.descendant(of: tree, matching: find.byType(Scrollable)).first,
        )
        .position
        .pixels;
    await tester.tap(find.byKey(const ValueKey('files-sidebar-entry-lib/')));
    await settleWorkspace(tester);
    await tester.drag(tree, const Offset(0, -900));
    await settleWorkspace(tester);
    final left = offset();
    expect(left, greaterThan(300));

    Future<void> again() async {
      await tester.tap(find.byKey(const ValueKey('files-sidebar-hide')));
      await settleWorkspace(tester);
      await tester.tap(_toggle);
      await settleWorkspace(tester);
    }

    await again();
    expect(offset(), left);
    final held = files.held = Completer<void>();
    await again();
    expect(offset(), 0);
    final press = await tester.startGesture(tester.getCenter(tree));
    await press.cancel();
    held.complete();
    await settleWorkspace(tester);
    expect(offset(), 0);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('the sidebar comes back with its folders open', (tester) async {
    final app = await launchWorkspace(tester);
    final files = _Files();
    await _openSession(tester, app, files);
    await tester.tap(find.byKey(const ValueKey('files-sidebar-entry-lib/')));
    await settleWorkspace(tester);
    // No composer here takes file mentions.
    await tester.tap(
      find.byKey(const ValueKey('files-sidebar-entry-menu-lib/main.dart')),
    );
    await settleWorkspace(tester);
    expect(find.byKey(const ValueKey('files-action-mention')), findsNothing);
    expect(
      find.byKey(const ValueKey('files-action-copy-path')),
      findsOneWidget,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settleWorkspace(tester);
    await tester.tap(find.byKey(const ValueKey('files-sidebar-hide')));
    await settleWorkspace(tester);
    await tester.tap(_toggle);
    await settleWorkspace(tester);
    expect(
      find.byKey(const ValueKey('files-sidebar-entry-lib/main.dart')),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a file an answer names still opens beside the sidebar', (
    tester,
  ) async {
    final app = await launchWorkspace(tester);
    final files = _Files();
    final ref = app.rig.sources.single.row('one').info.ref;
    await _openSession(
      tester,
      app,
      files,
      items: [
        AssistantText(
          meta: liveMeta(ref, 'a1'),
          text: 'See lib/main.dart here',
          complete: true,
        ),
      ],
    );
    expect(_sidebar, findsOneWidget);
    await tester.tap(find.byType(FilePathLink));
    await settleWorkspace(tester);
    expect(
      find.byKey(const ValueKey('files-pane-lib/main.dart')),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test('the width and the hidden state persist, defaults absent', () async {
    final backend = FakeMetadataBackend();
    final prefs = AppPreferencesController(
      store: V2MetadataStore(backend: backend),
    );
    await prefs.initialize();
    expect(prefs.filePaneWidth, isNull);
    expect(prefs.filePaneHidden, isFalse);

    prefs.setFilePaneWidth(9000);
    prefs.setFilePaneHidden(true);
    await prefs.flush();
    expect(
      backend.values['cw2.settings.filePaneWidth'],
      AppPreferencesController.filePaneMax,
    );
    expect(backend.values['cw2.settings.filePaneHidden'], isTrue);

    final reloaded = AppPreferencesController(
      store: V2MetadataStore(backend: backend),
    );
    await reloaded.initialize();
    expect(reloaded.filePaneWidth, AppPreferencesController.filePaneMax);
    expect(reloaded.filePaneHidden, isTrue);

    reloaded.setFilePaneWidth(AppPreferencesController.filePaneDefault);
    reloaded.setFilePaneHidden(false);
    await reloaded.flush();
    expect(backend.values.containsKey('cw2.settings.filePaneWidth'), isFalse);
    expect(backend.values.containsKey('cw2.settings.filePaneHidden'), isFalse);
    prefs.dispose();
    reloaded.dispose();
  });
}
