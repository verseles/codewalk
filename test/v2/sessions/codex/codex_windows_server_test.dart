import 'dart:typed_data';

import 'package:codewalk/platform/sessions/codex/codex_attachments.dart';
import 'package:codewalk/platform/sessions/codex/codex_catalog_source.dart';
import 'package:codewalk/platform/sessions/codex/codex_composer_catalog.dart';
import 'package:codewalk/platform/sessions/codex/codex_files.dart';
import 'package:codewalk/platform/sessions/codex/codex_servers.dart';
import 'package:codewalk/platform/sessions/codex/codex_terminal.dart';
import 'package:codewalk/platform/storage/attachment_blob_store.dart';
import 'package:codewalk/shared/sessions/session_project_files.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:harness_codex/harness_codex.dart';

import '../../../../packages/harness_codex/test/support/fake_app_server.dart';
import 'codex_rig.dart';

/// A Codex on Windows, however it is reached: what it is asked follows from
/// what it says of itself.
final class _Rig {
  _Rig({this.windows = true, String? home}) {
    _app.answer = (call) => {
      'id': call['id'],
      if (call['method'] == 'fs/getMetadata' && missing != null)
        'error': {'code': -32600, 'message': missing}
      else
        'result': switch (call['method']) {
          'initialize' => {
            'userAgent': 'codewalk/0.180.0 (Windows; x86_64)',
            'codexHome':
                home ?? (windows ? r'C:\Users\me\.codex' : '/home/me/.codex'),
            'platformFamily': windows ? 'windows' : 'unix',
            'platformOs': windows ? 'windows' : 'linux',
          },
          'thread/list' => {'data': const <Object>[]},
          'fs/readDirectory' => {
            'entries': [
              {'fileName': 'deep', 'isDirectory': true},
            ],
          },
          'fuzzyFileSearch' => {
            'files': [
              {'path': r'lib\src', 'match_type': 'directory'},
              {'path': r'.git\config', 'match_type': 'file'},
            ],
          },
          _ => const <String, Object?>{},
        },
    };
    servers = CodexServers(
      linger: Duration.zero,
      connect: (_, _) => CodexLink(
        clientVersion: '2',
        dial: () async => (channel: _app, close: _app.close, runIcons: null),
      ),
    );
    lease = servers.acquire(codexProfile, codexCredential);
    addTearDown(lease.release);
  }

  final bool windows;
  String? missing;
  final _app = FakeAppServer();
  late final CodexServers servers;
  late final CodexLease lease;

  List<Json> asked(String method) => [
    for (final frame in _app.frames)
      if (frame['method'] == method) frame['params']! as Json,
  ];
}

