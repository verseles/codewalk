import 'dart:async';
import 'dart:convert';

import 'package:codewalk/features/files/project_file_editor_controller.dart';
import 'package:codewalk/features/files/project_file_text.dart';
import 'package:codewalk/features/files/project_files_page.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations_en.dart';
import 'package:codewalk/shared/sessions/session_project_files.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/gestures.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

class _ImmediateRead<T> implements ProjectFileRead<T> {
  _ImmediateRead(this.result);
  @override
  final Future<T> result;
  @override
  void cancel() {}
}

class _FakeProjectFiles implements ProjectFiles {
  @override
  String get root => '/repo';
  @override
  bool canFind = true;

  final folders = <String?, List<(String, FileKind)>>{};
  final contents = <String, Uint8List>{};
  final readErrors = <String, ProjectFileFailure>{};

  @override
  ProjectFileRead<List<FileEntry>> list({String? path}) {
    final rows = folders[path] ?? const [];
    return _ImmediateRead(
      Future.value([
        for (final (p, kind) in rows)
          FileEntry(
            ref: FileRef(project: ProjectRef(const HostId('a'), root), path: p),
            kind: OpenValue.known(kind),
          ),
      ]),
    );
  }

  @override
  ProjectFileRead<List<FileEntry>> find(String query) =>
      _ImmediateRead(Future.value(const []));

  @override
  ProjectFileRead<ProjectFileBytes> read(String path, {required int maxBytes}) {
    final err = readErrors[path];
    if (err != null) {
      return _ImmediateRead(Future.error(ProjectFileException(err)));
    }
    final bytes = contents[path];
    if (bytes == null) {
      return _ImmediateRead(
        Future.error(const ProjectFileException(ProjectFileFailure.notFound)),
      );
    }
    if (bytes.length > maxBytes) {
      return _ImmediateRead(
        Future.error(const ProjectFileException(ProjectFileFailure.tooLarge)),
      );
    }
    return _ImmediateRead(Future.value(ProjectFileBytes(bytes: bytes)));
  }
}

class _WriteCall {
  _WriteCall({
    required this.path,
    required this.bytes,
    required this.expectedBaseline,
    required this.forceOverwrite,
    required this.completer,
  });
  final String path;
  final Uint8List bytes;
  final Uint8List? expectedBaseline;
  final bool forceOverwrite;
  final Completer<ProjectFileWriteReceipt> completer;
}

class _FakeWriteOp implements ProjectFileWriteOperation {
  _FakeWriteOp(this.result);
  @override
  final Future<ProjectFileWriteReceipt> result;
  bool cancelled = false;
  @override
  void cancel() => cancelled = true;
}

class _FakeWriter implements ProjectFileWriter {
  _FakeWriter({this.autoComplete = true});
  @override
  String get root => '/repo';
  bool autoComplete;
  ProjectFileWriteFailure? nextFailure;
  bool nextReconciled = false;
  final calls = <_WriteCall>[];

  @override
  ProjectFileWriteOperation write(
    String path, {
    required Uint8List bytes,
    Uint8List? expectedBaseline,
    bool forceOverwrite = false,
  }) {
    final completer = Completer<ProjectFileWriteReceipt>();
    calls.add(
      _WriteCall(
        path: path,
        bytes: Uint8List.fromList(bytes),
        expectedBaseline: expectedBaseline == null
            ? null
            : Uint8List.fromList(expectedBaseline),
        forceOverwrite: forceOverwrite,
        completer: completer,
      ),
    );
    if (autoComplete) {
      final fail = nextFailure;
      nextFailure = null;
      if (fail != null) {
        completer.completeError(ProjectFileWriteException(fail));
      } else {
        completer.complete(
          ProjectFileWriteReceipt(reconciled: nextReconciled, bytes: bytes),
        );
      }
    }
    return _FakeWriteOp(completer.future);
  }
}

Widget _host(Widget child) => MaterialApp(
  localizationsDelegates: V2Localizations.localizationsDelegates,
  supportedLocales: V2Localizations.supportedLocales,
  home: Scaffold(body: child),
);

