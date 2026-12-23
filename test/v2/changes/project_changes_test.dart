import 'dart:async';

import 'package:codewalk/features/changes/file_diff_view.dart';
import 'package:codewalk/features/changes/project_changes_page.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/sessions/session_project_changes.dart';
import 'package:codewalk/shared/sessions/session_project_files.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/gestures.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../files/files_fakes.dart' show useWindow;
import 'changes_fakes.dart';

const phone = Size(390, 800);
const desktop = Size(1280, 900);

/// The session an open screen belongs to.
class Owner extends ChangeNotifier {
  ProjectChanges? changes;
  bool left = false;
  void tell() => notifyListeners();
}

typedef Opened = List<(String, int?)>;

/// Opens Changes over [changes] and settles unless a read is held.
Future<Opened> openChanges(
  WidgetTester tester,
  ProjectChanges changes, {
  Size size = phone,
  Locale? locale,
  double textScale = 1,
  Owner? owner,
  bool opens = true,
}) async {
  useWindow(tester, size: size);
  final opened = <(String, int?)>[];
  await tester.pumpWidget(
    MaterialApp(
      locale: locale,
      localizationsDelegates: V2Localizations.localizationsDelegates,
      supportedLocales: V2Localizations.supportedLocales,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showProjectChanges(
              context,
              changes,
              owner: owner,
              current: owner == null ? null : () => owner.changes,
              left: owner == null ? null : () => owner.left,
              onOpenFile: opens
                  ? (context, path, line) => opened.add((path, line))
                  : null,
            ),
            child: const Text('open'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await settle(tester);
  return opened;
}

/// Settles without waiting for a progress that has no end.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Finder keyed(String key) => find.byKey(ValueKey(key));
Finder fileRow(String path) => keyed('changes-file-$path');

Future<void> tap(WidgetTester tester, String key) async {
  await tester.tap(keyed(key));
  await settle(tester);
}

final list = [
  change('lib/src/main.dart', patch: hunk(10, 2, heading: 'void main() {')),
  change(
    'gone.txt',
    patch: '@@ -1 +0,0 @@\n-bye\n',
    kind: FileChangeKind.deleted,
  ),
  change(
    'notes.md',
    patch: '@@ -0,0 +1 @@\n+hello\n',
    kind: FileChangeKind.added,
  ),
];

void main() {
  group('list and diff', () {
    testWidgets('a phone lists the files, then shows one in their place', (
      tester,
    ) async {
      final changes = ChangesFake()..uncommitted = list;
      await openChanges(tester, changes);
      // Opening costs the list alone.
      expect(changes.reads, [(ChangeScope.uncommitted, false)]);
      expect(find.text('3 files'), findsOneWidget);
      expect(find.text('\u2068feature\u2069'), findsOneWidget);
      expect(find.text('main.dart'), findsOneWidget);
      expect(find.textContaining('+2  lib/src/'), findsOneWidget);
      for (final letter in ['A', 'M', 'D']) {
        expect(find.text(letter), findsOneWidget);
      }

      await tester.tap(fileRow('lib/src/main.dart'));
      await settle(tester);
      expect(changes.reads.last, (ChangeScope.uncommitted, true));
      expect(fileRow('notes.md'), findsNothing);
      expect(keyed('changes-scope'), findsNothing);
      expect(find.text('Lines \u206810–13\u2069'), findsOneWidget);
      expect(find.text('void main() {'), findsOneWidget);
      expect(find.text('new 2'), findsOneWidget);
      expect(find.text('12 + '), findsOneWidget);
      expect(find.text('13   '), findsOneWidget);

      // Another file needs no other read.
      await tap(tester, 'changes-back');
      await tester.tap(fileRow('gone.txt'));
      await settle(tester);
      expect(find.text('bye'), findsOneWidget);
      expect(find.text('1 − '), findsOneWidget);
      expect(changes.reads, hasLength(2));
    });

    testWidgets('Esc and Back leave the diff, then the screen', (tester) async {
      final changes = ChangesFake()..uncommitted = list;
      await openChanges(tester, changes);
      for (final leave in <Future<Object?> Function()>[
        () => tester.sendKeyEvent(LogicalKeyboardKey.escape),
        () => tester.binding.handlePopRoute(),
      ]) {
        await tester.tap(fileRow('notes.md'));
        await settle(tester);
        await leave();
        await settle(tester);
        expect(fileRow('notes.md'), findsOneWidget);
      }
      await tester.binding.handlePopRoute();
      await settle(tester);
      expect(find.byType(ProjectChangesView), findsNothing);
      // The close button leaves from a diff at once.
      await openChanges(tester, changes);
      await tester.tap(fileRow('notes.md'));
      await settle(tester);
      await tap(tester, 'changes-close');
      expect(find.byType(ProjectChangesView), findsNothing);
    });

    testWidgets('a wide window shows both, and asks for a file first', (
      tester,
    ) async {
      final changes = ChangesFake()..uncommitted = list;
      await openChanges(tester, changes, size: desktop);
      expect(find.text('Select a file to see what changed'), findsOneWidget);
      expect(changes.reads, hasLength(1));
      await tester.tap(fileRow('notes.md'));
      await settle(tester);
      expect(find.text('hello'), findsOneWidget);
      expect(keyed('changes-back'), findsNothing);
      expect(tester.widget<ListTile>(fileRow('notes.md')).selected, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await settle(tester);
      expect(find.byType(ProjectChangesView), findsNothing);
    });

    testWidgets('Open in Files takes the path and the first changed line', (
      tester,
    ) async {
      final changes = ChangesFake()
        ..uncommitted = [
          ...list,
          change('../out.txt', patch: hunk(1, 1), inProject: false),
          change('inner/', folder: true, kind: FileChangeKind.added),
          change(
            'sub',
            patch:
                'diff --git a/sub b/sub\nindex 1..2 160000\n'
                '@@ -1 +1 @@\n-Subproject commit 1\n+Subproject commit 2\n',
          ),
        ];
      final opened = await openChanges(tester, changes, size: desktop);
      await tester.tap(fileRow('lib/src/main.dart'));
      await settle(tester);
      await tap(tester, 'changes-open-file');
      expect(opened, [('lib/src/main.dart', 11)]);
      for (final path in ['gone.txt', '../out.txt', 'inner/', 'sub']) {
        await tester.tap(fileRow(path));
        await settle(tester);
        expect(keyed('changes-open-file'), findsNothing, reason: path);
      }
    });

    testWidgets('a harness that reads no files offers no Open in Files', (
      tester,
    ) async {
      final changes = ChangesFake()..uncommitted = list;
      await openChanges(tester, changes, opens: false, size: desktop);
      await tester.tap(fileRow('notes.md'));
      await settle(tester);
      expect(keyed('changes-open-file'), findsNothing);
    });

    testWidgets('files without lines say why', (tester) async {
      const header = 'diff --git a/x b/x\n';
      final changes = ChangesFake()
        ..uncommitted = [
          change('big.txt', additions: 900000),
          change('folded', patch: null),
          change('pic.png', patch: '${header}Binary files a/x and b/x differ'),
          change(
            'empty',
            patch: '${header}new file mode 100644\n',
            kind: FileChangeKind.added,
          ),
          change('touched', patch: header),
          change('inner/', folder: true, kind: FileChangeKind.added),
          change('run.sh', patch: '${header}old mode 100644\nnew mode 100755'),
        ];
      await openChanges(tester, changes, size: desktop);
      for (final (path, text) in [
        (
          'big.txt',
          'The server left this file’s lines out because of their size',
        ),
        ('folded', 'No text changes to show'),
        ('pic.png', 'This file is binary; its contents are not compared'),
        ('empty', 'This file is empty'),
        ('touched', 'No text changes to show'),
        ('inner/', 'New folder. The files in it are not listed.'),
        ('run.sh', 'new mode 100755'),
      ]) {
        await tester.tap(fileRow(path));
        await settle(tester);
        expect(find.text(text), findsOneWidget, reason: path);
      }
    });

    testWidgets('a new folder is told without reading any diff', (
      tester,
    ) async {
      final changes = ChangesFake()
        ..uncommitted = [
          change('inner/', folder: true, kind: FileChangeKind.added),
          ...list,
        ];
      await openChanges(tester, changes);
      await tester.tap(fileRow('inner/'));
      await settle(tester);
      expect(find.text('inner'), findsOneWidget);
      expect(find.textContaining('New folder'), findsOneWidget);
      expect(changes.reads, hasLength(1));
    });
  });

  group('sections', () {
    testWidgets('a long one starts folded, unless it is alone', (tester) async {
      final changes = ChangesFake()
        ..uncommitted = [
          change('two', patch: hunk(10, 60) + hunk(200, 2, name: 'short')),
          change('one', patch: hunk(10, 60)),
        ];
      await openChanges(tester, changes);
      await tester.tap(fileRow('two'));
      await settle(tester);
      expect(find.text('new 1'), findsNothing);
      expect(find.text('+60'), findsOneWidget);
      expect(find.text('short 1'), findsOneWidget);
      await tap(tester, 'changes-section-10');
      expect(find.text('new 1'), findsOneWidget);
      await tap(tester, 'changes-section-10');
      expect(find.text('new 1'), findsNothing);
      await tap(tester, 'changes-section-200');
      expect(find.text('short 1'), findsNothing);

      // What the reader folded stays so when the file is opened again.
      await tap(tester, 'changes-back');
      await tester.tap(fileRow('one'));
      await settle(tester);
      expect(find.text('new 1'), findsOneWidget);
      await tap(tester, 'changes-back');
      await tester.tap(fileRow('two'));
      await settle(tester);
      expect(find.text('short 1'), findsNothing);
    });

    testWidgets('a screen reader hears what each row is', (tester) async {
      final semantics = tester.ensureSemantics();
      final changes = ChangesFake()..uncommitted = list;
      await openChanges(tester, changes, size: desktop);
      expect(find.bySemanticsLabel(RegExp('Deleted')), findsOneWidget);
      await tester.tap(fileRow('lib/src/main.dart'));
      await settle(tester);
      expect(
        find.bySemanticsLabel(RegExp(r'^Line 11 added\s+new 1$')),
        findsOneWidget,
      );
      expect(
        tester.getSemantics(keyed('changes-section-10')),
        isSemantics(isButton: true, hasExpandedState: true, isExpanded: true),
      );
      await tester.tap(fileRow('gone.txt'));
      await settle(tester);
      expect(
        find.bySemanticsLabel(RegExp(r'^Line 1 removed\s+bye$')),
        findsOneWidget,
      );
      semantics.dispose();
    });

    testWidgets('cut files, tabs, endings and reordering controls', (
      tester,
    ) async {
      final changes = ChangesFake()
        ..uncommitted = [
          change(
            'a',
            patch:
                '@@ -1,2 +1,4 @@\n-if\r\n-x\r\n+if\n+\ta\tb\n'
                '+say \u202Edlrow\n+${'z' * 3000}\n',
          ),
        ];
      await openChanges(tester, changes);
      await tester.tap(fileRow('a'));
      await settle(tester);
      expect(
        find.text('Only the beginning of this file is shown'),
        findsOneWidget,
      );
      expect(find.text('if\u240D'), findsOneWidget);
      expect(find.text('if'), findsOneWidget);
      expect(find.text('    a   b'), findsOneWidget);
      expect(find.text('say <U+202E>dlrow'), findsOneWidget);
      expect(find.text('z' * 2000), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('copied lines stay apart, blank ones too', (tester) async {
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String;
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      final changes = ChangesFake()
        ..uncommitted = [
          change('a', patch: '@@ -0,0 +1,4 @@\n+first\n+\n+third\n+last\n'),
        ];
      await openChanges(tester, changes, size: desktop);
      await tester.tap(fileRow('a'));
      await settle(tester);
      final drag = await tester.startGesture(
        tester.getTopLeft(find.text('first')) + const Offset(1, 4),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
      await drag.moveTo(
        tester.getBottomRight(find.text('third')) - const Offset(-2, 4),
      );
      await tester.pump();
      await drag.up();
      await tester.pump();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      expect(copied, 'first\n\nthird');
    });
  });

  group('refresh', () {
    testWidgets('reads the list alone, or the diffs for an open file', (
      tester,
    ) async {
      final changes = ChangesFake()..uncommitted = list;
      await openChanges(tester, changes);
      await tap(tester, 'changes-refresh');
      expect(changes.reads, [
        (ChangeScope.uncommitted, false),
        (ChangeScope.uncommitted, false),
      ]);
      await tester.tap(fileRow('notes.md'));
      await settle(tester);
      changes
        ..uncommitted = [change('notes.md', patch: '@@ -0,0 +1 @@\n+hi\n')]
        ..held = Completer();
      await tap(tester, 'changes-refresh');
      expect(changes.reads.last, (ChangeScope.uncommitted, true));
      // The earlier answer stays, under a bar.
      expect(find.text('hello'), findsOneWidget);
      expect(keyed('changes-reading'), findsOneWidget);
      changes.held!.complete();
      await settle(tester);
      expect(find.text('hi'), findsOneWidget);
      expect(keyed('changes-reading'), findsNothing);
      expect(changes.cancelled, isEmpty);
    });

    testWidgets('keeps the file, the sections and the place', (tester) async {
      String patch({required bool more}) =>
          (more ? hunk(2, 30, name: 'top') : '') +
          hunk(50, 60, name: 'big') +
          hunk(300, 20, name: more ? 'other' : 'mid') +
          hunk(500, 20, name: 'low');
      final changes = ChangesFake()
        ..uncommitted = [change('a', patch: patch(more: false)), ...list];
      await openChanges(tester, changes);
      await tester.tap(fileRow('a'));
      await settle(tester);
      // Opened by the reader, and folded by them.
      await tap(tester, 'changes-section-50');
      await tester.drag(find.byType(FileDiffView), const Offset(0, -500));
      await settle(tester);
      final place = tester.getTopLeft(find.text('big 40')).dy;

      changes.uncommitted = [change('a', patch: patch(more: true)), ...list];
      await tap(tester, 'changes-refresh');
      // 32 rows and a header came in above.
      expect(
        tester.getTopLeft(find.text('big 40')).dy,
        moreOrLessEquals(place, epsilon: 1),
      );
      expect(find.text('72 + ', skipOffstage: false), findsNothing);
      final list1 = tester.widget<Scrollable>(
        find
            .descendant(
              of: find.byType(FileDiffView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      list1.controller!.jumpTo(0);
      await settle(tester);
      expect(find.text('top 1'), findsOneWidget);
    });

    testWidgets('each file keeps its own place', (tester) async {
      final changes = ChangesFake()
        ..uncommitted = [
          change('a', patch: hunk(1, 60, name: 'one')),
          change('b', patch: hunk(1, 60, name: 'two')),
        ];
      await openChanges(tester, changes);
      Future<void> open(String path, String section) async {
        await tester.tap(fileRow(path));
        await settle(tester);
        if (find.textContaining(section).evaluate().isEmpty) {
          await tap(tester, 'changes-section-1');
        }
      }

      await open('a', 'one ');
      await tester.drag(find.byType(FileDiffView), const Offset(0, -500));
      await settle(tester);
      expect(find.text('one 1'), findsNothing);
      await tap(tester, 'changes-back');
      await open('b', 'two ');
      expect(find.text('two 1'), findsOneWidget);
      await tap(tester, 'changes-back');
      await open('a', 'one ');
      expect(find.text('one 1'), findsNothing);
    });

    testWidgets('a section that joined others stays open', (tester) async {
      final changes = ChangesFake()
        ..uncommitted = [change('a', patch: hunk(10, 60, name: 'big'))];
      await openChanges(tester, changes);
      await tester.tap(fileRow('a'));
      await settle(tester);
      // Alone it was open; now it is long and one of two.
      changes.uncommitted = [
        change(
          'a',
          patch:
              '@@ -8,4 +8,65 @@\n old 8\n+edit\n old 9\n old 10\n'
              '${[for (var i = 1; i <= 60; i++) '+big $i\n'].join()} old 11\n'
              '${hunk(100, 50, name: 'far')}',
        ),
      ];
      await tap(tester, 'changes-refresh');
      expect(find.text('big 1'), findsOneWidget);
      await tester.scrollUntilVisible(
        keyed('changes-section-100'),
        400,
        scrollable: find
            .descendant(
              of: find.byType(FileDiffView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(find.text('far 1'), findsNothing);
    });

    testWidgets('says when the open file has no changes left', (tester) async {
      final changes = ChangesFake()..uncommitted = list;
      await openChanges(tester, changes);
      await tester.tap(fileRow('notes.md'));
      await settle(tester);
      for (final left in [list.take(2).toList(), <FileChange>[]]) {
        changes.uncommitted = left;
        await tap(tester, 'changes-refresh');
        expect(find.text('This file has no changes any more'), findsOneWidget);
        expect(find.text('notes.md'), findsOneWidget);
      }
      await tap(tester, 'changes-back');
      expect(find.text('Nothing is waiting to be committed'), findsOneWidget);
    });

    testWidgets('one that fails keeps the earlier answer and says so', (
      tester,
    ) async {
      final changes = ChangesFake()..uncommitted = list;
      await openChanges(tester, changes);
      changes.answers[ChangeScope.uncommitted] = ProjectFileFailure.timeout;
      await tap(tester, 'changes-refresh');
      expect(keyed('changes-not-refreshed'), findsOneWidget);
      expect(fileRow('notes.md'), findsOneWidget);
      changes.uncommitted = list;
      await tap(tester, 'changes-refresh');
      expect(keyed('changes-not-refreshed'), findsNothing);
    });
  });

  group('diffs that cannot be read', () {
    testWidgets('leave the list, and are not asked for again by themselves', (
      tester,
    ) async {
      final changes = ChangesFake()
        ..uncommitted = list
        ..patchAnswer = ProjectFileFailure.tooLarge;
      final opened = await openChanges(tester, changes, size: desktop);
      await tester.tap(fileRow('notes.md'));
      await settle(tester);
      const text = 'These changes are too large to show here';
      expect(find.text(text), findsOneWidget);
      await tester.tap(fileRow('lib/src/main.dart'));
      await settle(tester);
      expect(find.text(text), findsOneWidget);
      expect(changes.reads, hasLength(2));
      // The file itself can still be opened, at no line.
      await tap(tester, 'changes-open-file');
      expect(opened, [('lib/src/main.dart', null)]);

      // Asked again, the list is brought up to date all the same.
      changes.uncommitted = [...list, change('later.txt', patch: hunk(1, 1))];
      await tap(tester, 'files-retry-file');
      expect(changes.reads.skip(2), [
        (ChangeScope.uncommitted, true),
        (ChangeScope.uncommitted, false),
      ]);
      expect(fileRow('later.txt'), findsOneWidget);
      expect(find.text(text), findsOneWidget);
      changes.patchAnswer = null;
      await tap(tester, 'files-retry-file');
      expect(find.text('new 2'), findsOneWidget);
    });

    testWidgets('for any reason leave the list to be brought up to date', (
      tester,
    ) async {
      final changes = ChangesFake()
        ..uncommitted = list
        ..patchAnswer = ProjectFileFailure.timeout;
      await openChanges(tester, changes, size: desktop);
      await tester.tap(fileRow('notes.md'));
      await settle(tester);
      changes.uncommitted = [...list, change('later.txt', patch: hunk(1, 1))];
      await tap(tester, 'changes-refresh');
      expect(fileRow('later.txt'), findsOneWidget);
      expect(keyed('changes-not-refreshed'), findsNothing);
      changes.answers[ChangeScope.uncommitted] = ProjectFileFailure.timeout;
      await tap(tester, 'changes-refresh');
      expect(fileRow('later.txt'), findsOneWidget);
      expect(keyed('changes-not-refreshed'), findsOneWidget);
    });

    testWidgets('any other failure offers Retry in place', (tester) async {
      final changes = ChangesFake()
        ..uncommitted = list
        ..patchAnswer = ProjectFileFailure.unavailable;
      await openChanges(tester, changes);
      await tester.tap(fileRow('notes.md'));
      await settle(tester);
      expect(find.text('The changes could not be read'), findsOneWidget);
      expect(keyed('changes-not-refreshed'), findsNothing);
      changes.patchAnswer = null;
      await tap(tester, 'files-retry-file');
      expect(find.text('hello'), findsOneWidget);
    });

    testWidgets('a file opened while they are read waits for the same read', (
      tester,
    ) async {
      final changes = ChangesFake()..uncommitted = list;
      await openChanges(tester, changes, size: desktop);
      changes.held = Completer();
      await tester.tap(fileRow('notes.md'));
      await settle(tester);
      await tester.tap(fileRow('gone.txt'));
      await settle(tester);
      expect(changes.reads, hasLength(2));
      expect(changes.cancelled, isEmpty);
      changes.held!.complete();
      await settle(tester);
      expect(find.text('bye'), findsOneWidget);
    });
  });

  group('scopes', () {
    testWidgets('each is read once, and a switch drops the read in flight', (
      tester,
    ) async {
      final changes = ChangesFake()
        ..uncommitted = list
        ..answers[ChangeScope.branch] = ChangeSet(
          files: [change('b.txt', patch: hunk(1, 1))],
          branch: 'feature',
          base: 'main',
        )
        ..held = Completer();
      await openChanges(tester, changes);
      await tester.tap(find.text('Branch'));
      await settle(tester);
      expect(changes.cancelled, [(ChangeScope.uncommitted, false)]);
      changes.held!.complete();
      await settle(tester);
      expect(fileRow('b.txt'), findsOneWidget);
      expect(
        find.text('\u2068feature\u2069 · Compared with \u2068main\u2069'),
        findsOneWidget,
      );
      // Its diffs came with it.
      await tester.tap(fileRow('b.txt'));
      await settle(tester);
      expect(find.text('new 1'), findsOneWidget);
      await tap(tester, 'changes-back');
      await tester.tap(find.text('Uncommitted'));
      await settle(tester);
      expect(fileRow('notes.md'), findsOneWidget);
      await tester.tap(find.text('Branch'));
      await settle(tester);
      expect(fileRow('b.txt'), findsOneWidget);
      expect(changes.reads, [
        (ChangeScope.uncommitted, false),
        (ChangeScope.branch, false),
        (ChangeScope.uncommitted, false),
      ]);
    });

    testWidgets('going back to a dropped diff read starts it again', (
      tester,
    ) async {
      final changes = ChangesFake()..uncommitted = list;
      await openChanges(tester, changes, size: desktop);
      changes.held = Completer();
      await tester.tap(fileRow('notes.md'));
      await settle(tester);
      await tester.tap(find.text('Branch'));
      await settle(tester);
      expect(changes.cancelled, [(ChangeScope.uncommitted, true)]);
      changes.held!.complete();
      await tester.tap(find.text('Uncommitted'));
      await settle(tester);
      expect(find.text('hello'), findsOneWidget);
    });

    testWidgets('each says when there is nothing to show', (tester) async {
      final changes = ChangesFake();
      await openChanges(tester, changes);
      expect(find.text('Nothing is waiting to be committed'), findsOneWidget);
      await tester.tap(find.text('Branch'));
      await settle(tester);
      expect(find.text('This branch changed nothing'), findsOneWidget);
      changes.answers[ChangeScope.branch] = ChangeSet(
        branch: 'work',
        gap: ChangesGap.noBase,
      );
      await tap(tester, 'changes-refresh');
      expect(
        find.textContaining('could not be compared with a base branch'),
        findsOneWidget,
      );
      expect(keyed('files-retry-file'), findsOneWidget);
      await tester.tap(find.text('Uncommitted'));
      changes.answers[ChangeScope.uncommitted] = ChangeSet(
        gap: ChangesGap.noVersionControl,
      );
      await tap(tester, 'changes-refresh');
      expect(
        find.textContaining('No version control was found'),
        findsOneWidget,
      );
    });

    testWidgets('a first read that fails offers Retry', (tester) async {
      final changes = ChangesFake()..held = Completer();
      changes.answers[ChangeScope.uncommitted] = ProjectFileFailure.stale;
      changes.answers[ChangeScope.branch] = ProjectFileFailure.tooLarge;
      await openChanges(tester, changes);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      changes.held!.complete();
      await settle(tester);
      expect(find.text('The changes could not be read'), findsOneWidget);
      await tester.tap(find.text('Branch'));
      await settle(tester);
      expect(
        find.text('These changes are too large to show here'),
        findsOneWidget,
      );
      await tester.tap(find.text('Uncommitted'));
      await settle(tester);
      changes.uncommitted = list;
      await tap(tester, 'files-retry-file');
      expect(fileRow('notes.md'), findsOneWidget);
    });
  });

  group('the session', () {
    testWidgets('that moved to another project ends the screen', (
      tester,
    ) async {
      final changes = ChangesFake()..uncommitted = list;
      final owner = Owner()..changes = changes;
      addTearDown(owner.dispose);
      await openChanges(tester, changes, owner: owner);
      // A reconnect gives none for a while.
      owner
        ..changes = null
        ..tell();
      await settle(tester);
      expect(fileRow('notes.md'), findsOneWidget);
      changes.held = Completer();
      await tap(tester, 'changes-refresh');
      owner
        ..changes = ChangesFake(root: '/other')
        ..tell();
      await settle(tester);
      expect(
        find.text('This conversation moved; open Changes again'),
        findsOneWidget,
      );
      expect(changes.cancelled, hasLength(1));
      expect(keyed('changes-refresh'), findsNothing);
      expect(keyed('changes-scope'), findsNothing);
      owner.tell();
      await tester.binding.handlePopRoute();
      await settle(tester);
      expect(find.byType(ProjectChangesView), findsNothing);
    });

    testWidgets('left for another place closes the screen and its read', (
      tester,
    ) async {
      final changes = ChangesFake()..held = Completer();
      final owner = Owner()..changes = changes;
      addTearDown(owner.dispose);
      await openChanges(tester, changes, owner: owner);
      owner
        ..left = true
        ..tell()
        ..tell();
      await settle(tester);
      expect(find.byType(ProjectChangesView), findsNothing);
      expect(changes.cancelled, hasLength(1));
      expect(find.text('open'), findsOneWidget);
    });
  });

  group('layouts', () {
    final wild = [
      change(
        'packages/a_very_long_folder_name/another_long_name/some_file_name.dart',
        patch:
            '@@ -1234567,2 +1234567,3 @@ class SomeVeryLongClassName extends X\n'
            '+\tlocal ${'y' * 1900}\n ${'word ' * 300}\n end\n',
        additions: 123456,
        deletions: 98765,
      ),
    ];
    for (final (name, size, scale, locale) in [
      ('a narrow phone with large text', const Size(320, 640), 2.0, null),
      ('a tablet', const Size(740, 700), 1.0, null),
      ('Arabic', phone, 1.0, const Locale('ar')),
      ('Arabic, wide', desktop, 1.0, const Locale('ar')),
      ('German, large text', const Size(320, 640), 2.0, const Locale('de')),
    ]) {
      testWidgets('fits $name', (tester) async {
        final changes = ChangesFake()
          ..uncommitted = wild
          ..answers[ChangeScope.branch] = ChangeSet(
            files: wild,
            branch: 'feature/with-a-very-long-branch-name-that-goes-on',
            base: 'release/another-very-long-branch-name-to-compare',
          );
        await openChanges(
          tester,
          changes,
          size: size,
          textScale: scale,
          locale: locale,
        );
        final l = V2Localizations.of(
          tester.element(find.byType(ProjectChangesView)),
        );
        await tester.tap(find.text(l.changesBranch));
        await settle(tester);
        expect(tester.takeException(), isNull);
        await tester.tap(find.byType(ListTile));
        await settle(tester);
        expect(tester.takeException(), isNull);
        // Code reads from the left in every language: number, sign, text.
        final number = tester.getTopLeft(find.text('1234567 + '));
        final text = tester.getTopLeft(find.textContaining('    local'));
        expect(number.dx, lessThan(text.dx));
        expect(number.dy, text.dy);
      });
    }
  });

  test('tabs go to the next column', () {
    expect(diffText('\ta'), '    a');
    expect(diffText('ab\tc'), 'ab  c');
    expect(diffText('abcd\te'), 'abcd    e');
    expect(diffText('\t\t'), ' ' * 8);
    expect(diffText('\u2066x\u2069'), '<U+2066>x<U+2069>');
  });
}
