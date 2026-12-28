@TestOn('linux || mac-os')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:codewalk_ssh/codewalk_ssh.dart';
import 'package:codewalk_ssh/local.dart';
import 'package:test/test.dart';

void main() {
  late Directory home;

  setUp(() {
    home = Directory(
      Directory.systemTemp
          .createTempSync('cw-local-')
          .resolveSymbolicLinksSync(),
    );
  });
  tearDown(() => home.deleteSync(recursive: true));

  void write(String name, String text) =>
      File('${home.path}/$name').writeAsStringSync(text);

  Map<String, String> process([Map<String, String> more = const {}]) => {
    'HOME': home.path,
    'USER': 'me',
    'SHELL': '/bin/bash',
    'PATH': '/usr/bin:/bin',
    ...more,
  };

  Future<LocalEnvironment> read([
    Map<String, String> more = const {},
    Duration timeout = const Duration(seconds: 20),
  ]) => LocalEnvironment.read(
    process(more),
    timeout: timeout,
    systemEnvironment: '${home.path}/environment',
  );

  LocalHostConnection connection([Map<String, String> more = const {}]) =>
      LocalHostConnection(
        LocalEnvironment(login: process(more), stateHome: '${home.path}/state'),
      );

  group('environment', () {
    test('comes from the login shell, whatever its files print', () async {
      write('.bash_profile', 'echo Welcome; . ~/.bashrc\n');
      write('.bashrc', '''
printf 'A=greeting\\0'
export PATH="\$PATH:/opt/mine"
export LINES_KEPT=\$'one\\ntwo=2'
''');

      final found = await read();

      expect(found.variables['PATH'], endsWith(':/opt/mine'));
      expect(found.variables['LINES_KEPT'], 'one\ntwo=2');
      expect(found.variables, isNot(contains('A')));
      expect(found.variables['CODEWALK_LOCAL'], '1');
      expect(found.home, home.path);
    });

    test('of the app is what is left when the shell never answers', () async {
      write('.bash_profile', 'sleep 60\n');
      write('.bashrc', 'sleep 60\n');
      final watch = Stopwatch()..start();

      final found = await read({
        'KEPT': 'yes',
      }, const Duration(milliseconds: 500));

      expect(found.variables['KEPT'], 'yes');
      expect(found.stateHome, '${home.path}/.local/state');
      expect(watch.elapsed, lessThan(const Duration(seconds: 15)));
    });

    test('a shell that becomes another one falls back too', () async {
      write('.bash_profile', 'exec true\n');
      expect((await read({'KEPT': 'yes'})).variables['KEPT'], 'yes');
    });

    test('leaves out how the app itself was started', () async {
      final found = await read({
        'SSH_CONNECTION': '1.2.3.4 5 6.7.8.9 22',
        'SSH_TTY': '/dev/pts/9',
        'SSH_AUTH_SOCK': '/run/user/1/agent',
        'CODEWALK_STATE_HOME': '/elsewhere',
        'APPDIR': '/tmp/.mount_cw',
        'APPIMAGE': '/home/me/CodeWalk.AppImage',
        'LD_LIBRARY_PATH': '/tmp/.mount_cw/lib',
        'XDG_DATA_DIRS': '/tmp/.mount_cw/share:/usr/share',
        'GTK_PATH': '/tmp/.mount_cw/gtk',
      });

      for (final gone in [
        'SSH_CONNECTION',
        'SSH_TTY',
        'APPDIR',
        'APPIMAGE',
        'LD_LIBRARY_PATH',
        'GTK_PATH',
      ]) {
        expect(found.variables, isNot(contains(gone)), reason: gone);
      }
      // The system's own profile may add to it.
      expect(found.variables['XDG_DATA_DIRS'], contains('/usr/share'));
      expect(found.variables['XDG_DATA_DIRS'], isNot(contains('.mount_cw')));
      expect(found.variables['SSH_AUTH_SOCK'], '/run/user/1/agent');
      expect(found.stateHome, '${home.path}/.local/state');
    });
  });

  test(
    'the way out of the control group leaves the scripts as they are',
    () async {
      Directory('${home.path}/bin').createSync();
      write('.bash_profile', 'export PATH="\$HOME/bin:\$PATH"\n');
      Future<String?> scope(String systemdRun) async {
        write('bin/systemd-run', '#!/bin/sh\n$systemdRun');
        Process.runSync('chmod', ['755', '${home.path}/bin/systemd-run']);
        return (await read()).scope;
      }

      const base = 'systemd-run --user --scope --collect --quiet';
      const skip = r'''
while case "$1" in --*) true ;; *) false ;; esac; do
  [ "$1" != --expand-environment=no ] || kept=1
  shift
done
''';
      // One that rewrites what it runs unless told not to.
      expect(
        await scope('$skip[ -n "\$kept" ] || exec echo changed\nexec "\$@"\n'),
        '$base --expand-environment=no',
      );
      // One that does not know the option, nor rewrites.
      expect(await scope('$skip[ -z "\$kept" ] || exit 1\nexec "\$@"\n'), base);
      expect(await scope('echo changed\n'), isNull);
      expect(await scope('exit 1\n'), isNull);
    },
    testOn: 'linux',
  );

  group('the state root is the one a command over SSH finds', () {
    test('when only a login file exports one', () async {
      write('.bash_profile', 'export XDG_STATE_HOME=/from/login\n');

      final found = await read();

      // The agent keeps its own; the scripts use what SSH would.
      expect(found.variables['XDG_STATE_HOME'], '/from/login');
      expect(found.stateHome, '${home.path}/.local/state');
      expect(found.variables['CODEWALK_STATE_HOME'], found.stateHome);
    });

    test('when only a file of every shell does', () async {
      // sshd makes bash read this file; a login shell alone does not.
      write('.bashrc', 'export XDG_STATE_HOME=/from/bashrc\necho hello\n');
      write('.bash_profile', ':\n');
      expect((await read()).stateHome, '/from/bashrc');
    });

    test('when the file leaves early without a terminal', () async {
      write('.bashrc', r'''
case $- in *i*) ;; *) return ;; esac
export XDG_STATE_HOME=/from/interactive
''');
      write('.bash_profile', '. ~/.bashrc\n');
      final found = await read();
      expect(found.variables['XDG_STATE_HOME'], '/from/interactive');
      expect(found.stateHome, '${home.path}/.local/state');
    });

    test('when nothing does, not even with one in the desktop', () async {
      expect(
        (await read({'XDG_STATE_HOME': '/from/desktop'})).stateHome,
        '${home.path}/.local/state',
      );
    });

    test('when the system gives it to every session', () async {
      write('environment', 'LANG=C\nXDG_STATE_HOME="/from/system"\n');
      expect((await read()).stateHome, '/from/system');
    });
  });

  group('connection', () {
    test('collects streams, input and exit status at home', () async {
      final result = await connection().run(
        shellCommand(r'cat; pwd; echo "$1" >&2; exit 7', ["it's"]),
        stdin: utf8.encode('in\n'),
      );
      expect(utf8.decode(result.stdout), 'in\n${home.path}\n');
      expect(utf8.decode(result.stderr), "it's\n");
      expect(result.exitCode, 7);
    });

    test('ends a command at its deadline', () async {
      await expectLater(
        connection().run(
          'exec sleep 30',
          timeout: const Duration(milliseconds: 200),
        ),
        throwsA(isA<TimeoutException>()),
      );
    });

    test('ignores input a command does not read', () async {
      final result = await connection().run(
        'exit 3',
        stdin: List.filled(1 << 20, 65),
      );
      expect(result.exitCode, 3);
    });

    test('streams, takes input and ends with the connection', () async {
      final host = connection();
      final process = await host.start('exec cat');
      final lines = StreamIterator(
        process.stdout.transform(utf8.decoder).transform(const LineSplitter()),
      );
      unawaited(process.stderr.drain<void>());
      process.stdin.add(utf8.encode('one\n'));
      expect(await lines.moveNext(), isTrue);
      expect(lines.current, 'one');

      await host.close();

      expect(await lines.moveNext(), isFalse);
      await host.done;
      await expectLater(host.run('true'), throwsA(isA<SshException>()));
      await expectLater(host.start('true'), throwsA(isA<SshException>()));
      await expectLater(
        host.forwardLocalUnix('/nowhere'),
        throwsA(isA<SshException>()),
      );
    });

    test('closing stops waiting for a command, which still finishes', () async {
      final host = connection();
      final running = host.run('sleep 0.5; : > "\$HOME/finished"');
      final refused = expectLater(running, throwsA(isA<SshException>()));
      await Future<void>.delayed(const Duration(milliseconds: 100));
      await host.close();
      await refused;
      final finished = File('${home.path}/finished');
      for (var i = 0; i < 100 && !finished.existsSync(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      expect(finished.existsSync(), isTrue);
    });

    test('completed and timed-out commands do not break later close', () async {
      final host = connection();
      for (var i = 0; i < 5; i++) {
        expect(utf8.decode((await host.run('printf ok')).stdout), 'ok');
      }
      await expectLater(
        host.run('exec sleep 30', timeout: const Duration(milliseconds: 150)),
        throwsA(isA<TimeoutException>()),
      );
      await host.close();
      await host.done;
    });

    test('opens a Unix socket', () async {
      final path = '${home.path}/s';
      final server = await ServerSocket.bind(
        InternetAddress(path, type: InternetAddressType.unix),
        0,
      );
      server.listen((client) => client.listen(client.add));
      final host = connection();
      final channel = await host.forwardLocalUnix(path);
      channel.add(utf8.encode('ping'));
      expect(utf8.decode(await channel.input.first), 'ping');
      await host.close();
      await server.close();

      await expectLater(
        connection().forwardLocalUnix('${home.path}/missing'),
        throwsA(
          isA<SshException>().having(
            (error) => error.failure,
            'failure',
            SshFailure.channelRefused,
          ),
        ),
      );
    });
  });
}