void main() {
  group('ProjectFileText editing model', () {
    test(
      'detects and round-trips LF, CRLF, CR, mixed-to-first, and UTF-8 BOM',
      () {
        final crlfBytes = Uint8List.fromList(utf8.encode('a\r\nb\r\n'));
        final crlf = ProjectFileText.decode('a.txt', crlfBytes);
        expect(crlf.lineEnding, ProjectFileLineEnding.crlf);
        expect(crlf.editableText, 'a\nb\n');
        expect(crlf.isEditableCandidate, isTrue);
        expect(
          encodeProjectFileBytes(
            crlf.editableText,
            lineEnding: crlf.lineEnding,
            hasBom: crlf.hasBom,
          ),
          crlfBytes,
        );

        final crBytes = Uint8List.fromList(utf8.encode('x\ry'));
        final cr = ProjectFileText.decode('b.txt', crBytes);
        expect(cr.lineEnding, ProjectFileLineEnding.cr);
        expect(
          encodeProjectFileBytes(cr.editableText, lineEnding: cr.lineEnding),
          crBytes,
        );

        final bomBytes = Uint8List.fromList([
          0xef,
          0xbb,
          0xbf,
          ...utf8.encode('ok\n'),
        ]);
        final bom = ProjectFileText.decode('c.jsonc', bomBytes);
        expect(bom.hasBom, isTrue);
        expect(bom.language, 'json');
        expect(
          encodeProjectFileBytes(
            bom.editableText,
            lineEnding: bom.lineEnding,
            hasBom: bom.hasBom,
          ),
          bomBytes,
        );

        expect(projectFileLanguage('tsconfig.JSONC'), 'json');
        expect(
          detectProjectFileLineEnding('first\r\nsecond\nthird'),
          ProjectFileLineEnding.crlf,
        );
      },
    );

    test(
      'enforces 64 KiB editable boundary while keeping <=256 KiB readable',
      () {
        final atCap = Uint8List.fromList(
          List.filled(ProjectFileText.maxEditableBytes, 0x61),
        );
        final overCap = Uint8List.fromList(
          List.filled(ProjectFileText.maxEditableBytes + 1, 0x61),
        );
        final decodedAt = ProjectFileText.decode('a.txt', atCap);
        final decodedOver = ProjectFileText.decode('b.txt', overCap);
        // Complete UTF-8 files <=64 KiB are editable even when exceeding viewer
        // line-length or line-count caps.
        expect(decodedAt.truncated, isTrue);
        expect(decodedAt.isEditableCandidate, isTrue);
        expect(decodedAt.editableText.length, ProjectFileText.maxEditableBytes);
        expect(decodedOver.isEditableCandidate, isFalse);

        final manyLines = List.generate(2005, (i) => '$i\n').join();
        final manyBytes = Uint8List.fromList(utf8.encode(manyLines));
        expect(manyBytes.length, lessThan(ProjectFileText.maxEditableBytes));
        final decodedMany = ProjectFileText.decode('many.txt', manyBytes);
        expect(decodedMany.truncated, isTrue);
        expect(decodedMany.isEditableCandidate, isTrue);
        expect(decodedMany.editableText, manyLines);

        // Multi-line file exactly 64 KiB is editable.
        final lines = List.generate(1024, (_) => '${'a' * 63}\n').join();
        final exact = Uint8List.fromList(utf8.encode(lines));
        expect(exact.length, ProjectFileText.maxEditableBytes);
        expect(
          ProjectFileText.decode('fit.txt', exact).isEditableCandidate,
          isTrue,
        );

        final overMulti = Uint8List.fromList([...exact, 0x61]);
        final decodedOverMulti = ProjectFileText.decode('over.txt', overMulti);
        expect(decodedOverMulti.kind, ProjectFileTextKind.text);
        expect(decodedOverMulti.isEditableCandidate, isFalse);
      },
    );

    test('empty file (and BOM-only empty file) is an editable candidate', () {
      final empty = ProjectFileText.decode('empty.dart', Uint8List(0));
      expect(empty.kind, ProjectFileTextKind.empty);
      expect(empty.isEditableCandidate, isTrue);
      expect(empty.language, 'dart');

      final bomOnly = ProjectFileText.decode(
        'bom.txt',
        Uint8List.fromList([0xef, 0xbb, 0xbf]),
      );
      expect(bomOnly.kind, ProjectFileTextKind.empty);
      expect(bomOnly.hasBom, isTrue);
      expect(bomOnly.isEditableCandidate, isTrue);
    });
  });

  group('ProjectFileEditorController', () {
    test(
      'serializes saves, preserves dirty on mid-save edit, and handles conflict/reconcile',
      () async {
        final files = _FakeProjectFiles()
          ..contents['a.dart'] = Uint8List.fromList(utf8.encode('v1\n'));
        final writer = _FakeWriter(autoComplete: false);
        final controller = ProjectFileEditorController(
          files: files,
          writer: writer,
          writesEnabled: true,
        );
        addTearDown(controller.dispose);

        controller.open('a.dart');
        await Future<void>.delayed(Duration.zero);
        expect(controller.activeTab?.draftText, 'v1\n');
        expect(controller.activeTab?.isDirty, isFalse);

        controller.updateDraft('a.dart', 'v2\n');
        expect(controller.activeTab?.isDirty, isTrue);

        final firstSave = controller.save('a.dart');
        // Overlapping save is ignored while in flight.
        expect(await controller.save('a.dart'), isFalse);
        expect(writer.calls, hasLength(1));

        // Edit while first save is in flight keeps dirty and reports false so
        // close flows never drop the newer draft; flushTab writes the update.
        controller.updateDraft('a.dart', 'v3\n');
        writer.calls.single.completer.complete(
          ProjectFileWriteReceipt(
            reconciled: false,
            bytes: writer.calls.single.bytes,
          ),
        );
        expect(await firstSave, isFalse);
        expect(controller.activeTab?.isDirty, isTrue);
        expect(controller.activeTab?.savedText, 'v2\n');

        // Conflict keeps draft dirty; forceOverwrite succeeds.
        writer.autoComplete = true;
        writer.nextFailure = ProjectFileWriteFailure.conflict;
        expect(await controller.save('a.dart'), isFalse);
        expect(
          controller.activeTab?.saveFailure,
          ProjectFileWriteFailure.conflict,
        );
        expect(controller.activeTab?.isDirty, isTrue);

        expect(await controller.save('a.dart', forceOverwrite: true), isTrue);
        expect(controller.activeTab?.isDirty, isFalse);
        expect(writer.calls.last.forceOverwrite, isTrue);
      },
    );

    test('insertProjectFileSnippetIntoDraft inserts cleanly at caret', () {
      final draft = TextEditingController(text: 'Hello');
      addTearDown(draft.dispose);
      draft.selection = const TextSelection.collapsed(offset: 5);
      insertProjectFileSnippetIntoDraft(draft, 'a.dart:1\n```dart\nx\n```');
      expect(draft.text, 'Hello\na.dart:1\n```dart\nx\n```');
    });
  });

  group('ProjectFilesView editor widget', () {
    testWidgets(
      'edits empty & text files, tabs, Ctrl+S (no repeats), Undo/Redo, Add to chat',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        final files = _FakeProjectFiles()
          ..folders[null] = [
            ('empty.dart', FileKind.file),
            ('main.dart', FileKind.file),
          ]
          ..contents['empty.dart'] = Uint8List(0)
          ..contents['main.dart'] = Uint8List.fromList(
            utf8.encode('line1\nline2\n'),
          );
        final writer = _FakeWriter();
        final snippets = <String>[];
        var held = false;

        await tester.pumpWidget(
          _host(
            ProjectFilesView(
              files: files,
              writer: writer,
              writesEnabled: true,
              onAddToChat: (snippet) {
                if (held) return false;
                snippets.add(snippet);
                return true;
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Empty file opens as blank editable draft when writes are on.
        await tester.tap(find.byKey(const ValueKey('files-entry-empty.dart')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('files-editor-field')),
          findsOneWidget,
        );
        await tester.enterText(
          find.byKey(const ValueKey('files-editor-field')),
          'void main() {}\n',
        );
        await tester.pump();
        expect(find.text('empty.dart *'), findsOneWidget);

        // Ctrl+S saves once; key repeat does not save a second time.
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.keyS);
        await tester.sendKeyRepeatEvent(LogicalKeyboardKey.keyS);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.keyS);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();
        expect(writer.calls, hasLength(1));
        expect(utf8.decode(writer.calls.single.bytes), 'void main() {}\n');
        expect(find.text('empty.dart *'), findsNothing);
        // Dismiss the "File saved" snackbar before tapping bottom bar controls.
        await tester.pump(const Duration(seconds: 5));
        await tester.pumpAndSettle();

        // Open second file in a second tab, tap gutter line 2, Add to chat.
        await tester.tap(find.byKey(const ValueKey('files-entry-main.dart')));
        await tester.pumpAndSettle();
        // The cursor's line has a faint band behind it (#630).
        final field = find.byKey(const ValueKey('files-editor-field'));
        final controller = tester.widget<TextField>(field).controller!;
        final band = find.byKey(const ValueKey('files-current-line'));
        controller.selection = const TextSelection.collapsed(offset: 8);
        await tester.pump();
        final lineTwo = tester.getTopLeft(band).dy;
        controller.selection = const TextSelection.collapsed(offset: 0);
        await tester.pump();
        final lineOne = tester.getTopLeft(band).dy;
        expect(lineTwo, greaterThan(lineOne));
        // The band paints after the field, whose themed fill would hide it.
        final stack = tester.widget<Stack>(
          find.ancestor(of: field, matching: find.byType(Stack)).first,
        );
        expect(stack.children.first, isA<TextField>());
        expect(
          tester.getSize(band).height,
          tester
              .getSize(find.byKey(const ValueKey('files-gutter-line-1')))
              .height,
        );
        expect(
          find.byKey(const ValueKey('files-tab-empty.dart')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('files-tab-main.dart')),
          findsOneWidget,
        );
        final number = find.byKey(const ValueKey('files-gutter-line-2'));
        await tester.tap(number);
        await tester.pump();
        // The number of a selected line reads on the selection's fill (#705).
        expect(
          tester
              .widget<Text>(
                find.descendant(of: number, matching: find.byType(Text)),
              )
              .style!
              .color,
          Theme.of(tester.element(number)).colorScheme.onPrimaryContainer,
        );
        await tester.tap(find.byKey(const ValueKey('files-add-to-chat')));
        await tester.pump();
        expect(snippets, ['main.dart:2\n```dart\nline2\n```']);
        // The message box is held by a send.
        held = true;
        await tester.tap(find.byKey(const ValueKey('files-add-to-chat')));
        await tester.pump();
        expect(snippets, hasLength(1));
        expect(find.text(V2LocalizationsEn().goalUnavailable), findsOneWidget);

        // Close both tabs -> editor bar disappears cleanly.
        await tester.tap(
          find.byKey(const ValueKey('files-tab-close-main.dart')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('files-tab-close-empty.dart')),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('files-viewer')), findsNothing);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.linux),
    );

    testWidgets(
      'autosave off prompts on dirty close; conflict offers Reload & Save anyway',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        final files = _FakeProjectFiles()
          ..folders[null] = [('a.txt', FileKind.file)]
          ..contents['a.txt'] = Uint8List.fromList(utf8.encode('base\n'));
        final writer = _FakeWriter()
          ..nextFailure = ProjectFileWriteFailure.conflict;

        await tester.pumpWidget(
          _host(
            ProjectFilesView(
              files: files,
              writer: writer,
              writesEnabled: true,
              initialFile: 'a.txt',
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const ValueKey('files-editor-field')),
          'edited\n',
        );
        await tester.pump();

        // Save hits conflict -> banner offers Reload and Save anyway.
        await tester.tap(find.byKey(const ValueKey('files-save')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('files-save-error-banner')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('files-conflict-overwrite')),
          findsOneWidget,
        );

        // Closing dirty tab while autosave is off opens Unsaved changes dialog.
        await tester.tap(find.byKey(const ValueKey('files-tab-close-a.txt')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('files-unsaved-dialog')),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const ValueKey('files-unsaved-cancel')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('files-tab-a.txt')), findsOneWidget);

        // Save anyway resolves conflict and clears dirty.
        await tester.tap(
          find.byKey(const ValueKey('files-conflict-overwrite')),
        );
        await tester.pumpAndSettle();
        expect(writer.calls, hasLength(2));
        expect(writer.calls.last.forceOverwrite, isTrue);
        expect(find.text('a.txt *'), findsNothing);
      },
    );

    testWidgets(
      'autosave debounce saves 30s after edit and cancels when toggled off',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        final files = _FakeProjectFiles()
          ..contents['a.txt'] = Uint8List.fromList(utf8.encode('start\n'));
        final writer = _FakeWriter();

        await tester.pumpWidget(
          _host(
            ProjectFilesView(
              files: files,
              writer: writer,
              writesEnabled: true,
              initialFile: 'a.txt',
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Turn autosave ON.
        await tester.tap(find.byKey(const ValueKey('files-autosave-toggle')));
        await tester.pump();

        await tester.enterText(
          find.byKey(const ValueKey('files-editor-field')),
          'auto\n',
        );
        await tester.pump(const Duration(seconds: 29));
        expect(writer.calls, isEmpty);
        await tester.pump(const Duration(seconds: 2));
        await tester.pumpAndSettle();
        expect(writer.calls, hasLength(1));
        expect(utf8.decode(writer.calls.single.bytes), 'auto\n');

        // Edit again, turn autosave OFF before 30s -> no save fires.
        await tester.enterText(
          find.byKey(const ValueKey('files-editor-field')),
          'manual\n',
        );
        await tester.pump(const Duration(seconds: 10));
        await tester.tap(find.byKey(const ValueKey('files-autosave-toggle')));
        await tester.pump(const Duration(seconds: 35));
        expect(writer.calls, hasLength(1));
      },
    );

    testWidgets(
      'read-only banner shows when writesEnabled is false; desktop menu gates Cut/Paste & Escape keeps selection',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        final files = _FakeProjectFiles()
          ..contents['note.txt'] = Uint8List.fromList(
            utf8.encode('hello world'),
          );
        final writer = _FakeWriter();
        final l = V2LocalizationsEn();

        await tester.pumpWidget(
          _host(
            ProjectFilesView(
              files: files,
              writer: writer,
              writesEnabled: false,
              initialFile: 'note.txt',
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text(l.filesReadOnlyWritesOff), findsOneWidget);

        // Right-click opens desktop context menu; Select all refreshes menu, Cut/Paste stay disabled.
        final fieldCenter = tester.getCenter(
          find.byKey(const ValueKey('files-editor-field')),
        );
        final gesture = await tester.startGesture(
          fieldCenter,
          kind: PointerDeviceKind.mouse,
          buttons: kSecondaryMouseButton,
        );
        await gesture.up();
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('files-desktop-context-menu')),
          findsOneWidget,
        );

        await tester.tap(find.byKey(const ValueKey('files-menu-select-all')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('files-desktop-context-menu')),
          findsOneWidget,
        );
        final field = tester.widget<TextField>(
          find.byKey(const ValueKey('files-editor-field')),
        );
        expect(
          field.controller!.selection.textInside(field.controller!.text),
          'hello world',
        );

        // Escape dismisses ONLY the menu without clearing selection.
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('files-desktop-context-menu')),
          findsNothing,
        );
        expect(
          field.controller!.selection.textInside(field.controller!.text),
          'hello world',
        );
      },
      variant: TargetPlatformVariant.only(TargetPlatform.linux),
    );

    testWidgets(
      'oversized file is read-only; oversized draft, untrusted/stale errors, lifecycle flush, discard/save on close, desktop Copy/Cut/Paste',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        String? clipboardText;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, (call) async {
              if (call.method == 'Clipboard.setData') {
                clipboardText = (call.arguments as Map)['text'] as String?;
                return null;
              }
              if (call.method == 'Clipboard.getData') {
                return <String, dynamic>{'text': clipboardText};
              }
              return null;
            });
        addTearDown(
          () => TestDefaultBinaryMessengerBinding
              .instance
              .defaultBinaryMessenger
              .setMockMethodCallHandler(SystemChannels.platform, null),
        );

        final bigText = List.generate(1100, (i) => '${'x' * 63}\n').join();
        final files = _FakeProjectFiles()
          ..folders[null] = [
            ('big.txt', FileKind.file),
            ('edit.dart', FileKind.file),
          ]
          ..contents['big.txt'] = Uint8List.fromList(utf8.encode(bigText))
          ..contents['edit.dart'] = Uint8List.fromList(
            utf8.encode(
              List.generate(30, (i) => 'int line$i = $i;').join('\n'),
            ),
          );
        final writer = _FakeWriter();
        final l = V2LocalizationsEn();

        await tester.pumpWidget(
          _host(
            ProjectFilesView(
              files: files,
              writer: writer,
              writesEnabled: true,
              initialFile: 'big.txt',
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text(l.filesReadOnlyTooLarge), findsOneWidget);

        // Open writable file with initial line jump, test desktop Copy/Cut/Paste.
        await tester.tap(find.byKey(const ValueKey('files-entry-edit.dart')));
        await tester.pumpAndSettle();

        final fieldCenter = tester.getCenter(
          find.byKey(const ValueKey('files-editor-field')),
        );
        final g1 = await tester.startGesture(
          fieldCenter,
          kind: PointerDeviceKind.mouse,
          buttons: kSecondaryMouseButton,
        );
        await g1.up();
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('files-menu-select-all')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('files-menu-copy')));
        await tester.pumpAndSettle();
        expect(clipboardText, contains('int line0 = 0;'));

        // Cut and Paste back via right-click menu.
        final g2 = await tester.startGesture(
          fieldCenter,
          kind: PointerDeviceKind.mouse,
          buttons: kSecondaryMouseButton,
        );
        await g2.up();
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('files-menu-select-all')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('files-menu-cut')));
        await tester.pumpAndSettle();
        expect(find.text('edit.dart *'), findsOneWidget);

        final g3 = await tester.startGesture(
          fieldCenter,
          kind: PointerDeviceKind.mouse,
          buttons: kSecondaryMouseButton,
        );
        await g3.up();
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('files-menu-paste')));
        await tester.pumpAndSettle();

        // Untrusted failure keeps dirty and offers Reload (never Retry).
        await tester.enterText(
          find.byKey(const ValueKey('files-editor-field')),
          'changed\n',
        );
        await tester.pump();
        writer.nextFailure = ProjectFileWriteFailure.untrusted;
        await tester.tap(find.byKey(const ValueKey('files-save')));
        await tester.pumpAndSettle();
        expect(find.text(l.filesSaveUntrusted), findsWidgets);
        expect(find.byKey(const ValueKey('files-retry-save')), findsNothing);
        expect(
          find.byKey(const ValueKey('files-untrusted-reload')),
          findsOneWidget,
        );
        expect(find.text('edit.dart *'), findsOneWidget);

        // Dismiss the untrusted snackbar before tapping Save at the bottom bar.
        ScaffoldMessenger.of(
          tester.element(find.byKey(const ValueKey('files-viewer'))),
        ).clearSnackBars();
        await tester.pumpAndSettle();

        // Unavailable failure offers Retry; retrying into stale offers Reload.
        writer.nextFailure = ProjectFileWriteFailure.unavailable;
        await tester.tap(find.byKey(const ValueKey('files-save')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('files-retry-save')), findsOneWidget);

        writer.nextFailure = ProjectFileWriteFailure.stale;
        await tester.tap(find.byKey(const ValueKey('files-retry-save')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('files-stale-reload')),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const ValueKey('files-stale-reload')));
        await tester.pumpAndSettle();
        expect(find.text('edit.dart *'), findsNothing);

        // Oversized draft shows filesDraftTooLarge banner and disables Save.
        await tester.enterText(
          find.byKey(const ValueKey('files-editor-field')),
          bigText,
        );
        await tester.pump();
        expect(
          find.byKey(const ValueKey('files-draft-too-large-banner')),
          findsOneWidget,
        );
        expect(
          tester
              .widget<FilledButton>(find.byKey(const ValueKey('files-save')))
              .onPressed,
          isNull,
        );

        // Discard closes dirty tab cleanly.
        await tester.tap(
          find.byKey(const ValueKey('files-tab-close-edit.dart')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('files-unsaved-discard')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('files-tab-edit.dart')), findsNothing);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.linux),
    );

    for (final scale in [1.0, 1.6]) {
      testWidgets('a link to a line opens it in the middle, text x$scale', (
        tester,
      ) async {
        tester.view.physicalSize = const Size(400, 800);
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final files = _FakeProjectFiles()
          ..contents['long.txt'] = Uint8List.fromList(
            utf8.encode(List.generate(900, (i) => 'line ${i + 1}').join('\n')),
          );
        Future<void> open(int line) async {
          await tester.pumpWidget(const SizedBox());
          await tester.pumpWidget(
            _host(
              ProjectFilesView(
                files: files,
                writer: _FakeWriter(),
                writesEnabled: true,
                initialFile: 'long.txt',
                initialLine: line,
              ),
            ),
          );
          await tester.pumpAndSettle();
        }

        final text = find.byKey(const ValueKey('files-text'));
        final current = find.byKey(const ValueKey('files-current-line'));
        await open(700);
        expect(
          tester.getCenter(current).dy,
          closeTo(tester.getCenter(text).dy, 1),
        );
        expect(
          tester
              .getCenter(find.byKey(const ValueKey('files-gutter-line-700')))
              .dy,
          closeTo(tester.getCenter(current).dy, 1),
        );
        // The ends of the file stay as close as the file allows.
        await open(2);
        expect(
          tester.getRect(text).contains(tester.getCenter(current)),
          isTrue,
        );
        await open(900);
        expect(
          tester.getRect(text).contains(tester.getCenter(current)),
          isTrue,
        );
      });
    }

    testWidgets('autosave flushes on lifecycle pause and dirty tab close', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final files = _FakeProjectFiles()
        ..contents['p.txt'] = Uint8List.fromList(utf8.encode('v0\n'));
      final writer = _FakeWriter();

      await tester.pumpWidget(
        _host(
          ProjectFilesView(
            files: files,
            writer: writer,
            writesEnabled: true,
            autosave: true,
            initialFile: 'p.txt',
            initialLine: 1,
            initialColumn: 2,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const ValueKey('files-editor-field')),
        'v1\n',
      );
      await tester.pump();

      // App pause flushes dirty draft (follow Flutter's lifecycle state machine).
      addTearDown(() {
        final state = tester.binding.lifecycleState;
        if (state == AppLifecycleState.paused) {
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.hidden,
          );
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.inactive,
          );
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          );
        } else if (state == AppLifecycleState.hidden) {
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.inactive,
          );
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          );
        } else if (state == AppLifecycleState.inactive) {
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          );
        }
      });
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      expect(writer.calls, hasLength(1));
      expect(utf8.decode(writer.calls.single.bytes), 'v1\n');
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();

      // Another edit + close tab flushes before closing.
      await tester.enterText(
        find.byKey(const ValueKey('files-editor-field')),
        'v2\n',
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('files-tab-close-p.txt')));
      await tester.pumpAndSettle();
      expect(writer.calls, hasLength(2));
      expect(utf8.decode(writer.calls.last.bytes), 'v2\n');
      expect(find.byKey(const ValueKey('files-viewer')), findsNothing);
    });

    test(
      'flushForDispose saves all dirty tabs and chains edits typed mid-save',
      () async {
        final files = _FakeProjectFiles()
          ..contents['a.txt'] = Uint8List.fromList(utf8.encode('a0\n'))
          ..contents['b.txt'] = Uint8List.fromList(utf8.encode('b0\n'));
        final writer = _FakeWriter(autoComplete: false);
        final controller = ProjectFileEditorController(
          files: files,
          writer: writer,
          writesEnabled: true,
          autosave: true,
        );
        controller.open('a.txt');
        controller.open('b.txt');
        await Future<void>.delayed(Duration.zero);

        controller.updateDraft('a.txt', 'a1\n');
        controller.updateDraft('b.txt', 'b1\n');
        final firstA = controller.save('a.txt');
        // Type a newer draft on a.txt while a1 is still in flight.
        controller.updateDraft('a.txt', 'a2\n');

        controller.flushForDispose();
        controller.dispose();

        // b.txt started immediately despite dispose; complete both a1 and b1.
        expect(writer.calls.map((c) => c.path), ['a.txt', 'b.txt']);
        writer.calls[0].completer.complete(
          ProjectFileWriteReceipt(
            reconciled: false,
            bytes: writer.calls[0].bytes,
          ),
        );
        writer.calls[1].completer.complete(
          ProjectFileWriteReceipt(
            reconciled: false,
            bytes: writer.calls[1].bytes,
          ),
        );
        await firstA;
        await Future<void>.delayed(Duration.zero);

        // Chained follow-up write sends a2 with a1's receipt as baseline.
        expect(writer.calls, hasLength(3));
        expect(writer.calls[2].path, 'a.txt');
        expect(utf8.decode(writer.calls[2].bytes), 'a2\n');
        expect(utf8.decode(writer.calls[2].expectedBaseline!), 'a1\n');
      },
    );

    testWidgets(
      'autosave close failure falls back to Discard; stale project preserves dirty draft',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        final files = _FakeProjectFiles()
          ..contents['a.txt'] = Uint8List.fromList(utf8.encode('v0\n'));
        final otherFiles = _FakeProjectFiles();
        final owner = ChangeNotifier();
        addTearDown(owner.dispose);
        ProjectFiles currentFiles = files;
        final writer = _FakeWriter()
          ..nextFailure = ProjectFileWriteFailure.unavailable;

        await tester.pumpWidget(
          _host(
            ProjectFilesView(
              files: files,
              owner: owner,
              current: () => currentFiles,
              writer: writer,
              writesEnabled: true,
              autosave: true,
              initialFile: 'a.txt',
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const ValueKey('files-editor-field')),
          'unsaved work\n',
        );
        await tester.pump();

        // Autosave close fails -> offers Cancel/Discard instead of trapping.
        await tester.tap(find.byKey(const ValueKey('files-tab-close-a.txt')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('files-unsaved-dialog')),
          findsOneWidget,
        );
        expect(find.byKey(const ValueKey('files-unsaved-save')), findsNothing);
        await tester.tap(find.byKey(const ValueKey('files-unsaved-cancel')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('files-viewer')), findsOneWidget);

        // Switching project keeps the dirty buffer visible read-only with a
        // stale banner and prompts before closing without flashing save-failed.
        currentFiles = otherFiles;
        // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
        owner.notifyListeners();
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('files-stale-banner')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('files-editor-field')),
          findsOneWidget,
        );
        ScaffoldMessenger.of(
          tester.element(find.byKey(const ValueKey('files-viewer'))),
        ).clearSnackBars();
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('files-close')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('files-unsaved-dialog')),
          findsOneWidget,
        );
        expect(find.text(V2LocalizationsEn().filesSaveFailed), findsNothing);
        await tester.tap(find.byKey(const ValueKey('files-unsaved-cancel')));
        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      'discarding after autosave failure suppresses dispose flush; long file virtualizes gutter',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        final manyLines = List.generate(2500, (i) => 'l$i').join('\n');
        final files = _FakeProjectFiles()
          ..contents['many.txt'] = Uint8List.fromList(utf8.encode(manyLines));
        final writer = _FakeWriter()
          ..nextFailure = ProjectFileWriteFailure.unavailable;

        await tester.pumpWidget(
          _host(
            Builder(
              builder: (context) => TextButton(
                key: const ValueKey('open-many'),
                onPressed: () => showProjectFiles(
                  context,
                  files,
                  writer: writer,
                  writesEnabled: true,
                  autosave: true,
                  file: 'many.txt',
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('open-many')));
        await tester.pumpAndSettle();

        // 2500-line <=64 KiB file is editable and virtualizes its gutter.
        expect(
          find.byKey(const ValueKey('files-gutter-line-1')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('files-gutter-line-2500')),
          findsNothing,
        );

        await tester.enterText(
          find.byKey(const ValueKey('files-editor-field')),
          'discard me\n',
        );
        await tester.pump();

        // Close fails autosave -> Discard closes without flushing on dispose.
        await tester.tap(find.byKey(const ValueKey('files-close')));
        await tester.pumpAndSettle();
        final callsBeforeDiscard = writer.calls.length;
        await tester.tap(find.byKey(const ValueKey('files-unsaved-discard')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('files-viewer')), findsNothing);
        expect(writer.calls, hasLength(callsBeforeDiscard));
      },
    );

    testWidgets(
      'route change with dirty draft and autosave off prompts before removing dialog',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        final files = _FakeProjectFiles()
          ..contents['r.txt'] = Uint8List.fromList(utf8.encode('hello\n'));
        final writer = _FakeWriter();
        final router = GoRouter(
          initialLocation: '/a',
          routes: [
            ShellRoute(
              builder: (_, _, child) => Scaffold(body: child),
              routes: [
                GoRoute(
                  path: '/a',
                  builder: (context, _) => TextButton(
                    key: const ValueKey('open-files'),
                    onPressed: () => showProjectFiles(
                      context,
                      files,
                      writer: writer,
                      writesEnabled: true,
                      autosave: false,
                      file: 'r.txt',
                    ),
                    child: const Text('Open'),
                  ),
                ),
                GoRoute(path: '/other', builder: (_, _) => const Text('Other')),
              ],
            ),
          ],
        );
        addTearDown(router.dispose);

        await tester.pumpWidget(
          MaterialApp.router(
            routerConfig: router,
            localizationsDelegates: V2Localizations.localizationsDelegates,
            supportedLocales: V2Localizations.supportedLocales,
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('open-files')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('files-editor-field')),
          'edited\n',
        );
        await tester.pump();

        router.go('/other');
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('files-unsaved-dialog')),
          findsOneWidget,
        );
        // Cancel keeps the editor open.
        await tester.tap(find.byKey(const ValueKey('files-unsaved-cancel')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('files-viewer')), findsOneWidget);

        // Next route change prompts again; Discard removes the dialog.
        router.go('/a');
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('files-unsaved-dialog')),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const ValueKey('files-unsaved-discard')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('files-viewer')), findsNothing);
      },
    );
  });
}
