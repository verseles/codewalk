import 'dart:async';
import 'dart:convert';

import 'package:codewalk/features/files/project_file_text.dart';
import 'package:codewalk/features/files/project_files_controller.dart';
import 'package:codewalk/features/files/project_files_page.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations_en.dart';
import 'package:codewalk/shared/rendering/file_path_detector.dart';
import 'package:codewalk/shared/rendering/file_path_markdown.dart';
import 'package:codewalk/shared/rendering/markdown_content.dart';
import 'package:codewalk/shared/sessions/session_project_files.dart';
import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:simple_icons/simple_icons.dart';

const _host = HostId('host-a');

final class _Read<T> implements ProjectFileRead<T> {
  _Read(this.result);
  @override
  final Future<T> result;
  bool cancelled = false;
  @override
  void cancel() => cancelled = true;
}

/// An in-memory project: folders map to their child paths, files to bytes.
final class FakeFiles implements ProjectFiles {
  FakeFiles({this.canFind = true, this.root = '/app'});
  final folders = <String?, List<(String, FileKind)>>{};
  final contents = <String, List<int>>{};
  final failing = <String>{};
  final failingReads = <String>{};
  final reads = <String>[];
  final lists = <String?>[];
  final finds = <String>[];
  @override
  final bool canFind;
  @override
  final String root;

  FileEntry _entry((String, FileKind) row) => FileEntry(
    ref: FileRef(project: ProjectRef(_host, root), path: row.$1),
    kind: OpenValue.known(row.$2),
  );

  @override
  ProjectFileRead<List<FileEntry>> list({String? path}) {
    lists.add(path);
    if (failing.contains(path ?? '')) {
      return _Read(
        Future.error(
          const ProjectFileException(ProjectFileFailure.unavailable),
        ),
      );
    }
    return _Read(
      Future.value([for (final r in folders[path] ?? []) _entry(r)]),
    );
  }

  @override
  ProjectFileRead<List<FileEntry>> find(String query) {
    finds.add(query);
    final all = [
      for (final rows in folders.values)
        for (final r in rows)
          if (r.$1.contains(query)) _entry(r),
    ];
    return _Read(Future.value(all));
  }

  @override
  ProjectFileRead<ProjectFileBytes> read(String path, {required int maxBytes}) {
    reads.add(path);
    if (failingReads.contains(path)) {
      return _Read(
        Future.error(const ProjectFileException(ProjectFileFailure.stale)),
      );
    }
    final bytes = contents[path];
    if (bytes == null) {
      return _Read(
        Future.error(const ProjectFileException(ProjectFileFailure.notFound)),
      );
    }
    if (bytes.length > maxBytes) {
      return _Read(
        Future.error(const ProjectFileException(ProjectFileFailure.tooLarge)),
      );
    }
    return _Read(
      Future.value(ProjectFileBytes(bytes: Uint8List.fromList(bytes))),
    );
  }
}

FakeFiles project() => FakeFiles()
  ..folders[null] = [('lib/', FileKind.directory), ('README.md', FileKind.file)]
  ..folders['lib'] = [('lib/main.dart', FileKind.file)]
  ..contents['README.md'] = utf8.encode('# Hello')
  ..contents['lib/main.dart'] = utf8.encode('void main() {}\n')
  ..contents['logo.png'] = [0x89, 0x50, 0x4e, 0x47, 0, 1, 2];

/// Reads answered only when a test completes them.
final class DeferredFiles extends FakeFiles {
  final pending = <String, Completer<ProjectFileBytes>>{};
  final cancelled = <String>[];

  @override
  ProjectFileRead<ProjectFileBytes> read(String path, {required int maxBytes}) {
    reads.add(path);
    final completer = pending[path] = Completer<ProjectFileBytes>();
    return _CancelRead(completer.future, () => cancelled.add(path));
  }

  void answer(String path, String text) => pending[path]!.complete(
    ProjectFileBytes(bytes: Uint8List.fromList(utf8.encode(text))),
  );
}

final class _CancelRead<T> implements ProjectFileRead<T> {
  _CancelRead(this.result, this._onCancel);
  @override
  final Future<T> result;
  final void Function() _onCancel;
  @override
  void cancel() => _onCancel();
}

/// The session a browser belongs to: [files] until it moves.
final class FakeOwner extends ChangeNotifier {
  FakeOwner(this.files);
  ProjectFiles? files;
  void reconnect(ProjectFiles? next) {
    files = next;
    notifyListeners();
  }
}

Widget host(
  Widget child, {
  Size size = const Size(1200, 800),
  Locale? locale,
}) => MediaQuery(
  data: MediaQueryData(size: size),
  child: MaterialApp(
    locale: locale,
    localizationsDelegates: V2Localizations.localizationsDelegates,
    supportedLocales: V2Localizations.supportedLocales,
    home: Scaffold(body: child),
  ),
);

