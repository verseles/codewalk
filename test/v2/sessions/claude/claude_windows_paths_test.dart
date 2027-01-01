import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:codewalk/platform/sessions/claude/claude_attachments.dart';
import 'package:codewalk/platform/sessions/claude/claude_files.dart';
import 'package:codewalk/platform/sessions/claude/claude_project_files.dart';
import 'package:codewalk/platform/sessions/claude/claude_workspace_sftp.dart';
import 'package:codewalk/platform/storage/attachment_blob_store.dart';
import 'package:codewalk/shared/sessions/session_attachments.dart';
import 'package:codewalk/shared/sessions/session_catalog_source.dart';
import 'package:codewalk/shared/sessions/session_project_files.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter_test/flutter_test.dart';

import 'claude_sources_support.dart';
import 'claude_workspace_test_support.dart';

const _session = '9507619d-ac28-449c-b0a6-06969ad074aa';

/// The path a drive `C:/` kept in [drive] has here, in the case of the disk.
String _here(String drive, String path) {
  if (!path.startsWith('C:/') || path.contains(r'\')) {
    throw StateError('not a path of a script: $path');
  }
  var at = drive;
  for (final name in path.substring(3).split('/')) {
    if (name.isEmpty) continue;
    final folder = Directory(at);
    final real = !folder.existsSync()
        ? null
        : folder
              .listSync(followLinks: false)
              .map((entry) => entry.path.split('/').last)
              .where((kept) => kept.toLowerCase() == name.toLowerCase())
              .firstOrNull;
    at = '$at/${real ?? name}';
  }
  return at;
}

String? _there(String drive, String? path) => path == null
    ? null
    : path == drive
    ? 'C:/'
    : 'C:/${path.substring(drive.length + 1)}';

/// The workspace of a Windows computer: a drive, any letter case and files
/// that keep no permissions.
final class _DriveWorkspace implements ClaudeWorkspaceSftp {
  _DriveWorkspace(this.drive);
  final String drive;
  final inner = LocalWorkspaceSftp();
  String _at(String path) => _here(drive, path);

  ClaudeWorkspaceStat _plain(ClaudeWorkspaceStat stat) => (
    kind: stat.kind,
    size: stat.size,
    permissions: 0x1B6,
    modifiedAt: stat.modifiedAt,
  );

  @override
  bool get keepsModes => false;
  @override
  Future<String?> canonical(String path) async =>
      _there(drive, await inner.canonical(_at(path)));
  @override
  Future<ClaudeWorkspaceStat?> lstat(String path) async =>
      switch (await inner.lstat(_at(path))) {
        final stat? => _plain(stat),
        null => null,
      };
  @override
  Stream<({String name, ClaudeWorkspaceStat stat})> entries(String directory) =>
      inner
          .entries(_at(directory))
          .map((entry) => (name: entry.name, stat: _plain(entry.stat)));
  @override
  Future<Uint8List> read(String path, {required int limit}) =>
      inner.read(_at(path), limit: limit);
  @override
  Stream<List<int>> openRead(String path, {required int limit}) =>
      inner.openRead(_at(path), limit: limit);
  @override
  Future<void> checkWritable(String path) => inner.checkWritable(_at(path));
  @override
  Future<void> mkdirPrivate(String path) => inner.mkdirPrivate(_at(path));
  @override
  Future<void> createFile(String path, Uint8List bytes, {required int mode}) =>
      inner.createFile(_at(path), bytes, mode: 0x1B6);
  @override
  Future<void> rename(String source, String target) =>
      inner.rename(_at(source), _at(target));
  @override
  Future<void> removeFile(String path) => inner.removeFile(_at(path));
  @override
  Future<void> removeDirectory(String path) => inner.removeDirectory(_at(path));
  @override
  Future<void> close() => inner.close();
}

final class _DriveFiles implements ClaudeRemoteFiles {
  _DriveFiles(this.drive, this.inner);
  final String drive;
  final LocalTestFiles inner;

  @override
  Future<String?> home() async => _there(drive, await inner.home());
  @override
  Future<String?> canonical(String path) async =>
      _there(drive, await inner.canonical(_here(drive, path)));
  @override
  Future<bool?> isDirectory(String path) =>
      inner.isDirectory(_here(drive, path));
  @override
  Future<List<ClaudeFileEntry>?> list(String path) =>
      inner.list(_here(drive, path));
  @override
  Future<void> close() => inner.close();
}

void main() {
  late Directory temp;
  late String drive;
  setUp(() {
    temp = Directory(
      Directory.systemTemp
          .createTempSync('claude-windows-')
          .resolveSymbolicLinksSync(),
    );
    addTearDown(() => temp.deleteSync(recursive: true));
    drive = '${temp.path}/drive';
    Directory('$drive/Users/João Silva/app/src').createSync(recursive: true);
  });

  test('an absolute path of Windows is cleaned to one form', () {
    expect(claudeCleanAbsolute(r'c:\a b\\c\'), 'C:/a b/c');
    expect(claudeCleanAbsolute('C:/'), 'C:/');
    for (final bad in [
      'C:',
      'C:a',
      r'C:\a\..\b',
      r'C:\a\.. \b',
      r'C:\a\...',
      r'C:\a:b',
      'C:/.credentials.json::\$DATA',
      r'\\server\share',
      'C:/a\u0000',
    ]) {
      expect(claudeCleanAbsolute(bad), isNull, reason: bad);
    }
    expect(claudeCleanAbsolute(r'C:\a\..\..\b', followUp: true), 'C:/b');
    // Names of other systems stay names.
    expect(claudeCleanAbsolute(r'/a:b/ .. /c\d/'), r'/a:b/ .. /c\d');
    expect(claudeCleanRelative(r'a:b\c/...'), r'a:b\c/...');
    expect(claudeCleanRelative(r'a\b', windows: true), 'a/b');
    for (final bad in ['a:b', r'a\..\b', '.. ', r'\a', r'\\s\x']) {
      expect(claudeCleanRelative(bad, windows: true), isNull, reason: bad);
    }
  });

  test('a drive is the root of what is on it', () {
    expect(claudePathInside('C:/', 'C:/a'), isTrue);
    expect(claudePathInside('C:/a', 'C:/ab'), isFalse);
    expect(claudePathInside('/', '/a'), isTrue);
    expect(claudeEntryPrefix('C:/', 'C:/a/b'), 'a/b/');
    expect(claudeEntryPrefix('C:/a', 'D:/'), 'D:/');
    expect(claudeEntryPrefix('/', '/a'), 'a/');
    expect(claudeWorkspaceChild('C:/', 'a'), 'C:/a');
    for (final (path, parent) in [
      ('C:/a/b', 'C:/a'),
      ('C:/a', 'C:/'),
      ('C:/', 'C:/'),
      ('/a/b', '/a'),
      ('/a', '/'),
      ('/', '/'),
    ]) {
      expect(claudeWorkspaceParent(path), parent);
    }
  });

  group('the files of a project', () {
    late _DriveWorkspace workspace;
    late ClaudeProjectFiles files;
    ClaudeProjectFiles of(String root) => ClaudeProjectFiles(
      ProjectRef(const HostId('host'), root),
      () => true,
      () async => workspace,
      configRoot: 'C:/Users/João Silva/.claude',
    );
    setUp(() {
      workspace = _DriveWorkspace(drive);
      files = of(r'C:\Users\João Silva\app');
      File('$drive/Users/João Silva/app/src/a.txt').writeAsStringSync('old');
      Directory('$drive/Users/João Silva/.claude').createSync();
      File(
        '$drive/Users/João Silva/.claude/.credentials.json',
      ).writeAsStringSync('secret');
      File('$drive/Users/João Silva/.claude.json').writeAsStringSync('secret');
    });

    test('are listed, found, read and written', () async {
      expect((await files.list().result).single.ref.path, 'src');
      expect(
        (await files.list(path: 'src').result).single.ref.path,
        'src/a.txt',
      );
      expect((await files.find('a.txt').result).single.ref.path, 'src/a.txt');
      for (final path in ['src/a.txt', r'src\a.txt']) {
        final read = await files.read(path, maxBytes: 9).result;
        expect(utf8.decode(read.bytes), 'old');
      }
      final wrote = await files
          .write(
            'src/a.txt',
            bytes: utf8.encode('new'),
            expectedBaseline: utf8.encode('old'),
          )
          .result;
      expect(wrote.reconciled, isFalse);
      final source = Directory('$drive/Users/João Silva/app/src');
      expect(File('${source.path}/a.txt').readAsStringSync(), 'new');
      expect(source.listSync(), hasLength(1));
    });

    test('are also written at the top of a drive', () async {
      File('$drive/top.txt').writeAsStringSync('old');
      await of(r'C:\').write('top.txt', bytes: utf8.encode('new')).result;
      expect(File('$drive/top.txt').readAsStringSync(), 'new');
      expect(Directory(drive).listSync(), hasLength(2));
    });

    test('never tell what Claude Code keeps for itself', () async {
      final home = of(r'C:\Users\João Silva');
      expect((await home.list().result).map((entry) => entry.ref.path), [
        'app',
      ]);
      for (final path in [
        '.claude/.credentials.json',
        r'.CLAUDE\.credentials.json',
        r'.claude\.credentials.json::$DATA',
        '.claude.json',
        r'.claude.json::$DATA',
        r'app\..\.claude.json',
        'app/.. /.claude.json',
        r'C:\Users\João Silva\.claude.json',
        r'\\server\share\x',
      ]) {
        await expectLater(
          home.read(path, maxBytes: 99).result,
          throwsA(
            isA<ProjectFileException>().having(
              (error) => error.failure,
              'failure',
              ProjectFileFailure.invalid,
            ),
          ),
          reason: path,
        );
      }
    });
  });

  test('a file is attached where no file keeps permissions', () async {
    final blobs = MemoryAttachmentBlobStore();
    final saved = await blobs.putBytes(utf8.encode('note'));
    final prompt =
        await ClaudeAttachments(
          blobs: blobs,
          usable: () => true,
          openUploads: () async => (
            stateHome: 'C:/Users/João Silva/.local/state',
            files: _DriveWorkspace(drive),
          ),
        ).encode(
          PromptDraft(
            text: 'See',
            attachments: [
              StagedAttachment(
                id: 'note',
                name: 'note.txt',
                kind: AttachmentKind.file,
                mimeType: 'text/plain',
                byteSize: saved.byteSize,
                sha256: saved.sha256,
              ).toAttachmentRef(),
            ],
          ),
          sessionId: _session,
        );
    final path = RegExp(
      r'\[Attached file: (C:/Users/João Silva/\.local/state/codewalk/claude/'
      '$_session'
      r'/uploads/.+note\.txt)\]$',
    ).firstMatch(prompt.text)!.group(1)!;
    expect(File(_here(drive, path)).readAsStringSync(), 'note');
  });

  test('the picker names folders as the person knows them', () async {
    final harness = makeClaudeHarness();
    addTearDown(harness.dispose);
    final home = '$drive/Users/João Silva';
    final source = catalogFor(
      connectionFor(harness),
      files: (_) async => _DriveFiles(drive, LocalTestFiles(home)),
    );
    addTearDown(() async {
      source.close();
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    Future<String> told(String? directory) async =>
        (await source.location(directory: directory).result).canonicalDirectory;
    const shown = r'C:\Users\João Silva';
    expect(await told(null), shown);
    // Whatever is typed, it is the project its conversations are told by.
    for (final typed in ['$shown\\app', 'c:/users/joão silva/APP/']) {
      expect(await told(typed), '$shown\\app');
    }
    final rows = await source.listDirectory(shown, path: 'app').result;
    expect(rows.single.ref.path, 'app/src');
    expect(rows.single.ref.project.canonicalDirectory, shown);
    final elsewhere = await source
        .listDirectory('$shown\\app', path: r'C:\Users')
        .result;
    expect(elsewhere.single.ref.path, 'C:/Users/João Silva');
    expect(
      (await source.findDirectories(r'C:\', 'src').result).single.ref.path,
      'Users/João Silva/app/src',
    );
    for (final refused in [r'\\server\share', r'C:\Users\.. \x', 'D']) {
      await expectLater(told(refused), throwsA(isA<SessionCatalogException>()));
    }
    await expectLater(
      source.listDirectory(shown, path: r'app\..\..').result,
      throwsA(isA<SessionCatalogException>()),
    );
  });
}
