import 'dart:async';
import 'dart:convert';

import 'package:codewalk/features/files/project_file_editor_controller.dart';
import 'package:codewalk/features/files/project_file_editor_pane.dart';
import 'package:codewalk/features/files/project_file_tree.dart';
import 'package:codewalk/features/files/project_files_controller.dart';
import 'package:codewalk/features/files/project_files_memory.dart';
import 'package:codewalk/features/files/project_files_page.dart';
import 'package:codewalk/features/hosts/hosts_controller.dart';
import 'package:codewalk/features/sessions/composer_completion_controller.dart';
import 'package:codewalk/features/sessions/composer_text_controller.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations_en.dart';
import 'package:codewalk/shared/media/file_export.dart';
import 'package:codewalk/shared/sessions/session_composer_catalog.dart';
import 'package:codewalk/shared/sessions/session_project_files.dart';
import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../hosts/fakes.dart';
import 'files_fakes.dart';

EndpointProfile _server(String id) => EndpointProfile(
  id: 'profile_$id',
  label: id,
  endpoint: Uri.parse('http://127.0.0.1:4096'),
  bindingRevision: 0,
);

Finder _key(String key) => find.byKey(ValueKey(key));
final _tree = find.byKey(const PageStorageKey<String>('files-tree'));

ProjectFileEditorPane _pane(WidgetTester tester) =>
    tester.widget(find.byType(ProjectFileEditorPane));

double _offset(WidgetTester tester) => tester
    .state<ScrollableState>(
      find.descendant(of: _tree, matching: find.byType(Scrollable)).first,
    )
    .position
    .pixels;