void main() {
  group('ProjectFileText', () {
    test('text, empty, binary and unknown encodings', () {
      ProjectFileText decode(List<int> bytes, [String path = 'a.dart']) =>
          ProjectFileText.decode(path, Uint8List.fromList(bytes));
      final dart = decode(utf8.encode('﻿void main() {}'));
      expect(dart.kind, ProjectFileTextKind.text);
      expect(dart.text, 'void main() {}');
      expect(dart.language, 'dart');
      expect(decode(const []).kind, ProjectFileTextKind.empty);
      expect(
        decode(const [0x89, 0x50, 0x4e, 0x47]).kind,
        ProjectFileTextKind.binary,
      );
      expect(decode(const [0x61, 0, 0x62]).kind, ProjectFileTextKind.binary);
      expect(
        decode(const [0xc3, 0x28]).kind,
        ProjectFileTextKind.unknownEncoding,
      );
      expect(decode(utf8.encode('x'), 'notes.unknownext').language, isNull);
    });

    test('long files are cut and say so', () {
      final many = List.filled(ProjectFileText.maxLines + 5, 'x').join('\n');
      final text = ProjectFileText.decode('a.txt', utf8.encode(many));
      expect(text.lineCount, ProjectFileText.maxLines);
      expect(text.truncated, isTrue);
      final wide = 'y' * (ProjectFileText.maxLineLength + 1);
      final line = ProjectFileText.decode('a.txt', utf8.encode(wide));
      expect(line.text.length, ProjectFileText.maxLineLength);
      expect(line.truncated, isTrue);
    });
  });

  group('ProjectFileText bounds', () {
    test('a cut never keeps half of a surrogate pair', () {
      final line = '${'a' * (ProjectFileText.maxLineLength - 1)}😀tail';
      final text = ProjectFileText.decode('a.txt', utf8.encode(line));
      expect(text.truncated, isTrue);
      expect(text.text, 'a' * (ProjectFileText.maxLineLength - 1));
    });

    test('a NUL anywhere in the read makes it binary', () {
      final bytes = [...List.filled(20000, 0x61), 0, 0x62];
      expect(
        ProjectFileText.decode('a.txt', Uint8List.fromList(bytes)).kind,
        ProjectFileTextKind.binary,
      );
    });
  });

  group('ProjectFilesController', () {
    test('reads folders lazily and retries one that failed', () async {
      final files = project()..failing.add('lib');
      final controller = ProjectFilesController(files)..start();
      await pumpEventQueue();
      expect(controller.folder(null).entries!.map((e) => e.ref.path), [
        'lib/',
        'README.md',
      ]);
      controller.toggle('lib/');
      await pumpEventQueue();
      expect(controller.folder('lib').failure, ProjectFileFailure.unavailable);
      files.failing.clear();
      controller.retry('lib');
      await pumpEventQueue();
      expect(
        controller.folder('lib').entries!.single.ref.path,
        'lib/main.dart',
      );
      controller.dispose();
    });

    test('a replaced or closed read changes nothing', () async {
      final files = DeferredFiles()..folders[null] = [];
      final controller = ProjectFilesController(files)..start();
      await pumpEventQueue();
      controller.open('a.txt');
      controller.open('b.txt');
      expect(files.cancelled, ['a.txt']);
      files.answer('a.txt', 'old');
      await pumpEventQueue();
      expect(controller.file!.path, 'b.txt');
      expect(controller.file!.loading, isTrue);
      files.answer('b.txt', 'new');
      await pumpEventQueue();
      expect(controller.file!.text!.text, 'new');

      controller.open('c.txt');
      var notified = 0;
      controller.addListener(() => notified++);
      controller.dispose();
      expect(files.cancelled, ['a.txt', 'c.txt']);
      files.answer('c.txt', 'late');
      await pumpEventQueue();
      expect(notified, 0);
    });

    test('a folder found by name opens in the tree', () async {
      final files = project()
        ..folders['lib/src'] = [('lib/src/a.dart', FileKind.file)];
      final controller = ProjectFilesController(
        files,
        searchDelay: Duration.zero,
      )..start();
      controller.search('src');
      await Future<void>.delayed(Duration.zero);
      await pumpEventQueue();
      controller.reveal('lib/src/');
      await pumpEventQueue();
      expect(controller.query, isEmpty);
      expect(controller.expanded('lib'), isTrue);
      expect(controller.expanded('lib/src'), isTrue);
      expect(
        controller.folder('lib/src').entries!.single.ref.path,
        'lib/src/a.dart',
      );
      controller.dispose();
    });

    test('a deep reveal reads one folder at a time', () async {
      final files = FakeFiles()
        ..folders[null] = [('a/', FileKind.directory)]
        ..folders['a'] = [('a/b/', FileKind.directory)]
        ..folders['a/b'] = [('a/b/c/', FileKind.directory)]
        ..folders['a/b/c'] = [];
      final controller = ProjectFilesController(files);
      controller.reveal('a/b/c/');
      expect(files.lists, ['a']);
      await pumpEventQueue();
      expect(files.lists, ['a', 'a/b', 'a/b/c']);
      expect(controller.revealed('a/b/c'), isTrue);
      controller.dispose();
    });

    test('a file revealed from outside opens only the folders above', () async {
      final files = FakeFiles()
        ..folders[null] = [('a/', FileKind.directory)]
        ..folders['a'] = [('a/b/', FileKind.directory)]
        ..folders['a/b'] = [('a/b/c.dart', FileKind.file)];
      final controller = ProjectFilesController(files)..start();
      controller.reveal('a/b/c.dart', file: true);
      await pumpEventQueue();
      expect(files.lists, [null, 'a', 'a/b']);
      expect(controller.expanded('a/b'), isTrue);
      expect(controller.expanded('a/b/c.dart'), isFalse);
      expect(controller.revealed('a/b/c.dart'), isTrue);
      controller.forgetRevealedFile();
      expect(controller.revealed('a/b/c.dart'), isFalse);
      // A folder from Quick Open keeps its mark when a file opens.
      controller.reveal('a/b/');
      controller.forgetRevealedFile();
      expect(controller.revealed('a/b'), isTrue);
      controller.dispose();
    });

    test(
      'a reveal waits for a root that failed and follows its retry',
      () async {
        final files = FakeFiles()
          ..folders[null] = [('a/', FileKind.directory)]
          ..folders['a'] = [('a/b.dart', FileKind.file)]
          ..failing.add('');
        final controller = ProjectFilesController(files)..start();
        controller.reveal('a/b.dart', file: true);
        await pumpEventQueue();
        // Nothing below a root that could not be listed is read.
        expect(files.lists, [null]);
        files.failing.clear();
        controller.retry(null);
        await pumpEventQueue();
        expect(files.lists, [null, null, 'a']);
        expect(controller.revealed('a/b.dart'), isTrue);
        controller.dispose();
      },
    );

    test('on Windows a reveal follows the listed case of each name', () async {
      final files = FakeFiles(root: r'C:\app')
        ..folders[null] = [('Lib/', FileKind.directory)]
        ..folders['Lib'] = [('Lib/Src/', FileKind.directory)]
        ..folders['Lib/Src'] = [('Lib/Src/Main.dart', FileKind.file)];
      final controller = ProjectFilesController(files)..start();
      controller.reveal('lib/src/main.dart', file: true);
      await pumpEventQueue();
      expect(files.lists, [null, 'Lib', 'Lib/Src']);
      expect(controller.expanded('Lib/Src'), isTrue);
      expect(controller.revealed('Lib/Src/Main.dart'), isTrue);
      controller.dispose();
    });

    test('a refresh reads the root and the open folders again', () async {
      final files = FakeFiles()
        ..folders[null] = [('a/', FileKind.directory)]
        ..folders['a'] = [('a/x.dart', FileKind.file)];
      final controller = ProjectFilesController(files)..start();
      await pumpEventQueue();
      controller.toggle('a/');
      await pumpEventQueue();
      files.folders['a'] = [
        ('a/x.dart', FileKind.file),
        ('a/y.dart', FileKind.file),
      ];
      controller.refresh();
      await pumpEventQueue();
      expect(files.lists, [null, 'a', null, 'a']);
      expect(controller.expanded('a'), isTrue);
      expect(controller.folder('a').entries, hasLength(2));
      controller.dispose();
    });

    test('a refresh keeps the rows and reads one folder at a time', () async {
      final files = FakeFiles()
        ..folders[null] = [('a/', FileKind.directory)]
        ..folders['a'] = [('a/x.dart', FileKind.file)];
      final controller = ProjectFilesController(files)..start();
      await pumpEventQueue();
      controller.toggle('a/');
      await pumpEventQueue();
      controller.refresh();
      // The root goes first, and every row stays on screen meanwhile.
      expect(files.lists, [null, 'a', null]);
      expect(controller.folder(null).loading, isTrue);
      expect(controller.folder(null).entries, hasLength(1));
      expect(controller.folder('a').entries, hasLength(1));
      await pumpEventQueue();
      expect(files.lists, [null, 'a', null, 'a']);
      controller.dispose();
    });

    test('a refresh reads a closed folder again when it opens', () async {
      final files = FakeFiles()
        ..folders[null] = [('a/', FileKind.directory)]
        ..folders['a'] = [('a/x.dart', FileKind.file)];
      final controller = ProjectFilesController(files)..start();
      await pumpEventQueue();
      controller
        ..toggle('a/')
        ..toggle('a/');
      await pumpEventQueue();
      files.folders['a'] = [('a/y.dart', FileKind.file)];
      controller.refresh();
      await pumpEventQueue();
      expect(files.lists, [null, 'a', null]);
      controller.toggle('a/');
      await pumpEventQueue();
      expect(files.lists, [null, 'a', null, 'a']);
      expect(controller.folder('a').entries!.single.ref.path, 'a/y.dart');
      controller.dispose();
    });

    test('a folder closed during a refresh is read when it reopens', () async {
      final files = FakeFiles()
        ..folders[null] = [('a/', FileKind.directory)]
        ..folders['a'] = [('a/x.dart', FileKind.file)];
      final controller = ProjectFilesController(files)..start();
      await pumpEventQueue();
      controller.toggle('a/');
      await pumpEventQueue();
      files.folders['a'] = [('a/y.dart', FileKind.file)];
      controller
        ..refresh()
        // Closed before the refresh reached it.
        ..toggle('a/');
      await pumpEventQueue();
      expect(files.lists, [null, 'a', null]);
      controller.toggle('a/');
      await pumpEventQueue();
      expect(files.lists, [null, 'a', null, 'a']);
      expect(controller.folder('a').entries!.single.ref.path, 'a/y.dart');
      controller.dispose();
    });

    test('a file under more folders than any tree is not revealed', () async {
      final files = FakeFiles()..folders[null] = [];
      final controller = ProjectFilesController(files)..start();
      await pumpEventQueue();
      String path(int folders) =>
          [for (var i = 0; i < folders; i++) 'd', 'f.dart'].join('/');
      final deep = path(ProjectFilesController.maxRevealDepth + 1);
      controller.reveal(deep, file: true);
      await pumpEventQueue();
      expect(controller.revealed(deep), isFalse);
      expect(controller.expanded('d'), isFalse);
      // The limit counts the folders, and a listed folder has none.
      final edge = path(ProjectFilesController.maxRevealDepth);
      controller.reveal(edge, file: true);
      expect(controller.revealed(edge), isTrue);
      final folder = '${path(ProjectFilesController.maxRevealDepth + 4)}/';
      controller.reveal(folder);
      expect(controller.revealed(folder), isTrue);
      expect(controller.revealedIsFile, isFalse);
      controller.dispose();
    });

    test('a retried ancestor goes on to the folders opened below it', () async {
      final files = FakeFiles()
        ..folders[null] = [('a/', FileKind.directory)]
        ..folders['a'] = [('a/b/', FileKind.directory)]
        ..folders['a/b'] = []
        ..failing.add('a');
      final controller = ProjectFilesController(files);
      controller.reveal('a/b/');
      await pumpEventQueue();
      expect(controller.folder('a').failure, isNotNull);
      expect(files.lists, ['a']);
      files.failing.clear();
      controller.retry('a');
      await pumpEventQueue();
      expect(files.lists, ['a', 'a', 'a/b']);
      expect(controller.folder('a/b').entries, isEmpty);
      controller.dispose();
    });

    test('two folders revealed under an unread parent are both read', () async {
      final files = FakeFiles()
        ..folders[null] = [('x/', FileKind.directory)]
        ..folders['x'] = [
          ('x/a/', FileKind.directory),
          ('x/b/', FileKind.directory),
        ]
        ..folders['x/a'] = []
        ..folders['x/b'] = [];
      final controller = ProjectFilesController(files)..start();
      controller.reveal('x/a/');
      controller.reveal('x/b/');
      await pumpEventQueue();
      expect(controller.folder('x/a').entries, isEmpty);
      expect(controller.folder('x/b').entries, isEmpty);
      controller.dispose();
    });

    test('the folder revealed last is read before older ones', () async {
      final files = FakeFiles()
        ..folders[null] = [('p/', FileKind.directory)]
        ..folders['p'] = [
          ('p/old/', FileKind.directory),
          ('p/q/', FileKind.directory),
        ]
        ..folders['p/old'] = []
        ..folders['p/q'] = []
        ..failing.add('p');
      final controller = ProjectFilesController(files)..start();
      await pumpEventQueue();
      controller.reveal('p/old/');
      await pumpEventQueue();
      expect(controller.folder('p').failure, isNotNull);
      files.failing.clear();
      controller.reveal('p/q/');
      await pumpEventQueue();
      expect(files.lists, [null, 'p', 'p', 'p/q', 'p/old']);
      controller.dispose();
    });

    test('a failed sibling does not stop the others', () async {
      final files = FakeFiles()
        ..folders[null] = [('a/', FileKind.directory)]
        ..folders['a'] = [
          ('a/b/', FileKind.directory),
          ('a/c/', FileKind.directory),
        ]
        ..folders['a/b'] = []
        ..failing.add('a/c');
      final controller = ProjectFilesController(files)..start();
      controller.reveal('a/b/');
      controller.reveal('a/c/');
      await pumpEventQueue();
      expect(controller.folder('a/c').failure, isNotNull);
      expect(controller.folder('a/b').entries, isEmpty);
      controller.dispose();
    });

    test('backslash separates names only on a Windows root', () {
      expect(projectFileName(r'a\b.txt'), r'a\b.txt');
      expect(projectFileName(r'src\x.cs', windows: true), 'x.cs');
      expect(projectFileName('lib/', windows: false), 'lib');
    });

    test('a newer search replaces an older one', () async {
      final controller = ProjectFilesController(
        project(),
        searchDelay: Duration.zero,
      );
      controller.search('ma');
      controller.search('main');
      await Future<void>.delayed(Duration.zero);
      await pumpEventQueue();
      expect(controller.results!.single.ref.path, 'lib/main.dart');
      controller.search('');
      expect(controller.results, isNull);
      controller.dispose();
    });
  });

  test('answer paths resolve inside the project only', () {
    expect(projectRelativePath('/app', 'lib/main.dart'), 'lib/main.dart');
    expect(projectRelativePath('/app', './lib/a.dart'), 'lib/a.dart');
    expect(projectRelativePath('/app', '/app/lib/a.dart'), 'lib/a.dart');
    expect(projectRelativePath('/app/', '/app/lib/a.dart'), 'lib/a.dart');
    expect(projectRelativePath('/app', '/apple/a.dart'), isNull);
    expect(projectRelativePath('/app', '/etc/passwd'), isNull);
    expect(projectRelativePath('/app', '/app'), isNull);
    expect(
      projectRelativePath(r'C:\Work\App', r'c:\work\app\src\x.cs'),
      'src/x.cs',
    );
    expect(projectRelativePath(r'C:\Work\App', r'D:\other\x.cs'), isNull);
    for (final outside in [
      '../other/x.dart',
      '~/notes/a.md',
      'lib/../x.dart',
      '/app/lib/../x.dart',
      './',
    ]) {
      expect(projectRelativePath('/app', outside), isNull, reason: outside);
    }
    expect(projectRelativePath(r'C:\App', r'src\x.cs'), 'src/x.cs');
    expect(projectRelativePath(r'C:\App', r'..\x.cs'), isNull);
    expect(projectRelativePath(r'C:\App', r'.. \x.cs'), isNull);
    expect(projectRelativePath(r'C:\App', r'src\...\x.cs'), isNull);
    expect(projectRelativePath('/app', r'C:\work\app\x.cs'), isNull);
    // A drive root is a project root like any other (#573): one relative
    // path per file, with no doubled separator and no repeated drive.
    for (final root in [r'C:\', 'C:/']) {
      expect(projectRelativePath(root, r'C:\x.cs'), 'x.cs', reason: root);
      expect(projectRelativePath(root, 'c:/src/x.cs'), 'src/x.cs');
      expect(projectRelativePath(root, r'src\x.cs'), 'src/x.cs');
      expect(projectRelativePath(root, r'D:\x.cs'), isNull);
      expect(projectRelativePath(root, r'C:\'), isNull);
    }
    expect(projectRelativePath('/app', r'\\server\share\x.cs'), isNull);
    expect(projectFileLanguage(r'notes\Dockerfile'), isNull);
    expect(projectFileLanguage('Dockerfile'), 'dockerfile');
  });

  test('halt drops reads and the pending search', () async {
    final files = DeferredFiles()..folders[null] = [];
    final controller = ProjectFilesController(files)..start();
    controller.open('a.txt');
    controller.search('x');
    controller.halt();
    expect(files.cancelled, ['a.txt']);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(files.finds, isEmpty);
    controller.dispose();
  });

  test('the relay follows the lease and fails stale without one', () async {
    ProjectFiles? lease = project();
    final relay = ProjectFilesRelay('/app', () => lease);
    final bytes = await relay.read('README.md', maxBytes: 100).result;
    expect(utf8.decode(bytes.bytes), '# Hello');
    lease = null;
    await expectLater(
      relay.list().result,
      throwsA(
        isA<ProjectFileException>().having(
          (e) => e.failure,
          'failure',
          ProjectFileFailure.stale,
        ),
      ),
    );
    expect(relay.canFind, isTrue);
  });

  testWidgets('a path the project cannot open reads as text', (tester) async {
    final opened = <String>[];
    Widget body(String? root) => host(
      FileLinkScope(
        root: root,
        child: MarkdownContent(
          source: 'See /app/lib/a.dart and `/etc/x.json` and lib/b.dart',
          onFile: (file) => opened.add(file.path),
        ),
      ),
    );
    await tester.pumpWidget(body('/app'));
    await tester.pumpAndSettle();
    expect(find.byType(FilePathLink), findsNWidgets(2));
    await tester.tap(find.byType(FilePathLink).first);
    expect(opened, ['/app/lib/a.dart']);
    await tester.pumpWidget(body(null));
    await tester.pumpAndSettle();
    expect(find.byType(FilePathLink), findsNothing);
    expect(find.textContaining('/etc/x.json', findRichText: true), findsOne);
    // Outside a scope, as before: relative paths link, absolute ones do not.
    await tester.pumpWidget(
      host(
        MarkdownContent(
          source: 'See /app/lib/a.dart and `/etc/x.json` and lib/b.dart',
          onFile: (file) => opened.add(file.path),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(FilePathLink), findsOneWidget);
    // In a scope, a body that cannot open anything shows no links.
    await tester.pumpWidget(
      host(
        const FileLinkScope(
          root: '/app',
          child: MarkdownContent(source: 'See /app/lib/a.dart and lib/b.dart'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(FilePathLink), findsNothing);
    // A project that becomes known turns its absolute paths into links.
    Widget only(String? root) => host(
      FileLinkScope(
        root: root,
        child: MarkdownContent(
          source: 'Only /app/lib/a.dart here',
          onFile: (file) => opened.add(file.path),
        ),
      ),
    );
    await tester.pumpWidget(only(null));
    await tester.pumpAndSettle();
    expect(find.byType(FilePathLink), findsNothing);
    await tester.pumpWidget(only('/app'));
    await tester.pumpAndSettle();
    expect(find.byType(FilePathLink), findsOneWidget);
  });

  test('POSIX absolute paths are links, URLs are not', () {
    const text = 'See /app/lib/main.dart:3 and https://x.dev/a/b.dart';
    final found = FilePathDetector().detect(text, absolute: true);
    expect(found.map((m) => m.path), ['/app/lib/main.dart']);
    expect(found.single.lineNumber, 3);
    expect(FilePathDetector().detect(text), isEmpty);
  });

  group('ProjectFilesView', () {
    testWidgets('wide: tree beside the file shown', (tester) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final files = project();
      await tester.pumpWidget(host(ProjectFilesView(files: files)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('files-entry-lib/')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('files-entry-lib/main.dart')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('files-viewer')), findsOneWidget);
      expect(
        find.byKey(const PageStorageKey<String>('files-tree')),
        findsOneWidget,
      );
      expect(
        find.textContaining('void main()', findRichText: true),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('each file shows its type icon, folders keep theirs', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final files = project()
        ..folders[null] = [
          ('lib/', FileKind.directory),
          ('notes.txt', FileKind.file),
          ('package.json', FileKind.file),
          ('README.md', FileKind.file),
        ];
      await tester.pumpWidget(
        host(ProjectFilesView(files: files, initialFile: 'lib/main.dart')),
      );
      await tester.pumpAndSettle();
      IconData? leading(String path) =>
          (tester
                      .widget<ListTile>(
                        find.byKey(ValueKey('files-entry-$path')),
                      )
                      .leading!
                  as Icon)
              .icon;
      IconData? icon(String key) =>
          tester.widget<Icon>(find.byKey(ValueKey(key))).icon;
      expect(leading('lib/'), Symbols.folder_open);
      expect(leading('lib/main.dart'), SimpleIcons.dart);
      expect(leading('package.json'), SimpleIcons.npm);
      expect(leading('README.md'), SimpleIcons.markdown);
      expect(leading('notes.txt'), Symbols.description);
      expect(icon('files-tab-icon'), SimpleIcons.dart);

      await tester.tap(find.byKey(const ValueKey('files-entry-README.md')));
      await tester.pumpAndSettle();
      expect(icon('files-tab-icon-README.md'), SimpleIcons.markdown);
      expect(icon('files-tab-icon-lib/main.dart'), SimpleIcons.dart);
    });

    testWidgets('compact: the file replaces the tree until back', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final files = project();
      await tester.pumpWidget(
        host(ProjectFilesView(files: files), size: const Size(400, 800)),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('files-entry-README.md')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const PageStorageKey<String>('files-tree')),
        findsNothing,
      );
      await tester.tap(find.byKey(const ValueKey('files-back')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const PageStorageKey<String>('files-tree')),
        findsOneWidget,
      );
    });

    testWidgets('binary, missing and too large files explain themselves', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final files = project()
        ..folders[null] = [
          ('logo.png', FileKind.file),
          ('data.bin', FileKind.file),
          ('gone.txt', FileKind.file),
          ('big.log', FileKind.file),
        ]
        ..contents['data.bin'] = [1, 0, 2]
        ..contents['big.log'] = List.filled(ProjectFileText.maxBytes + 1, 0x61);
      await tester.pumpWidget(host(ProjectFilesView(files: files)));
      await tester.pumpAndSettle();
      final l = V2LocalizationsEn();
      for (final (name, text) in [
        // Named a picture, but no whole signature of one.
        ('logo.png', l.filesBinary),
        ('data.bin', l.filesBinary),
        ('gone.txt', l.filesNotFound),
        ('big.log', l.filesTooLarge),
      ]) {
        await tester.tap(find.byKey(ValueKey('files-entry-$name')));
        await tester.pumpAndSettle();
        expect(find.text(text), findsOneWidget, reason: name);
      }
    });

    testWidgets('a file an answer names opens at once', (tester) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final files = project();
      await tester.pumpWidget(
        host(ProjectFilesView(files: files, initialFile: 'lib/main.dart')),
      );
      await tester.pumpAndSettle();
      expect(files.reads, ['lib/main.dart']);
      expect(find.byKey(const ValueKey('files-viewer')), findsOneWidget);
    });

    FakeFiles deepProject() {
      final files = FakeFiles()
        ..folders[null] = [
          for (var i = 0; i < 60; i++)
            ('d${i.toString().padLeft(2, '0')}/', FileKind.directory),
          ('src/', FileKind.directory),
        ]
        ..folders['src'] = [
          ('src/app/', FileKind.directory),
          ('src/z.txt', FileKind.file),
        ]
        ..folders['src/app'] = [
          ('src/app/main.dart', FileKind.file),
          ('src/app/other.dart', FileKind.file),
        ]
        ..contents['src/app/main.dart'] = utf8.encode('void main() {}\n')
        ..contents['src/app/other.dart'] = utf8.encode('// other\n');
      return files;
    }

    void expectInTree(WidgetTester tester, Finder row) {
      expect(row, findsOneWidget);
      final tree = tester.getRect(
        find.byKey(const PageStorageKey<String>('files-tree')),
      );
      final rect = tester.getRect(row);
      expect(rect.top >= tree.top && rect.bottom <= tree.bottom, isTrue);
    }

    testWidgets('a file an answer names is revealed in the tree', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final files = deepProject();
      await tester.pumpWidget(
        host(ProjectFilesView(files: files, initialFile: 'src/app/main.dart')),
      );
      await tester.pumpAndSettle();
      expect(files.lists, [null, 'src', 'src/app']);
      final row = find.byKey(const ValueKey('files-entry-src/app/main.dart'));
      expectInTree(tester, row);
      expect(tester.widget<ListTile>(row).selected, isTrue);
      expect(find.byKey(const ValueKey('files-viewer')), findsOneWidget);

      // Another file opened from the tree takes the mark.
      await tester.tap(
        find.byKey(const ValueKey('files-entry-src/app/other.dart')),
      );
      await tester.pumpAndSettle();
      expect(tester.widget<ListTile>(row).selected, isFalse);
    });

    testWidgets('compact: the file opened from outside is revealed on Back', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        host(
          ProjectFilesView(
            files: deepProject(),
            initialFile: 'src/app/main.dart',
          ),
          size: const Size(400, 800),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const PageStorageKey<String>('files-tree')),
        findsNothing,
      );
      await tester.tap(find.byKey(const ValueKey('files-back')));
      await tester.pumpAndSettle();
      final row = find.byKey(const ValueKey('files-entry-src/app/main.dart'));
      expectInTree(tester, row);
      expect(tester.widget<ListTile>(row).selected, isTrue);
    });

    testWidgets('a revealed file that is gone leaves its folders open', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final files = deepProject();
      await tester.pumpWidget(
        host(ProjectFilesView(files: files, initialFile: 'src/gone.dart')),
      );
      await tester.pumpAndSettle();
      expect(files.lists, [null, 'src']);
      expect(find.text(V2LocalizationsEn().filesNotFound), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    Future<void> openDialog(
      WidgetTester tester,
      ProjectFiles files, {
      Size size = const Size(1200, 800),
      FakeOwner? owner,
      String? file,
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        host(
          Builder(
            builder: (context) => TextButton(
              onPressed: () => showProjectFiles(
                context,
                files,
                owner: owner,
                current: owner == null ? null : () => owner.files,
                file: file,
              ),
              child: const Text('open'),
            ),
          ),
          size: size,
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    testWidgets('Escape closes the browser with nothing focused', (
      tester,
    ) async {
      await openDialog(tester, project());
      expect(find.byType(ProjectFilesView), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(ProjectFilesView), findsNothing);
    });

    testWidgets('compact: Back leaves the file before the browser', (
      tester,
    ) async {
      await openDialog(
        tester,
        project(),
        size: const Size(400, 800),
        file: 'README.md',
      );
      expect(find.byKey(const ValueKey('files-viewer')), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('files-viewer')), findsNothing);
      expect(
        find.byKey(const PageStorageKey<String>('files-tree')),
        findsOneWidget,
      );
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(ProjectFilesView), findsNothing);
    });

    testWidgets('compact: searching while a file is shown shows results', (
      tester,
    ) async {
      await openDialog(
        tester,
        project(),
        size: const Size(400, 800),
        file: 'README.md',
      );
      await tester.enterText(
        find.byKey(const ValueKey('files-search')),
        'main',
      );
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('files-viewer')), findsNothing);
      expect(
        find.byKey(const PageStorageKey<String>('files-results-main')),
        findsOneWidget,
      );
    });

    testWidgets('a folder in Quick Open is shown in the tree', (tester) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(host(ProjectFilesView(files: project())));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('files-search')), 'li');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('files-entry-lib/')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const PageStorageKey<String>('files-tree')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('files-entry-lib/main.dart')),
        findsOneWidget,
      );
      final field = tester.widget<TextField>(
        find.byKey(const ValueKey('files-search')),
      );
      expect(field.controller!.text, isEmpty);
      expect(
        tester
            .widget<ListTile>(find.byKey(const ValueKey('files-entry-lib/')))
            .selected,
        isTrue,
      );
    });

    testWidgets('a folder found far down a long tree is scrolled to', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final files = FakeFiles()
        ..folders[null] = [
          for (var i = 0; i < 150; i++)
            ('d${i.toString().padLeft(3, '0')}/', FileKind.directory),
        ];
      await tester.pumpWidget(host(ProjectFilesView(files: files)));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('files-search')),
        'd149',
      );
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('files-entry-d149/')));
      await tester.pumpAndSettle();
      final row = find.byKey(const ValueKey('files-entry-d149/'));
      expect(row, findsOneWidget);
      final tree = tester.getRect(
        find.byKey(const PageStorageKey<String>('files-tree')),
      );
      final rect = tester.getRect(row);
      expect(rect.top >= tree.top && rect.bottom <= tree.bottom, isTrue);
    });

    testWidgets('going elsewhere in the app closes the browser', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final router = GoRouter(
        initialLocation: '/a',
        routes: [
          ShellRoute(
            builder: (context, state, child) => Scaffold(body: child),
            routes: [
              GoRoute(
                path: '/a',
                builder: (context, state) => TextButton(
                  onPressed: () => showProjectFiles(context, project()),
                  child: const Text('open'),
                ),
              ),
              GoRoute(path: '/b', builder: (context, state) => const Text('b')),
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
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.byType(ProjectFilesView), findsOneWidget);
      router.go('/b');
      await tester.pumpAndSettle();
      expect(find.byType(ProjectFilesView), findsNothing);
      expect(find.text('b'), findsOneWidget);
    });

    testWidgets('a folder past rows of other heights is scrolled to', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final files = FakeFiles()
        ..folders[null] = [
          for (var i = 0; i < 80; i++)
            ('e${i.toString().padLeft(2, '0')}/', FileKind.directory),
          ('z/', FileKind.directory),
        ];
      for (var i = 0; i < 80; i++) {
        files.folders['e${i.toString().padLeft(2, '0')}'] = [];
      }
      await tester.pumpWidget(host(ProjectFilesView(files: files)));
      await tester.pumpAndSettle();
      // Opened empty folders add shorter notice rows near the top.
      for (var i = 0; i < 6; i++) {
        await tester.tap(find.byKey(ValueKey('files-entry-e0$i/')));
        await tester.pumpAndSettle();
      }
      await tester.enterText(find.byKey(const ValueKey('files-search')), 'z');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('files-entry-z/')));
      await tester.pumpAndSettle();
      final row = find.byKey(const ValueKey('files-entry-z/'));
      expect(row, findsOneWidget);
      final tree = tester.getRect(
        find.byKey(const PageStorageKey<String>('files-tree')),
      );
      final rect = tester.getRect(row);
      expect(rect.top >= tree.top && rect.bottom <= tree.bottom, isTrue);
    });

    testWidgets('a folder in the middle of a long tree is scrolled to', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final files = FakeFiles()
        ..folders[null] = [
          for (var i = 0; i < 80; i++)
            ('e${i.toString().padLeft(2, '0')}/', FileKind.directory),
          ('z/', FileKind.directory),
        ];
      for (var i = 0; i < 80; i++) {
        files.folders['e${i.toString().padLeft(2, '0')}'] = [];
      }
      await tester.pumpWidget(host(ProjectFilesView(files: files)));
      await tester.pumpAndSettle();
      // Opened empty folders add shorter notice rows near the top.
      for (var i = 0; i < 6; i++) {
        await tester.tap(find.byKey(ValueKey('files-entry-e0$i/')));
        await tester.pumpAndSettle();
      }
      await tester.enterText(find.byKey(const ValueKey('files-search')), 'e47');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('files-entry-e47/')));
      await tester.pumpAndSettle();
      final row = find.byKey(const ValueKey('files-entry-e47/'));
      expect(row, findsOneWidget);
      final tree = tester.getRect(
        find.byKey(const PageStorageKey<String>('files-tree')),
      );
      final rect = tester.getRect(row);
      expect(rect.top >= tree.top && rect.bottom <= tree.bottom, isTrue);
    });

    testWidgets('a file whose read may pass offers Retry', (tester) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final files = project()..failingReads.add('README.md');
      await tester.pumpWidget(
        host(ProjectFilesView(files: files, initialFile: 'README.md')),
      );
      await tester.pumpAndSettle();
      files.failingReads.clear();
      await tester.tap(find.byKey(const ValueKey('files-retry-file')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Hello', findRichText: true), findsOneWidget);
    });

    testWidgets('a failed folder row fits one row in a long language', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final files = project()..failing.add('');
      await tester.pumpWidget(
        host(
          ProjectFilesView(files: files),
          size: const Size(400, 800),
          locale: const Locale('de'),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byKey(const PageStorageKey<String>('files-tree')),
          matching: find.byIcon(Symbols.refresh),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('a session that moves leaves only a notice', (tester) async {
      final files = project();
      final owner = FakeOwner(files);
      await openDialog(tester, files, owner: owner, file: 'README.md');
      expect(find.byKey(const ValueKey('files-viewer')), findsOneWidget);
      // A lease going down and coming back for the same project is no move.
      owner.reconnect(null);
      await tester.pumpAndSettle();
      owner.reconnect(files);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('files-viewer')), findsOneWidget);
      owner.reconnect(project());
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('files-viewer')), findsNothing);
      expect(find.text(V2LocalizationsEn().filesStale), findsOneWidget);
      expect(find.byKey(const ValueKey('files-search')), findsNothing);
    });

    testWidgets('a long file scrolls on desktop without errors', (
      tester,
    ) async {
      final files = project()
        ..contents['notes.txt'] = utf8.encode(
          List.generate(400, (i) => 'line $i').join('\n'),
        );
      await openDialog(tester, files, file: 'notes.txt');
      await tester.drag(
        find.byKey(const ValueKey('files-text')),
        const Offset(0, -500),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('Quick Open lists names and opens a file', (tester) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final files = project()
        ..folders['lib'] = [('lib/main.dart', FileKind.file)];
      await tester.pumpWidget(
        host(ProjectFilesView(files: files, focusSearch: true)),
      );
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('files-search')),
        'main',
      );
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const PageStorageKey<String>('files-results-main')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('files-entry-lib/main.dart')));
      await tester.pumpAndSettle();
      expect(files.reads, ['lib/main.dart']);
    });
  });
}
