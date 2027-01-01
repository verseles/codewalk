@TestOn('windows')
library;

import 'dart:convert';
import 'dart:io';

import 'package:codewalk_ssh/local.dart';
import 'package:test/test.dart';

/// The shell that CodeWalk carries to Windows (#763).
void main() {
  final shell = File(
    '../../third_party/busybox-w32/busybox64u.exe',
  ).absolute.uri.normalizePath().toFilePath();
  late Directory temp;
  late WindowsShellConnection connection;
  setUp(() {
    temp = Directory.systemTemp.createTempSync('cw shell ');
    connection = WindowsShellConnection(
      shell: shell,
      host: WindowsHost(
        environment: {
          ...Platform.environment,
          'USERPROFILE': temp.path.replaceFirstMapped(
            RegExp('^[A-Z]'),
            (drive) => drive[0]!.toLowerCase(),
          ),
          'XDG_STATE_HOME': r'd:\state',
          'BB_OVERRIDE_APPLETS': '-',
        },
      ),
    );
  });
  tearDown(() async {
    await connection.close();
    temp.deleteSync(recursive: true);
  });

  test('paths have one form, and the applets stay its own', () async {
    final result = await connection.runScript(
      r'echo "$HOME|$CODEWALK_STATE_HOME|${BB_OVERRIDE_APPLETS-none}"',
      const [],
    );
    final said = utf8.decode(result.stdout).trim().split('|');
    expect(said, [
      temp.path
          .replaceAll(r'\', '/')
          .replaceFirstMapped(
            RegExp('^[a-z]'),
            (drive) => drive[0]!.toUpperCase(),
          ),
      'D:/state',
      'none',
    ]);
  });

  test('a command in one text is refused', () async {
    await expectLater(connection.run('echo x'), throwsUnsupportedError);
    await expectLater(connection.start('echo x'), throwsUnsupportedError);
  });

  test('closing fails what waits, and an ended process stays ended', () async {
    final ended = await connection.startScript('exit 3', const []);
    expect(await ended.exitCode, 3);
    ended
      ..kill()
      ..close();
    final waiting = expectLater(
      connection.runScript('usleep 1500000', const []),
      throwsA(isA<Exception>()),
    );
    await connection.close();
    await waiting;
    await Future<void>.delayed(const Duration(seconds: 2));
  });
}
