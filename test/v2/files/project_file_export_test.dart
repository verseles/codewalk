import 'dart:async';
import 'dart:ui' show PointerDeviceKind;

import 'package:codewalk/features/files/project_file_export.dart';
import 'package:codewalk/features/files/project_files_page.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations_en.dart';
import 'package:codewalk/shared/media/file_export.dart';
import 'package:codewalk/shared/rendering/file_path_markdown.dart';
import 'package:codewalk/shared/rendering/markdown_content.dart';
import 'package:codewalk/shared/sessions/session_project_files.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/gestures.dart' show kSecondaryButton;
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'files_fakes.dart';

final _l = V2LocalizationsEn();
final _dialog = find.byKey(const ValueKey('files-export-dialog'));
Finder _action(FileExportAction action) =>
    find.byKey(ValueKey('files-action-${action.name}'));

/// A project whose files are copied as the test says.
class _Exporting extends ProjectFake implements ProjectFileExporter {
  _Exporting(super.files);
  @override
  int? maxExportBytes;
  final asked = <(String, int)>[];
  final stopped = <String>[];
  late StreamController<List<int>> bytes;
  int? size;
  ProjectFileException? fails;

  @override
  ProjectFileRead<ProjectFileDownload> download(
    String path, {
    required int maxBytes,
  }) {
    asked.add((path, maxBytes));
    bytes = StreamController();
    final known = size;
    return FakeRead(
      fails != null
          ? Future.error(fails!)
          : known != null && known > maxBytes
          ? Future.error(
              ProjectFileException(ProjectFileFailure.tooLarge, size: known),
            )
          : Future.value(
              ProjectFileDownload(chunks: bytes.stream, size: known),
            ),
      onCancel: () {
        stopped.add(path);
        if (!bytes.isClosed) {
          bytes.addError(
            const ProjectFileException(ProjectFileFailure.cancelled),
          );
          unawaited(bytes.close());
        }
      },
    );
  }
}

class _Copy implements ReceivedFile {
  _Copy(this.name);
  final String name;
  int discards = 0;
  @override
  Future<void> discard() async => discards++;
}

class _Port implements FileExportPort {
  bool mobile = false;
  FileExportOutcome outcome = FileExportOutcome.saved;
  Set<FileExportAction> actions = FileExportAction.values.toSet();
  final copies = <_Copy>[];
  final delivered = <FileExportAction>[];

  /// A file that is there already, and what the user answered about it.
  String? replaces;
  bool? replaced;
  @override
  int maxBytesFor(FileExportAction action) =>
      (action == FileExportAction.share ? 50 : 1000) * 1024 * 1024;
  @override
  Set<FileExportAction> actionsFor(String name) => actions;
  @override
  Future<bool> onMobileNetwork() async => mobile;
  @override
  Future<void> sweep() async {}
  @override
  Future<ReceivedFile> receive(
    Stream<List<int>> chunks, {
    required String name,
    required FileExportAction action,
    void Function(int total)? onReceived,
  }) async {
    var total = 0;
    await for (final chunk in chunks) {
      onReceived?.call(total += chunk.length);
    }
    final copy = _Copy(name);
    copies.add(copy);
    return copy;
  }

  @override
  Future<FileExportOutcome> deliver(
    ReceivedFile file,
    FileExportAction action, {
    Rect? origin,
    Future<bool?> Function(String name)? confirmReplace,
  }) async {
    delivered.add(action);
    if (replaces case final name?) replaced = await confirmReplace!(name);
    return outcome;
  }
}

