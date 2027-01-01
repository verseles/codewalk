@TestOn('linux || mac-os')
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:codewalk/platform/sessions/claude/claude_local_files.dart';
import 'package:codewalk/platform/sessions/claude/claude_project_files.dart';
import 'package:codewalk/platform/sessions/claude/claude_workspace_sftp.dart';
import 'package:codewalk/platform/sessions/host/host_local_files.dart';
import 'package:codewalk/platform/sessions/host/host_workspace_sftp.dart';
import 'package:codewalk/platform/sessions/local_files.dart';
import 'package:codewalk/shared/sessions/session_project_files.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter_test/flutter_test.dart';

Matcher _fails(LocalFileFailure failure) => throwsA(
  isA<LocalFileException>().having((e) => e.failure, 'failure', failure),
);

void main() {
  late Directory root;
  String at(String name) => '${root.path}/$name';
  final bytes = Uint8List.fromList([1, 2, 3]);

  setUp(() {
    root = Directory(
      Directory.systemTemp
          .createTempSync('cw-files-')
          .resolveSymbolicLinksSync(),
    );
  });
  tearDown(() => root.deleteSync(recursive: true));

  test('looks at a link itself, never at what it leads to', () async {
    File(at('a')).writeAsBytesSync(bytes);
    Link(at('l')).createSync(at('a'));
    Link(at('broken')).createSync(at('nothing'));

    final file = await LocalFiles.lstat(at('a'));
    expect(file?.kind, LocalFileKind.file);
    expect(file?.size, 3);
    expect((await LocalFiles.lstat(at('l')))?.kind, LocalFileKind.link);
    expect((await LocalFiles.lstat(at('broken')))?.kind, LocalFileKind.link);
    expect(await LocalFiles.lstat(at('none')), isNull);
    expect(await LocalFiles.canonical(at('l')), at('a'));
    expect(await LocalFiles.canonical(at('broken')), isNull);
    expect(
      {
        await for (final entry in LocalFiles.entries(root.path))
          entry.name: entry.stat.kind,
      },
      {
        'a': LocalFileKind.file,
        'l': LocalFileKind.link,
        'broken': LocalFileKind.link,
      },
    );
  });

  test('creates only new files, private before they have content', () async {
    await LocalFiles.mkdirPrivate(at("d 'x"));
    expect((await LocalFiles.lstat(at("d 'x")))?.permissions, 0x1C0);
    await expectLater(
      LocalFiles.mkdirPrivate(at("d 'x")),
      _fails(LocalFileFailure.unavailable),
    );

    await LocalFiles.createFile(at('-f'), bytes, mode: 0x180);
    expect((await LocalFiles.lstat(at('-f')))?.permissions, 0x180);
    expect(await LocalFiles.read(at('-f'), limit: 2), [1, 2]);
    await LocalFiles.createFile(at('x'), bytes, mode: 0x1ED);
    expect((await LocalFiles.lstat(at('x')))?.permissions, 0x1ED);

    Link(at('trap')).createSync(at('victim'));
    for (final taken in ['x', 'trap']) {
      await expectLater(
        LocalFiles.createFile(at(taken), bytes, mode: 0x180),
        _fails(LocalFileFailure.unavailable),
      );
    }
    expect(File(at('x')).readAsBytesSync(), bytes);
    expect(File(at('victim')).existsSync(), isFalse);
  });

  test('tells missing from denied', () async {
    await expectLater(
      LocalFiles.read(at('none'), limit: 9),
      _fails(LocalFileFailure.missing),
    );
    await expectLater(
      LocalFiles.checkWritable(at('none')),
      _fails(LocalFileFailure.missing),
    );
    expect(File(at('none')).existsSync(), isFalse);
    if (Process.runSync('id', ['-u']).stdout.toString().trim() == '0') return;
    File(at('ro')).writeAsBytesSync(bytes);
    Process.runSync('chmod', ['000', at('ro')]);
    await expectLater(
      LocalFiles.read(at('ro'), limit: 9),
      _fails(LocalFileFailure.denied),
    );
    await expectLater(
      LocalFiles.checkWritable(at('ro')),
      _fails(LocalFileFailure.denied),
    );
  });

  test('reads the error numbers of each system', () {
    LocalFileFailure of(int? code, {required bool windows}) =>
        LocalFiles.failureOf(code, windows: windows);
    for (final code in [2, 3]) {
      expect(of(code, windows: true), LocalFileFailure.missing);
    }
    expect(of(5, windows: true), LocalFileFailure.denied);
    for (final code in [1, 13, 20, 32, null]) {
      expect(of(code, windows: true), LocalFileFailure.unavailable);
    }
    // The same numbers say something else on POSIX.
    for (final code in [3, 5, 32, null]) {
      expect(of(code, windows: false), LocalFileFailure.unavailable);
    }
    expect(of(20, windows: false), LocalFileFailure.missing);
    expect(of(13, windows: false), LocalFileFailure.denied);
  });

  test('replaces and removes', () async {
    File(at('new')).writeAsBytesSync(bytes);
    File(at('old')).writeAsBytesSync([9]);
    await LocalFiles.rename(at('new'), at('old'));
    expect(File(at('old')).readAsBytesSync(), bytes);
    Directory(at('dir')).createSync();
    Link(at('l')).createSync(at('dir'));
    await LocalFiles.removeFile(at('l'));
    expect(Directory(at('dir')).existsSync(), isTrue);
    await LocalFiles.removeDirectory(at('dir'));
    await LocalFiles.removeFile(at('old'));
    expect(root.listSync(), isEmpty);
  });

  test('both harnesses read them through their own files', () async {
    Directory(at('p')).createSync();
    Link(at('l')).createSync(at('p'));
    final claude = LocalClaudeFiles(root.path);
    final antigravity = LocalHostPicker(root.path);
    expect(await claude.home(), root.path);
    expect(await antigravity.home(), root.path);
    expect(await claude.isDirectory(at('l')), isTrue);
    expect(await claude.list(at('none')), isNull);
    expect(await antigravity.list(at('none')), isNull);
    expect(
      {for (final e in (await claude.list(root.path))!) e.name: e.isDirectory},
      {'p': true, 'l': false},
    );
    await expectLater(
      const LocalClaudeWorkspace().read(at('none'), limit: 1),
      throwsA(
        isA<ClaudeWorkspaceSftpException>().having(
          (e) => e.failure,
          'failure',
          ClaudeWorkspaceSftpFailure.missing,
        ),
      ),
    );
    await expectLater(
      const LocalHostWorkspace().read(at('none'), limit: 1),
      throwsA(
        isA<HostWorkspaceException>().having(
          (e) => e.failure,
          'failure',
          HostWorkspaceFailure.missing,
        ),
      ),
    );
  });

  test('a project stays confined when a link leads out of it', () async {
    Directory(at('project')).createSync();
    Directory(at('claude')).createSync();
    File(at('project/in.txt')).writeAsStringSync('inside');
    File(at('secret')).writeAsStringSync('outside');
    Link(at('project/out')).createSync(at('secret'));
    final files = ClaudeProjectFiles(
      ProjectRef(const HostId('h'), at('project')),
      () => true,
      () async => const LocalClaudeWorkspace(),
      configRootOf: () => at('claude'),
    );
    expect(
      (await files.list().result).map((entry) => entry.ref.path),
      contains('in.txt'),
    );
    await files.read('in.txt', maxBytes: 100).result;
    await expectLater(
      files.read('out', maxBytes: 100).result,
      throwsA(isA<ProjectFileException>()),
    );
  });
}