void main() {
  test('a file of a message goes to a folder that the server has', () async {
    for (final (windows, folder) in [
      (true, r'C:\Users\me\.codex\tmp\codewalk-'),
      (false, '/tmp/codewalk-'),
    ]) {
      final rig = _Rig(windows: windows);
      final blobs = MemoryAttachmentBlobStore();
      final put = await blobs.putBytes(Uint8List.fromList([1, 2, 3]));
      final input = await CodexAttachments(rig.lease.server, blobs: blobs)
          .encode(
            PromptDraft(
              text: 'look',
              attachments: [
                AttachmentRef(
                  id: 'a',
                  name: 'my notes.bin',
                  mimeType: 'application/octet-stream',
                  content: OutputRef(id: 'local:${put.sha256}'),
                ),
              ],
            ),
          );
      final made = '$folder${put.sha256.substring(0, 16)}';
      final path = '$made${windows ? r'\' : '/'}my notes.bin';
      expect(rig.asked('fs/createDirectory').single['path'], made);
      expect(rig.asked('fs/writeFile').single['path'], path);
      // It is read back as a file, and not as what the user wrote.
      expect(input.last['text'], codexFileNote(path));
      expect(codexInputText(input), 'look');
      expect(codexAttachments('m', input).single.name, 'my notes.bin');
    }
  });

  test('a terminal runs the shell of its system', () async {
    for (final (windows, program) in [
      (true, 'powershell.exe'),
      (false, '/bin/sh'),
    ]) {
      final rig = _Rig(windows: windows);
      await rig.lease.server.link.ready();
      final terminals = CodexTerminals(rig.lease.server);
      await terminals.port(r'C:\p', () => true).open();
      final command = rig.asked('process/spawn').single['command']! as List;
      expect(command.first, program);
      await terminals.close();
    }
  });

  test('folders are named, entered and found', () async {
    final rig = _Rig();
    final catalog = CodexCatalogSource(
      codexProfile,
      codexCredential,
      servers: rig.servers,
    );
    addTearDown(catalog.close);
    expect(
      (await catalog.location().result).canonicalDirectory,
      r'C:\Users\me',
    );
    for (final (given, kept) in [
      ('C:\\p\\', r'C:\p'),
      ('C:\\', 'C:\\'),
      // Its conversations are told with the other separator.
      ('C:/p/', r'C:\p'),
      ('//pc/share/p', r'\\pc\share\p'),
      // Of a drive that only Codex knows.
      ('/p', '/p'),
    ]) {
      expect(
        (await catalog.location(directory: given).result).canonicalDirectory,
        kept,
      );
    }
    for (final (directory, path, asked, entry) in [
      (r'C:\p', null, r'C:\p', 'deep'),
      (r'C:\p', 'lib/src', r'C:\p\lib\src', 'lib/src/deep'),
      (r'C:\p', r'D:\other', r'D:\other', r'D:\other\deep'),
      (r'C:\p', 'C:\\', 'C:\\', r'C:\deep'),
      ('C:\\', 'p', r'C:\p', 'p/deep'),
      ('C:/p', 'lib', 'C:/p/lib', 'lib/deep'),
      ('/p', 'lib', '/p/lib', 'lib/deep'),
    ]) {
      final found = await catalog.listDirectory(directory, path: path).result;
      expect(rig.asked('fs/readDirectory').last['path'], asked);
      expect(found.single.ref.path, entry);
    }
    final found = await catalog.findDirectories(r'C:\p', 'src').result;
    expect(found.single.ref.path, 'lib/src');
  });

  test('elsewhere a folder keeps its name', () async {
    final rig = _Rig(windows: false, home: r'/home/a\b/.codex');
    final catalog = CodexCatalogSource(
      codexProfile,
      codexCredential,
      servers: rig.servers,
    );
    addTearDown(catalog.close);
    expect((await catalog.location().result).canonicalDirectory, r'/home/a\b');
    expect(
      (await catalog.location(directory: r'/a\b/').result).canonicalDirectory,
      r'/a\b',
    );
    expect(
      (await catalog.location(directory: '//opt').result).canonicalDirectory,
      '/opt',
    );
    final top = await catalog.listDirectory('/home/me', path: '/').result;
    expect(top.single.ref.path, '/deep');
  });

  test('a file whose folder is gone is missing', () async {
    final rig = _Rig()
      ..missing = 'The system cannot find the path specified. (os error 3)';
    final files = CodexProjectFiles(rig.lease.server, r'C:\p', () => true);
    await expectLater(
      files.read('a/b.txt', maxBytes: 10).result,
      throwsA(
        isA<ProjectFileException>().having(
          (error) => error.failure,
          'failure',
          ProjectFileFailure.notFound,
        ),
      ),
    );
  });

  test('a note about a file of the network stays text', () {
    for (final path in [
      r'\\pc\share\a.txt',
      '//pc/share/a.txt',
      r'/\pc\share\a.txt',
    ]) {
      final said = [
        {'type': 'text', 'text': codexFileNote(path)},
      ];
      expect(codexAttachments('m', said), isEmpty, reason: path);
      expect(codexInputText(said), codexFileNote(path));
    }
  });

  test('files of a project are found by the names the app uses', () async {
    final rig = _Rig();
    final server = rig.lease.server;
    final files = CodexProjectFiles(server, r'C:\p', () => true);
    expect(
      [for (final entry in await files.find('x').result) entry.ref.path],
      ['lib/src'],
    );
    await files.list(path: 'lib/src').result;
    expect(rig.asked('fs/readDirectory').last['path'], r'C:\p\lib\src');
    expect(await CodexComposerCatalog(server).findFiles(r'C:\p', 'x'), [
      'lib/src/',
    ]);
  });

  test('no name leads out of a project on Windows', () {
    expect(codexProjectPath(r'C:\p', 'a/b.txt'), r'C:\p\a\b.txt');
    expect(codexProjectPath(r'C:\p', r'a\b.txt'), r'C:\p\a\b.txt');
    expect(codexProjectPath('C:\\', 'a'), r'C:\a');
    expect(codexProjectPath(r'\\pc\share', 'a'), r'\\pc\share\a');
    for (final path in [
      '',
      '/a',
      r'\a',
      '../a',
      r'..\a',
      'a/.. /b',
      'a/.../b',
      'C:/a',
      'a.txt:stream',
      r'\\pc\share\a',
    ]) {
      expect(codexProjectPath(r'C:\p', path), isNull, reason: path);
    }
    expect(codexProjectPath('//pc/share', r'a\b'), '//pc/share/a/b');
    expect(codexProjectPath('//pc/share', r'a\..\..\b'), isNull);
    // Elsewhere these are names like any other.
    expect(codexProjectPath('/p', r'a\b:c'), r'/p/a\b:c');
  });
}