void main() {
  late MemoryProfiles saved;
  late HostsController hosts;
  late ProjectFilesMemory memory;
  final a = _server('a');

  setUp(() async {
    saved = MemoryProfiles();
    await saved.save(a, 'x');
    await saved.save(_server('b'), 'x');
    hosts = HostsController(repository: saved, prober: FakeProber());
    await hosts.load();
    memory = ProjectFilesMemory(hosts);
  });
  tearDown(() {
    memory.dispose();
    hosts.dispose();
  });

  ProjectFake project({String root = '/app'}) => ProjectFake({
    'lib/src/deep.dart': 'void deep() {}',
    'lib/main.dart': 'void main() {}',
    'README.txt': 'hello',
    for (var i = 0; i < 60; i++) 'z$i.txt': '$i',
  }, root: root);

  Future<void> open(
    WidgetTester tester,
    ProjectFiles files, {
    EndpointProfile? profile,
    String? file,
    bool search = false,
    Size size = const Size(1200, 800),
    ProjectFileWriter? writer,
    bool Function(String path)? mention,
    bool settle = true,
    Listenable? owner,
    ProjectFiles? Function()? current,
    Locale? locale,
    double textScale = 1,
  }) async {
    useWindow(tester, size: size);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<ProjectFilesMemory?>.value(value: memory),
          Provider<FileExportPort?>.value(value: null),
        ],
        child: MaterialApp(
          locale: locale,
          localizationsDelegates: V2Localizations.localizationsDelegates,
          supportedLocales: V2Localizations.supportedLocales,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
          home: Builder(
            builder: (context) => TextButton(
              key: const ValueKey('open'),
              onPressed: () => showProjectFiles(
                context,
                files,
                profile: profile ?? a,
                file: file,
                search: search,
                writer: writer,
                owner: owner,
                current: current,
                mentionFile: () => mention,
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(_key('open'));
    if (!settle) {
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      return;
    }
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
  }

  Future<void> close(WidgetTester tester) async {
    await tester.tap(_key('files-close'));
    await tester.pumpAndSettle();
    expect(find.byType(ProjectFilesView), findsNothing);
  }

  Future<void> tap(WidgetTester tester, String key) async {
    await tester.tap(_key(key));
    await tester.pumpAndSettle();
  }

  testWidgets('folders, scroll and tabs come back, read as they are shown', (
    tester,
  ) async {
    final files = project();
    await open(tester, files);
    await tap(tester, 'files-entry-lib/');
    await tap(tester, 'files-entry-lib/src/');
    await tap(tester, 'files-entry-lib/main.dart');
    await tap(tester, 'files-entry-README.txt');
    await tap(tester, 'files-entry-lib/src/deep.dart');
    await tap(tester, 'files-tab-lib/main.dart');
    await tester.drag(_tree, const Offset(0, -700));
    await tester.pumpAndSettle();
    final left = _offset(tester);
    expect(left, greaterThan(300));
    await close(tester);

    files.reads.clear();
    await open(tester, files);
    expect(_offset(tester), left);
    expect(_key('files-pane-lib/main.dart'), findsOneWidget);
    expect(files.reads.map((read) => read.$1), ['lib/main.dart']);
    final tabs = [
      for (final name in ['lib/main.dart', 'README.txt', 'lib/src/deep.dart'])
        tester.getTopLeft(_key('files-tab-$name')).dx,
    ];
    expect(tabs, [...tabs]..sort());
    await tap(tester, 'files-tab-README.txt');
    expect(files.reads.last.$1, 'README.txt');
    expect(find.textContaining('hello', findRichText: true), findsWidgets);
    await tester.drag(_tree, const Offset(0, 2000));
    await tester.pumpAndSettle();
    expect(_key('files-entry-lib/src/deep.dart'), findsOneWidget);
  });

  testWidgets('the search and its results come back', (tester) async {
    final files = project();
    await open(tester, files);
    await tester.enterText(_key('files-search'), 'deep');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    await close(tester);
    await open(tester, files, search: true);
    final text = tester.widget<TextField>(_key('files-search')).controller!;
    expect(text.text, 'deep');
    expect(text.selection, const TextSelection(baseOffset: 0, extentOffset: 4));
    expect(
      find.byKey(const PageStorageKey<String>('files-results-deep')),
      findsOneWidget,
    );
    expect(_key('files-entry-lib/src/deep.dart'), findsOneWidget);
  });

  testWidgets('a link adds its file to what was there and reveals it', (
    tester,
  ) async {
    final files = project();
    await open(tester, files, file: 'README.txt');
    await close(tester);
    await open(tester, files, file: 'lib/src/deep.dart');
    expect(_key('files-tab-README.txt'), findsOneWidget);
    expect(_key('files-pane-lib/src/deep.dart'), findsOneWidget);
    expect(
      tester.widget<ListTile>(_key('files-entry-lib/src/deep.dart')).selected,
      isTrue,
    );
  });

  testWidgets('a phone comes back to the file, then the tree', (tester) async {
    final files = project();
    const phone = Size(360, 740);
    await open(tester, files, size: phone);
    await tap(tester, 'files-entry-README.txt');
    expect(_key('files-reload'), findsNothing);
    await close(tester);
    await open(tester, files, size: phone);
    expect(_key('files-pane-README.txt'), findsOneWidget);
    await tap(tester, 'files-back');
    expect(_tree, findsOneWidget);
    expect(_key('files-reload'), findsOneWidget);
    await close(tester);
    await open(tester, files, size: phone);
    expect(_tree, findsOneWidget);
  });

  testWidgets('a phone search shows its results over every open file', (
    tester,
  ) async {
    final files = project();
    await open(tester, files);
    await tap(tester, 'files-entry-README.txt');
    await tap(tester, 'files-entry-z0.txt');
    await close(tester);
    await open(tester, files, size: const Size(360, 740));
    await tester.enterText(_key('files-search'), 'deep');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(_key('files-entry-lib/src/deep.dart'), findsOneWidget);
    // The files wait behind the results.
    await tap(tester, 'files-entry-lib/src/deep.dart');
    expect(_key('files-tab-README.txt'), findsOneWidget);
    expect(_key('files-tab-z0.txt'), findsOneWidget);
  });

  for (final back in ['arrow', 'system', 'escape']) {
    testWidgets('a phone goes from a file to the tree by $back', (
      tester,
    ) async {
      final files = project();
      const phone = Size(360, 740);
      await open(tester, files);
      await tap(tester, 'files-entry-README.txt');
      await tap(tester, 'files-entry-z0.txt');
      await close(tester);
      await open(tester, files, size: phone, file: 'z1.txt');
      files.reads.clear();
      switch (back) {
        case 'arrow':
          await tester.tap(_key('files-back'));
        case 'system':
          await tester.binding.handlePopRoute();
        default:
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      }
      await tester.pumpAndSettle();
      expect(_tree, findsOneWidget);
      expect(files.reads, isEmpty);
      await close(tester);
      await open(tester, files, size: phone);
      expect(_tree, findsOneWidget);
      await close(tester);
      // Beside the tree there is room for the last one.
      await open(tester, files);
      expect(_key('files-tab-README.txt'), findsOneWidget);
      expect(_key('files-tab-z1.txt'), findsNothing);
      expect(_key('files-pane-z0.txt'), findsOneWidget);
    });
  }

  testWidgets('a file opened by a link keeps where the tree was', (
    tester,
  ) async {
    final files = project();
    const phone = Size(360, 740);
    await open(tester, files, size: phone);
    await tester.drag(_tree, const Offset(0, -700));
    await tester.pumpAndSettle();
    final left = _offset(tester);
    expect(left, greaterThan(300));
    await close(tester);
    await open(tester, files, size: phone, file: 'README.txt');
    await close(tester);
    expect(memory.slot(a, '/app').place!.scroll, left);
  });

  testWidgets('the shown file is in view among many tabs', (tester) async {
    final files = project();
    memory
        .slot(a, '/app')
        .keep(
          ProjectFilesPlace(tabs: [for (var i = 0; i < 12; i++) 'z$i.txt']),
        );
    await open(tester, files, size: const Size(360, 740), file: 'README.txt');
    final strip = tester.getRect(_key('files-tab-strip'));
    final tab = tester.getRect(_key('files-tab-README.txt'));
    expect(tab.left, greaterThanOrEqualTo(strip.left));
    expect(tab.right, lessThanOrEqualTo(strip.right));
  });

  testWidgets('an open file has the menu of its row', (tester) async {
    final added = <String>[];
    await open(
      tester,
      project(),
      file: 'README.txt',
      mention: (path) {
        added.add(path);
        return true;
      },
    );
    await tap(tester, 'files-more');
    expect(_key('files-action-copy-path'), findsOneWidget);
    await tap(tester, 'files-action-mention');
    expect(added, ['README.txt']);
    await tap(tester, 'files-entry-z0.txt');
    await tester.longPress(_key('files-tab-README.txt'));
    await tester.pumpAndSettle();
    await tap(tester, 'files-action-mention');
    expect(added, ['README.txt', 'README.txt']);
    expect(_key('files-pane-z0.txt'), findsOneWidget);
  });

  group('while the remembered folders are read', () {
    /// Folders `d0` to `d7` of [each] files, above the files of the root.
    _Slow slow({int each = 20}) => _Slow({
      for (var d = 0; d < 8; d++)
        for (var i = 0; i < each; i++) 'd$d/f$i.txt': '',
      for (var i = 0; i < 60; i++) 'z${'$i'.padLeft(2, '0')}.txt': '',
    });
    final folders = [for (var d = 0; d < 8; d++) 'd$d'];

    void leave(
      _Slow files, {
      double scroll = 3000,
      List<String> tabs = const [],
    }) {
      memory
          .slot(a, '/app')
          .keep(
            ProjectFilesPlace(
              folders: folders,
              scroll: scroll,
              tabs: tabs,
              active: tabs.firstOrNull,
            ),
          );
      for (final folder in folders) {
        files.lists[folder] = Completer<void>();
      }
    }

    Future<void> answer(
      WidgetTester tester,
      _Slow files, {
      int from = 0,
    }) async {
      for (final folder in folders.skip(from)) {
        files.lists[folder]!.complete();
        await tester.pump();
        await tester.pump();
      }
      await tester.pumpAndSettle();
    }

    testWidgets('the scroll comes back at the end', (tester) async {
      final files = slow();
      leave(files);
      await open(tester, files, settle: false);
      await answer(tester, files);
      expect(_offset(tester), 3000);
    });

    for (final how in ['pointer', 'key', 'reload', 'search']) {
      testWidgets('the person takes the tree over by $how', (tester) async {
        final files = slow();
        leave(files);
        await open(tester, files, settle: false);
        expect(_key('files-entry-d7/'), findsOneWidget);
        switch (how) {
          case 'pointer':
            final press = await tester.startGesture(
              tester.getCenter(_key('files-entry-d7/')),
            );
            await press.cancel();
          case 'key':
            tester.widget<ListTile>(_key('files-entry-d7/')).onTap!();
          case 'reload':
            await tester.tap(_key('files-reload'));
          default:
            await tester.enterText(_key('files-search'), 'f1');
            await tester.pump(const Duration(milliseconds: 300));
            await tester.enterText(_key('files-search'), '');
        }
        await tester.pump();
        await answer(tester, files);
        expect(_offset(tester), 0);
      });
    }

    testWidgets('rows that arrive above leave the others in place', (
      tester,
    ) async {
      final files = slow();
      leave(files);
      await open(tester, files, settle: false);
      await tester.drag(_tree, const Offset(0, -900));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      final row = _key('files-entry-z20.txt');
      final at = tester.getTopLeft(row);
      for (final folder in folders) {
        files.lists[folder]!.complete();
        await tester.pump();
        await tester.pump();
        expect(tester.getTopLeft(row), at, reason: folder);
      }
    });

    for (final link in ['z50.txt', '']) {
      testWidgets('a link inside Files wins over the scroll: "$link"', (
        tester,
      ) async {
        final files = slow();
        leave(files, tabs: ['z00.txt']);
        await open(tester, files, settle: false);
        link.isEmpty
            ? _pane(tester).onOpenFolder(link)
            : _pane(tester).onOpenFile(link, null, null);
        await tester.pump();
        await answer(tester, files);
        if (link.isEmpty) {
          expect(_offset(tester), 0);
        } else {
          final tree = tester.getRect(_tree);
          final row = tester.getRect(_key('files-entry-$link'));
          expect(row.top, greaterThanOrEqualTo(tree.top));
          expect(row.bottom, lessThanOrEqualTo(tree.bottom));
        }
      });
    }

    testWidgets('rows that arrive behind a file leave the tree in place', (
      tester,
    ) async {
      final files = slow();
      leave(files);
      await open(tester, files, size: const Size(360, 740), settle: false);
      await tester.drag(_tree, const Offset(0, -900));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      final row = _key('files-entry-z20.txt');
      // One listing moves the tree on screen, the others while it is not.
      files.lists['d0']!.complete();
      await tester.pump();
      await tester.pump();
      final at = tester.getTopLeft(row);
      await tester.tap(row);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(_tree, findsNothing);
      for (final folder in folders.skip(1)) {
        files.lists[folder]!.complete();
        await tester.pump();
        await tester.pump();
      }
      await tap(tester, 'files-back');
      expect(tester.getTopLeft(row), at);
    });

    for (final scrolled in [true, false]) {
      testWidgets('a press stays with its row, scrolled: $scrolled', (
        tester,
      ) async {
        final files = slow();
        leave(files);
        await open(tester, files, settle: false);
        if (scrolled) {
          await tester.drag(_tree, const Offset(0, -900));
          await tester.pump();
          await tester.pump(const Duration(seconds: 1));
        }
        final name = scrolled ? 'z20.txt' : 'z00.txt';
        final press = await tester.startGesture(
          tester.getCenter(_key('files-entry-$name')),
        );
        await tester.pump(const Duration(milliseconds: 50));
        files.lists['d0']!.complete();
        await tester.pump();
        await tester.pump();
        await press.up();
        await answer(tester, files, from: 1);
        expect(_key('files-pane-$name'), findsOneWidget);
      });
    }

    testWidgets('a linked file stays in view to the end', (tester) async {
      // Tall enough for every folder to be in view above the file, so that
      // each listing pushes it out again.
      final files = slow(each: 30);
      leave(files);
      await open(
        tester,
        files,
        file: 'z00.txt',
        size: const Size(590, 1400),
        settle: false,
      );
      await tester.tap(_key('files-back'));
      await tester.pump();
      await tester.pump();
      await answer(tester, files);
      final tree = tester.getRect(_tree);
      final row = tester.getRect(_key('files-entry-z00.txt'));
      expect(row.top, greaterThanOrEqualTo(tree.top));
      expect(row.bottom, lessThanOrEqualTo(tree.bottom));
    });
  });

  testWidgets('Back returns to the file whose link opened this one', (
    tester,
  ) async {
    await open(
      tester,
      project(),
      size: const Size(360, 740),
      file: 'README.txt',
    );
    _pane(tester).onOpenFile('z1.txt', null, null);
    await tester.pumpAndSettle();
    await tap(tester, 'files-back');
    expect(_key('files-pane-README.txt'), findsOneWidget);
    _pane(tester).onOpenFile('z2.txt', null, null);
    await tester.pumpAndSettle();
    _pane(tester).onCloseTab('README.txt');
    await tester.pumpAndSettle();
    await tap(tester, 'files-back');
    expect(_tree, findsOneWidget);
    // A link to a folder goes to the tree all the same.
    await tap(tester, 'files-search');
    await tester.enterText(_key('files-search'), 'README');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    await tap(tester, 'files-entry-README.txt');
    _pane(tester).onOpenFile('z1.txt', null, null);
    await tester.pumpAndSettle();
    _pane(tester).onOpenFolder('lib');
    await tester.pumpAndSettle();
    expect(_tree, findsOneWidget);
  });

  /// Leaves unsaved edits of README.txt behind the tree of a phone.
  Future<void> hideEdits(
    WidgetTester tester,
    ProjectFake files, {
    WriterFake? writer,
    Listenable? owner,
    ProjectFiles? Function()? current,
  }) async {
    await open(
      tester,
      files,
      file: 'README.txt',
      writer: writer ?? WriterFake(files),
      owner: owner,
      current: current,
    );
    await tester.enterText(
      find.descendant(
        of: _key('files-pane-README.txt'),
        matching: find.byType(EditableText),
      ),
      'changed',
    );
    await tester.pumpAndSettle();
    await tap(tester, 'files-entry-z0.txt');
    tester.view.physicalSize = const Size(360, 740);
    await tester.pumpAndSettle();
    await tap(tester, 'files-back');
    expect(_tree, findsOneWidget);
  }

  for (final how in ['cancel', 'save']) {
    testWidgets('edits behind the tree show when closing ends in $how', (
      tester,
    ) async {
      final files = project();
      final writer = WriterFake(files)..fails = true;
      await hideEdits(tester, files, writer: writer);
      await tap(tester, 'files-close');
      await tap(tester, 'files-unsaved-$how');
      expect(_key('files-pane-README.txt'), findsOneWidget);
    });
  }

  testWidgets('edits behind the tree show when the conversation moves', (
    tester,
  ) async {
    final files = project();
    final owner = ValueNotifier(0);
    addTearDown(owner.dispose);
    ProjectFiles current = files;
    await hideEdits(tester, files, owner: owner, current: () => current);
    current = project(root: '/other');
    owner.value++;
    await tester.pumpAndSettle();
    expect(_key('files-pane-README.txt'), findsOneWidget);
    expect(_key('files-stale-banner'), findsOneWidget);
  });

  testWidgets('a search leaves the remembered scroll for the tree', (
    tester,
  ) async {
    memory
        .slot(a, '/app')
        .keep(const ProjectFilesPlace(scroll: 500, query: 'deep'));
    await open(tester, project());
    expect(_tree, findsNothing);
    await tester.enterText(_key('files-search'), 'dee');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    await tap(tester, 'files-reload');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    await tap(tester, 'files-entry-lib/src/deep.dart');
    await tester.enterText(_key('files-search'), '');
    await tester.pumpAndSettle();
    expect(_offset(tester), 500);
  });

  testWidgets('a key and the focus take the tree over', (tester) async {
    final files = ProjectFilesController(project())..start();
    final scroll = ProjectTreeScroll(null);
    addTearDown(files.dispose);
    addTearDown(scroll.dispose);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: V2Localizations.localizationsDelegates,
        home: Scaffold(
          body: ListenableBuilder(
            listenable: files,
            builder: (context, _) => ProjectFileTree(
              controller: files,
              activePath: null,
              onActivate: (_) {},
              scroll: scroll,
              onRetry: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    scroll.revealPending = true;
    Focus.of(
      tester.element(
        find.descendant(
          of: _key('files-entry-README.txt'),
          matching: find.text('README.txt'),
        ),
      ),
    ).requestFocus();
    await tester.pump();
    expect(scroll.revealPending, isFalse);
    scroll.revealPending = true;
    await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
    expect(scroll.revealPending, isFalse);
    await tester.pumpAndSettle();
  });

  testWidgets('another project or server starts at its root', (tester) async {
    await open(tester, project(), file: 'README.txt');
    await close(tester);
    await open(tester, project(root: '/other'));
    expect(_key('files-tab-README.txt'), findsNothing);
    await close(tester);
    await open(tester, project(), profile: _server('b'));
    expect(_key('files-tab-README.txt'), findsNothing);
  });

  testWidgets('a discarded edit stays discarded', (tester) async {
    final files = project();
    await open(tester, files, file: 'README.txt', writer: WriterFake(files));
    await tester.enterText(
      find.descendant(
        of: _key('files-pane-README.txt'),
        matching: find.byType(EditableText),
      ),
      'changed',
    );
    await tester.pumpAndSettle();
    await tester.tap(_key('files-close'));
    await tester.pumpAndSettle();
    await tap(tester, 'files-unsaved-discard');
    expect(find.byType(ProjectFilesView), findsNothing);
    await open(tester, files, writer: WriterFake(files));
    expect(find.textContaining('changed', findRichText: true), findsNothing);
    expect(find.textContaining('hello', findRichText: true), findsWidgets);
    expect(utf8.decode(files.contents['README.txt']!), 'hello');
  });

  testWidgets('a tab whose file is gone says so', (tester) async {
    final files = project();
    await open(tester, files, file: 'README.txt');
    await close(tester);
    files.contents.remove('README.txt');
    await open(tester, files);
    expect(find.text(V2LocalizationsEn().filesNotFound), findsOneWidget);
  });

  testWidgets('Reload lists what the agent created', (tester) async {
    final files = project();
    await open(tester, files);
    files.put('a-new.txt', 'new');
    await tap(tester, 'files-reload');
    expect(_key('files-entry-a-new.txt'), findsOneWidget);
  });

  test('a removed or moved server leaves nothing, and limits hold', () async {
    final b = _server('b');
    const place = ProjectFilesPlace(query: 'q');
    memory.slot(a, '/app').keep(place);
    memory.slot(b, '/app').keep(place);
    expect(memory.slot(a, '/app', sidebar: true).place, isNull);
    await hosts.remove(a);
    expect(memory.slot(a, '/app').place, isNull);
    expect(memory.slot(b, '/app').place, isNotNull);
    await saved.updateProfile(
      b,
      label: 'b',
      endpoint: Uri.parse('http://127.0.0.1:5000'),
    );
    await hosts.load();
    expect(memory.slot(b, '/app').place, isNull);
    // A browser still open on the old address writes nothing either.
    memory.slot(b, '/app').keep(place);
    expect(memory.slot(b, '/app').place, isNull);

    final now = hosts.profiles.single;
    for (var i = 0; i <= ProjectFilesMemory.maxProjects; i++) {
      memory.slot(now, '/p$i').keep(place);
    }
    expect(memory.slot(now, '/p0').place, isNull);
    expect(memory.slot(now, '/p1').place, isNotNull);
    memory
        .slot(now, '/p1')
        .keep(
          ProjectFilesPlace(
            tabs: [for (var i = 0; i < 23; i++) 'f$i'],
            active: 'f0',
          ),
        );
    memory
        .slot(now, '/p2')
        .keep(
          ProjectFilesPlace(query: 'q' * (ProjectFilesMemory.maxQuery + 1)),
        );
    expect(memory.slot(now, '/p2').place!.query, isEmpty);
    // The folders opened last, with the one above them opened first of all.
    memory
        .slot(now, '/p3')
        .keep(
          ProjectFilesPlace(
            folders: ['top', for (var i = 0; i < 60; i++) 'd$i', 'top/last'],
          ),
        );
    expect(memory.slot(now, '/p3').place!.folders, [
      'top',
      for (var i = 12; i < 60; i++) 'd$i',
      'top/last',
    ]);
    final tabs = memory.slot(now, '/p1').place!.tabs;
    expect(tabs, hasLength(ProjectFilesMemory.maxTabs));
    expect(tabs.take(2), ['f0', 'f4']);
  });

  group('the row menu', () {
    late List<String> copied;
    setUp(() => copied = []);

    void clipboard(WidgetTester tester) {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied.add((call.arguments as Map)['text'] as String);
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
    }

    testWidgets('copies the path of files and folders', (tester) async {
      clipboard(tester);
      await open(tester, project(root: r'C:\work\app'));
      await tap(tester, 'files-entry-lib/');
      await tap(tester, 'files-entry-menu-lib/main.dart');
      await tap(tester, 'files-action-copy-path');
      await tap(tester, 'files-entry-menu-lib/');
      expect(_key('files-action-mention'), findsNothing);
      await tap(tester, 'files-action-copy-path');
      expect(copied, [r'C:\work\app\lib\main.dart', r'C:\work\app\lib']);
      expect(
        find.text(V2LocalizationsEn().commonCopiedToClipboard),
        findsOneWidget,
      );
      expect(_key('files-pane-lib/main.dart'), findsNothing);
    });

    testWidgets('adds a file to the chat where there is one', (tester) async {
      final added = <String>[];
      var takes = true;
      bool take(String path) {
        if (takes) added.add(path);
        return takes;
      }

      await open(tester, project(), mention: take);
      await tap(tester, 'files-entry-menu-lib/');
      expect(_key('files-action-mention'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await tap(tester, 'files-entry-menu-README.txt');
      await tap(tester, 'files-action-mention');
      expect(added, ['README.txt']);
      final notice = find.text(V2LocalizationsEn().filesAddedToChat);
      expect(notice, findsOneWidget);
      await tester.pumpAndSettle(const Duration(seconds: 5));
      // The message box stopped taking it while the menu was open.
      await tap(tester, 'files-entry-menu-README.txt');
      takes = false;
      await tap(tester, 'files-action-mention');
      expect(added, ['README.txt']);
      expect(notice, findsNothing);
      await close(tester);

      await open(tester, project());
      await tap(tester, 'files-entry-menu-README.txt');
      expect(_key('files-action-mention'), findsNothing);
      expect(_key('files-action-copy-path'), findsOneWidget);
    });

    for (final platform in [TargetPlatform.android, TargetPlatform.linux]) {
      testWidgets('its button fits the row on $platform', (tester) async {
        await open(tester, project());
        final button = tester.getSize(_key('files-entry-menu-README.txt'));
        final row = tester.getSize(_key('files-entry-README.txt'));
        expect(button.height, lessThanOrEqualTo(row.height));
        if (platform == TargetPlatform.android) {
          expect(button, const Size(48, 48));
          expect(row.height, 48);
        } else {
          expect(row.height, lessThan(48));
        }
      }, variant: TargetPlatformVariant.only(platform));
    }

    for (final (width, scale, locale) in const [
      (360.0, 1.0, 'en'),
      (360.0, 2.0, 'en'),
      (360.0, 2.0, 'fr'),
      (360.0, 2.0, 'ar'),
      (1200.0, 2.0, 'ar'),
    ]) {
      testWidgets('fits $width wide, text $scale, $locale', (tester) async {
        await open(
          tester,
          project(),
          size: Size(width, 740),
          textScale: scale,
          locale: Locale(locale),
          mention: (_) => true,
        );
        final button = tester.getCenter(_key('files-entry-menu-README.txt'));
        final row = tester.getCenter(_key('files-entry-README.txt'));
        expect(button.dx < row.dx, locale == 'ar');
        await tap(tester, 'files-entry-menu-README.txt');
        expect(_key('files-action-mention'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  });

  test('a path is spelled as its server spells it', () {
    expect(projectServerPath('/app', 'lib/a.dart'), '/app/lib/a.dart');
    expect(projectServerPath('/', 'lib/'), '/lib');
    // A name on POSIX may have a backslash.
    expect(projectServerPath('/app', r'a\b.txt'), r'/app/a\b.txt');
    expect(projectServerPath('C:/app', r'lib\a.dart'), 'C:/app/lib/a.dart');
    expect(projectServerPath(r'\\wsl\home\app', 'lib/'), r'\\wsl\home\app\lib');
  });

  test('the composer takes a file as the mention picked from @', () {
    final text = ComposerTextController();
    addTearDown(text.dispose);
    expect(text.mentionFile, isNull);
    final completion = ComposerCompletionController(text);
    expect(text.mentionFile, isNull);
    completion.bind(catalog: _Catalog(), directory: '/app');
    text.value = const TextEditingValue(
      text: 'see now',
      selection: TextSelection.collapsed(offset: 3),
    );
    text.mentionFile!('lib/a.dart');
    expect(text.text, 'see @lib/a.dart now');
    // Right before another mention, and from inside one.
    text.selection = const TextSelection.collapsed(offset: 4);
    text.mentionFile!('lib/b.dart');
    expect(text.text, 'see @lib/b.dart @lib/a.dart now');
    text.selection = const TextSelection.collapsed(offset: 20);
    text.mentionFile!('c');
    expect(text.text, 'see @lib/b.dart @lib/a.dart @c now');
    expect(completion.mentions.map((ref) => ref.target), [
      'lib/b.dart',
      'lib/a.dart',
      'c',
    ]);
    for (final ref in completion.mentions) {
      expect(text.text.substring(ref.start!, ref.end), '@${ref.label}');
      expect(ref.kind.known, MentionKind.file);
    }
    expect(text.paintedMentions, hasLength(3));
    completion.bind(catalog: _Catalog(), directory: '/app', shellMode: true);
    expect(text.mentionFile, isNull);
    completion.bind(directory: '/app');
    expect(text.mentionFile, isNull);
    var held = false;
    final next = ComposerCompletionController(text, held: () => held)
      ..bind(catalog: _Catalog(), directory: '/app');
    final add = text.mentionFile!;
    held = true;
    final before = text.text;
    expect(text.mentionFile, isNull);
    expect(add('d'), isFalse);
    expect(insertProjectFileSnippetIntoDraft(text, 'snippet'), isFalse);
    expect(text.text, before);
    held = false;
    expect(add('d'), isTrue);
    completion.dispose();
    expect(text.fileMentions, next);
    next.dispose();
    expect(text.fileMentions, isNull);
  });
}

/// A project whose listings in [lists] wait for their completer.
final class _Slow extends ProjectFake {
  _Slow(super.files);
  final lists = <String, Completer<void>>{};
  @override
  ProjectFileRead<List<FileEntry>> list({String? path}) {
    final read = super.list(path: path);
    final held = lists[path];
    return held == null ? read : FakeRead(held.future.then((_) => read.result));
  }
}

final class _Catalog implements SessionComposerCatalog {
  @override
  Map<String, Capability> composerCapabilities({String? connectedVersion}) => {
    ComposerCapabilities.mentionFiles: Capability(
      support: const OpenValue.known(Support.native),
      verified: true,
    ),
  };
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