void main() {
  late _Port port;
  late _Exporting files;
  setUp(() {
    port = _Port();
    files = _Exporting({
      'a.bin': [1, 0, 2],
      'docs/b.pdf': 'text',
      'README.md': 'See docs/b.pdf now',
    });
  });

  Future<void> open(
    WidgetTester tester, {
    String? file,
    ProjectFiles? of,
    ProjectFileWriter? writer,
    bool autosave = false,
    Listenable? owner,
    ProjectFiles? Function()? current,
  }) async {
    useWindow(tester);
    await openFrom(
      tester,
      (context) => showProjectFiles(
        context,
        of ?? files,
        file: file,
        writer: writer,
        writesEnabled: writer == null ? null : true,
        autosave: autosave,
        owner: owner,
        current: current,
      ),
      providers: [Provider<FileExportPort?>.value(value: port)],
    );
  }

  /// Starts the copy of the shown file from the header's menu. Its dialog
  /// moves without a size, so it never settles.
  Future<void> start(WidgetTester tester, FileExportAction action) async {
    await tester.tap(find.byKey(const ValueKey('files-more')));
    await tester.pumpAndSettle();
    await tester.tap(_action(action));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }

  Future<void> finish(WidgetTester tester) async {
    unawaited(files.bytes.close());
    await tester.pumpAndSettle();
  }

  testWidgets('a copy shows its progress and is saved', (tester) async {
    files.size = 4;
    await open(tester, file: 'a.bin');
    await start(tester, FileExportAction.save);
    expect(_dialog, findsOneWidget);
    expect(files.asked, [('a.bin', port.maxBytesFor(FileExportAction.save))]);
    files.bytes.add([1]);
    await tester.pump();
    await tester.pump();
    double? progress() => tester
        .widget<LinearProgressIndicator>(
          find.byKey(const ValueKey('files-export-progress')),
        )
        .value;
    expect(progress(), 0.25);
    // Bytes unpacked on the way may pass the size told.
    files.bytes.add(List.filled(9, 0));
    await tester.pump();
    await tester.pump();
    expect(progress(), 1);
    await finish(tester);
    expect(_dialog, findsNothing);
    expect(port.delivered, [FileExportAction.save]);
    expect(port.copies.single.name, 'a.bin');
    expect(port.copies.single.discards, 1);
    expect(
      find.descendant(
        of: find.byType(ProjectFilesView),
        matching: find.text(_l.filesSavedToDevice),
      ),
      findsOneWidget,
    );
  });

  testWidgets('each way it can end says so, or nothing', (tester) async {
    await open(tester, file: 'a.bin');
    for (final (outcome, text, discards) in [
      (FileExportOutcome.handed, null, 0),
      (FileExportOutcome.cancelled, null, 1),
      (FileExportOutcome.noApp, _l.filesNoAppToOpen, 1),
      (FileExportOutcome.failed, _l.filesExportFailed, 1),
    ]) {
      port.outcome = outcome;
      await start(tester, FileExportAction.open);
      await finish(tester);
      expect(port.copies.last.discards, discards, reason: '$outcome');
      expect(
        find.byType(SnackBar),
        text == null ? findsNothing : findsOneWidget,
      );
      if (text != null) expect(find.text(text), findsOneWidget);
      await tester.pumpAndSettle(const Duration(seconds: 5));
    }
    // A sheet may report no choice while its target still reads the copy.
    port.outcome = FileExportOutcome.cancelled;
    await start(tester, FileExportAction.share);
    await finish(tester);
    expect(port.copies.last.discards, 0);
    for (final (failure, text) in [
      (ProjectFileFailure.notFound, _l.filesNotFound),
      (ProjectFileFailure.tooLarge, _l.filesExportTooLarge),
      // The conversation reopens or is offline: it moved nowhere.
      (ProjectFileFailure.stale, _l.filesExportFailed),
      (ProjectFileFailure.unknownSize, _l.filesIncompatible),
      (ProjectFileFailure.incompatible, _l.filesExportFailed),
    ]) {
      files.fails = ProjectFileException(failure);
      await start(tester, FileExportAction.save);
      await tester.pumpAndSettle();
      expect(_dialog, findsNothing);
      expect(find.text(text), findsOneWidget, reason: '$failure');
      await tester.pumpAndSettle(const Duration(seconds: 5));
    }
  });

  testWidgets('Cancel, Escape and Back stop the copy in silence', (
    tester,
  ) async {
    await open(tester, file: 'a.bin');
    for (final cancel in <Future<void> Function()>[
      () => tester.tap(find.byKey(const ValueKey('files-export-cancel'))),
      () => tester.sendKeyEvent(LogicalKeyboardKey.escape),
      () async => await tester.binding.handlePopRoute(),
    ]) {
      files.stopped.clear();
      await start(tester, FileExportAction.save);
      expect(_dialog, findsOneWidget);
      await cancel();
      await tester.pumpAndSettle();
      expect(_dialog, findsNothing);
      expect(files.stopped, isNotEmpty);
      expect(find.byType(ProjectFilesView), findsOneWidget);
    }
    expect(port.delivered, isEmpty);
    expect(find.byType(SnackBar), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a copy that ends as Back leaves it closes nothing else', (
    tester,
  ) async {
    await open(tester, file: 'a.bin');
    await start(tester, FileExportAction.save);
    await tester.binding.handlePopRoute();
    unawaited(files.bytes.close());
    await tester.pumpAndSettle();
    expect(find.byType(ProjectFilesView), findsOneWidget);
    expect(port.delivered, isEmpty);
  });

  testWidgets('a large file asks first on a mobile network', (tester) async {
    port.mobile = true;
    files.size = 20 * 1024 * 1024;
    await open(tester, file: 'a.bin');
    await start(tester, FileExportAction.save);
    await tester.pumpAndSettle();
    expect(files.asked, [('a.bin', mobileExportBytes)]);
    expect(find.text(_l.filesMobileData('20.0 MB')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('files-export-continue')));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(files.asked.last, (
      'a.bin',
      port.maxBytesFor(FileExportAction.save),
    ));
    await finish(tester);
    expect(port.delivered, [FileExportAction.save]);

    // One it could never take is not asked about.
    files
      ..maxExportBytes = 15 * 1024 * 1024
      ..asked.clear();
    await tester.pumpAndSettle(const Duration(seconds: 5));
    await start(tester, FileExportAction.save);
    await tester.pumpAndSettle();
    expect(files.asked, hasLength(1));
    expect(find.text(_l.filesExportTooLarge), findsOneWidget);
    await tester.pumpAndSettle(const Duration(seconds: 5));

    // A small one goes at once.
    files.size = 3;
    await start(tester, FileExportAction.save);
    await finish(tester);
    expect(find.text(_l.filesSavedToDevice), findsOneWidget);
  });

  testWidgets('a conversation that moves cancels the copy', (tester) async {
    final owner = ValueNotifier(0);
    addTearDown(owner.dispose);
    ProjectFiles current = files;
    await open(tester, file: 'a.bin', owner: owner, current: () => current);
    await start(tester, FileExportAction.save);
    current = _Exporting({});
    owner.value++;
    await tester.pumpAndSettle();
    expect(_dialog, findsNothing);
    expect(files.stopped, isNotEmpty);
    expect(port.delivered, isEmpty);
    expect(find.byKey(const ValueKey('files-more')), findsNothing);
    expect(find.byType(ProjectFilesView), findsOneWidget);
  });

  testWidgets('it closes its own dialog, not one opened over it', (
    tester,
  ) async {
    final owner = ValueNotifier(0);
    addTearDown(owner.dispose);
    ProjectFiles current = files;
    await open(tester, file: 'a.bin', owner: owner, current: () => current);
    await start(tester, FileExportAction.save);
    unawaited(
      showDialog<void>(
        context: tester.element(_dialog),
        builder: (_) => const AlertDialog(title: Text('over it')),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    current = _Exporting({});
    owner.value++;
    await tester.pumpAndSettle();
    expect(_dialog, findsNothing);
    expect(find.text('over it'), findsOneWidget);
  });

  testWidgets('a share over its own limit points to saving', (tester) async {
    await open(tester, file: 'a.bin');
    for (final (mib, action, text) in [
      (60, FileExportAction.share, _l.filesShareTooLarge),
      (2000, FileExportAction.share, _l.filesExportTooLarge),
      (2000, FileExportAction.save, _l.filesExportTooLarge),
    ]) {
      files.size = mib * 1024 * 1024;
      await start(tester, action);
      await tester.pumpAndSettle();
      expect(find.text(text), findsOneWidget, reason: '$mib $action');
      await tester.pumpAndSettle(const Duration(seconds: 5));
    }
  });

  testWidgets('replacing a file is asked where the system does not', (
    tester,
  ) async {
    await open(tester, file: 'a.bin');
    for (final (key, answer) in [
      ('files-export-replace-no', false),
      ('files-export-replace-yes', true),
    ]) {
      port.replaces = 'a.bin';
      await start(tester, FileExportAction.save);
      await finish(tester);
      expect(find.text(_l.filesReplaceQuestion('a.bin')), findsOneWidget);
      await tester.tap(find.byKey(ValueKey(key)));
      await tester.pumpAndSettle();
      expect(port.replaced, answer);
      await tester.pumpAndSettle(const Duration(seconds: 5));
    }
  });

  group('unsaved edits', () {
    Future<void> edit(
      WidgetTester tester, {
      required bool autosave,
      Completer<void>? held,
    }) async {
      final writer = WriterFake(files)..held = held;
      files.put('c.txt', 'old');
      await open(tester, file: 'c.txt', writer: writer, autosave: autosave);
      await tester.enterText(
        find.byKey(const ValueKey('files-editor-field')),
        'new',
      );
      await tester.pump();
    }

    testWidgets('are said to stay behind', (tester) async {
      await edit(tester, autosave: false);
      await start(tester, FileExportAction.save);
      expect(find.text(_l.filesExportUnsaved), findsOneWidget);
      expect(files.asked, isEmpty);
      await tester.tap(
        find.byKey(const ValueKey('files-export-unsaved-cancel')),
      );
      await tester.pumpAndSettle();
      expect(files.asked, isEmpty);
      await start(tester, FileExportAction.save);
      await tester.tap(
        find.byKey(const ValueKey('files-export-unsaved-continue')),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(files.asked, hasLength(1));
      await finish(tester);
    });

    testWidgets('are saved first with autosave on', (tester) async {
      await edit(tester, autosave: true);
      await start(tester, FileExportAction.save);
      expect(find.text(_l.filesExportUnsaved), findsNothing);
      expect(String.fromCharCodes(files.contents['c.txt']!), 'new');
      expect(files.asked, hasLength(1));
      await finish(tester);
    });

    testWidgets('a second pick while they are saved starts nothing', (
      tester,
    ) async {
      final held = Completer<void>();
      await edit(tester, autosave: true, held: held);
      // The save under way keeps its bar moving, so nothing settles here.
      for (var pick = 0; pick < 2; pick++) {
        await tester.tap(find.byKey(const ValueKey('files-more')));
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        await tester.tap(_action(FileExportAction.save));
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
      }
      expect(_dialog, findsNothing);
      held.complete();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(files.asked, hasLength(1));
      expect(_dialog, findsOneWidget);
      await finish(tester);
      expect(_dialog, findsNothing);
    });
  });

  testWidgets('a file that is not shown offers its actions in place', (
    tester,
  ) async {
    await open(tester, file: 'a.bin');
    expect(find.text(_l.filesBinary), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('files-notice-share')));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    port.outcome = FileExportOutcome.handed;
    await finish(tester);
    expect(port.delivered, [FileExportAction.share]);
  });

  testWidgets('a picture whose read failed can still be copied', (
    tester,
  ) async {
    files
      ..put('p.png', pngBytes)
      ..put('gone.png', pngBytes)
      ..failures['p.png'] = ProjectFileFailure.unavailable
      ..failures['gone.png'] = ProjectFileFailure.notFound;
    await open(tester, file: 'p.png');
    expect(find.text(_l.filesReadFailed), findsOneWidget);
    expect(find.byKey(const ValueKey('files-notice-save')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('files-entry-gone.png')));
    await tester.pumpAndSettle();
    expect(find.text(_l.filesNotFound), findsOneWidget);
    expect(find.byKey(const ValueKey('files-notice-save')), findsNothing);
  });

  testWidgets('file rows open the menu, folders without a copy', (
    tester,
  ) async {
    await open(tester);
    final row = find.byKey(const ValueKey('files-entry-a.bin'));
    for (final press in <Future<void> Function()>[
      () => tester.longPress(row),
      () => tester.tap(row, buttons: kSecondaryButton),
    ]) {
      await press();
      await tester.pumpAndSettle();
      expect(_action(FileExportAction.save), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
    }
    await tester.longPress(find.byKey(const ValueKey('files-entry-docs/')));
    await tester.pumpAndSettle();
    expect(_action(FileExportAction.save), findsNothing);
    // The file was not opened by any of it.
    expect(files.reads, isEmpty);
  });

  testWidgets('without a way to copy nothing is offered', (tester) async {
    await open(
      tester,
      of: ProjectFake({
        'a.bin': [0],
      }),
      file: 'a.bin',
    );
    expect(find.text(_l.filesBinary), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('files-more')));
    await tester.pumpAndSettle();
    expect(_action(FileExportAction.save), findsNothing);
    expect(find.byKey(const ValueKey('files-notice-save')), findsNothing);
  });

  group('file links', () {
    final link = find.byType(FilePathLink);

    Future<List<String>> show(
      WidgetTester tester, {
      ValueListenable<bool>? shown,
    }) async {
      final opened = <String>[];
      final text = MarkdownContent(
        source: 'The report is docs/b.pdf now',
        onFile: (file) => opened.add(file.path),
      );
      await tester.pumpWidget(
        Provider<FileExportPort?>.value(
          value: port,
          child: MaterialApp(
            localizationsDelegates: V2Localizations.localizationsDelegates,
            home: Scaffold(
              body: SelectionArea(
                child: ProjectFileLinkScope(
                  files: files,
                  child: shown == null
                      ? text
                      : ValueListenableBuilder(
                          valueListenable: shown,
                          builder: (_, shown, _) =>
                              shown ? text : const SizedBox.shrink(),
                        ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return opened;
    }

    testWidgets('a tap opens the file, a long press its menu', (tester) async {
      final semantics = tester.ensureSemantics();
      final opened = await show(tester);
      await tester.tap(link);
      await tester.pumpAndSettle();
      expect(opened, ['docs/b.pdf']);
      await tester.longPress(link);
      await tester.pumpAndSettle();
      expect(opened, hasLength(1));
      await tester.tap(_action(FileExportAction.save));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(files.asked.single.$1, 'docs/b.pdf');
      await finish(tester);
      expect(find.text(_l.filesSavedToDevice), findsOneWidget);
      expect(tester.takeException(), isNull);
      semantics.dispose();
    });

    testWidgets('the picked action runs though the link is gone', (
      tester,
    ) async {
      final shown = ValueNotifier(true);
      addTearDown(shown.dispose);
      await show(tester, shown: shown);
      await tester.longPress(link);
      await tester.pumpAndSettle();
      shown.value = false;
      await tester.pumpAndSettle();
      expect(link, findsNothing);
      await tester.tap(_action(FileExportAction.save));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(files.asked.single.$1, 'docs/b.pdf');
      await finish(tester);
      expect(find.text(_l.filesSavedToDevice), findsOneWidget);
    });

    testWidgets('a held right click opens the menu alone', (tester) async {
      await show(tester);
      final mouse = await tester.startGesture(
        tester.getCenter(link),
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryButton,
      );
      await tester.pump(const Duration(milliseconds: 600));
      await mouse.up();
      await tester.pumpAndSettle();
      expect(_action(FileExportAction.save), findsOneWidget);
      expect(find.byType(AdaptiveTextSelectionToolbar), findsNothing);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('a screen reader has the menu as an action', (tester) async {
      final semantics = tester.ensureSemantics();
      await show(tester);
      final node = tester.getSemantics(link);
      final data = node.getSemanticsData();
      // One node: its words, opening the file, and the menu.
      expect(data.label, contains('docs/b.pdf'));
      expect(data.hasAction(SemanticsAction.tap), isTrue);
      final id = CustomSemanticsAction.getIdentifier(
        CustomSemanticsAction(label: _l.filesMoreActions),
      );
      expect(data.customSemanticsActionIds, contains(id));
      node.owner!.performAction(node.id, SemanticsAction.customAction, id);
      await tester.pumpAndSettle();
      expect(_action(FileExportAction.save), findsOneWidget);
      semantics.dispose();
    });
  });

  testWidgets('a link of a formatted file has the menu too', (tester) async {
    await open(tester, file: 'README.md');
    await tester.longPress(find.byType(FilePathLink));
    await tester.pumpAndSettle();
    await tester.tap(_action(FileExportAction.save));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(files.asked.single.$1, 'docs/b.pdf');
    await finish(tester);
  });
}
