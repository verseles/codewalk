@TestOn('windows')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:codewalk_ssh/local.dart';
import 'package:test/test.dart';

/// Windows itself answers here (#763).
void main() {
  late Directory temp;
  setUp(() => temp = Directory.systemTemp.createTempSync('cw win '));
  tearDown(() async {
    // What a test left running holds its folder for a moment.
    for (var tries = 0; ; tries++) {
      try {
        return temp.deleteSync(recursive: true);
      } on FileSystemException {
        if (tries == 40) rethrow;
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
    }
  });

  WindowsHost host({Map<String, String> more = const {}}) => WindowsHost(
    environment: {
      ...Platform.environment,
      'USERPROFILE': temp.path,
      'CODEWALK_SECRET': 'x',
      ...more,
    },
    searchPath: ['${temp.path}\\none', temp.path],
  );

  String text(List<int> bytes) => utf8.decode(bytes, allowMalformed: true);

  test('a script of a package manager runs, with its exit code', () async {
    File('${temp.path}\\tool.cmd').writeAsStringSync(
      '@echo off\r\necho %1 %2 [%CODEWALK_SECRET%] %CD%\r\n'
      'echo bad 1>&2\r\nexit /b 7\r\n',
    );
    final here = host();
    final result = await here.run((await here.find('tool'))!, [
      'service',
      'start',
    ]);
    expect(result.exitCode, 7);
    expect(
      text(result.stdout).trim().toLowerCase(),
      'service start [] ${temp.path}'.toLowerCase(),
    );
    expect(text(result.stderr).trim(), 'bad');
  });

  test('only the agent of SSH is passed on', () {
    final variables = host(
      more: {'SSH_AUTH_SOCK': 'agent', 'SSH_CLIENT': 'x'},
    ).variables;
    expect(variables['SSH_AUTH_SOCK'], 'agent');
    expect(variables, isNot(contains('SSH_CLIENT')));
  });

  test('a program comes before a script, and none is null', () async {
    File('${temp.path}\\tool.cmd').createSync();
    expect(await host().find('tool'), endsWith('tool.cmd'));
    File('${temp.path}\\tool.exe').createSync();
    expect(await host().find('tool'), endsWith('tool.exe'));
    // What a package manager writes for a POSIX shell.
    File('${temp.path}\\other').createSync();
    expect(await host().find('other'), isNull);
    // A script may be asked for alone.
    expect(
      await host().find('tool', extensions: const ['.cmd']),
      endsWith('tool.cmd'),
    );
  });

  test('a program gets its input, its end and another environment', () async {
    final result = await host().run(
      '${Platform.environment['SystemRoot']}\\System32\\cmd.exe',
      ['/c', 'set OWN & findstr x'],
      stdin: utf8.encode('ax\r\nb\r\ncx\r\n'),
      environment: {
        'SystemRoot': Platform.environment['SystemRoot']!,
        'Path': '${Platform.environment['SystemRoot']}\\System32',
        'OWN': 'mine',
      },
    );
    expect(const LineSplitter().convert(text(result.stdout)), [
      'OWN=mine',
      'ax',
      'cx',
    ]);
  });

  test('a command that takes too long can end with what it started', () async {
    final child = File('test/support/relay_child.dart').absolute.path;
    File('${temp.path}\\tool.cmd').writeAsStringSync(
      '@echo off\r\n"${Platform.resolvedExecutable}" "$child" deaf '
      '> "${temp.path}\\told"\r\n',
    );
    final here = host();
    await expectLater(
      here.run(
        (await here.find('tool'))!,
        const [],
        timeout: const Duration(seconds: 10),
        whole: true,
      ),
      throwsA(isA<TimeoutException>()),
    );
    final told = File('${temp.path}\\told').readAsLinesSync().first;
    final pid = int.parse(told.split(' ').last);
    for (
      var tries = 0;
      tries < 40 && WindowsHost.process(pid).image != null;
      tries++
    ) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    expect(WindowsHost.process(pid).image, isNull);
  });

  test('the path is what the registry has too, and never relative', () {
    final folders = WindowsHost(
      environment: {'USERPROFILE': temp.path, 'Path': r'.;bin;C:\Mine'},
    ).searchPath;
    expect(folders.first, r'C:\Mine');
    expect(
      folders.map((folder) => folder.toLowerCase()),
      contains(endsWith(r'\system32')),
    );
    expect(folders.where((folder) => folder.contains('%')), isEmpty);
    expect(folders, contains('${temp.path}\\.opencode\\bin'));
  });

  test('a service left running does not hold the answer', () async {
    File('${temp.path}\\tool.cmd').writeAsStringSync(
      '@echo off\r\nstart "" /b ping -n 5 127.0.0.1\r\necho started\r\n',
    );
    final here = host();
    final watch = Stopwatch()..start();
    final result = await here.run((await here.find('tool'))!, const []);
    expect(result.exitCode, 0);
    expect(text(result.stdout), contains('started'));
    expect(watch.elapsed, lessThan(const Duration(seconds: 4)));
  });

  // `cmd.exe` runs the real program as its child, and may be ended alone.
  for (final mode in ['echo', 'deaf']) {
    test(
      'closing a channel ends the program behind a script ($mode)',
      () async {
        final child = File('test/support/relay_child.dart').absolute.path;
        File('${temp.path}\\tool.cmd').writeAsStringSync(
          '@echo off\r\n"${Platform.resolvedExecutable}" "$child" %*\r\n',
        );
        final here = host();
        final channel = ProcessChannel(
          await here.start((await here.find('tool'))!, [mode]),
          patience: Duration(seconds: mode == 'echo' ? 20 : 1),
        );
        final input = StreamIterator(
          channel.input.map(text).transform(const LineSplitter()),
        );
        expect(await input.moveNext(), isTrue);
        final pid = int.parse(input.current.split(' ').last);
        final started = WindowsHost.process(pid).started;
        expect(started, isNotNull);
        channel.add(utf8.encode('hello\n'));
        expect(await input.moveNext(), isTrue);
        expect(input.current, 'hello');
        await channel.close();
        expect(await channel.exitCode, mode == 'echo' ? 0 : isNot(0));
        for (
          var tries = 0;
          tries < 40 && WindowsHost.process(pid).started == started;
          tries++
        ) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
        expect(WindowsHost.process(pid).started, isNot(started));
        await input.cancel();
      },
    );
  }

  test("somebody else's process still tells its name", () async {
    final listed = await Process.run('tasklist', [
      '/fi',
      'imagename eq csrss.exe',
      '/fo',
      'csv',
      '/nh',
    ]);
    final pid = int.parse(
      RegExp(r'"csrss\.exe","(\d+)"').firstMatch('${listed.stdout}')![1]!,
    );
    final found = WindowsHost.process(pid);
    expect(found.known, isTrue);
    expect(found.image!.toLowerCase(), endsWith('csrss.exe'));
  });

  test('the process at the other end of a connection is told', () async {
    for (final address in [
      InternetAddress.loopbackIPv4,
      InternetAddress.loopbackIPv6,
    ]) {
      final server = await ServerSocket.bind(address, 0);
      server.listen((_) {});
      final socket = await Socket.connect(address, server.port);
      expect(await WindowsHost.isPeer(socket, pid), isTrue, reason: '$address');
      expect(await WindowsHost.isPeer(socket, pid + 4), isFalse);
      socket.destroy();
      await server.close();
    }
  });

  test('a folder that does not answer holds back no other', () async {
    File('${temp.path}\\tool.exe').createSync();
    final here = WindowsHost(
      environment: Platform.environment,
      searchPath: [r'\\192.0.2.1\none', temp.path],
    );
    final watch = Stopwatch()..start();
    expect(await here.find('tool'), endsWith('tool.exe'));
    expect(watch.elapsed, lessThan(const Duration(seconds: 5)));
  });

  test('a process is told by its program and its start', () async {
    final system = Platform.environment['SystemRoot'];
    final program = File(
      '$system\\System32\\PING.EXE',
    ).copySync('${temp.path}\\opencode.exe');
    Future<Process> start() =>
        Process.start(program.path, ['-n', '60', '127.0.0.1']);
    final one = await start();
    final first = WindowsHost.process(one.pid);
    expect(first.known, isTrue);
    expect(first.image!.toLowerCase(), endsWith(r'\opencode.exe'));
    expect(WindowsHost.process(one.pid), first);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    final two = await start();
    expect(WindowsHost.process(two.pid).started, isNot(first.started));
    for (final process in [one, two]) {
      process.kill();
      await process.exitCode;
      expect(WindowsHost.process(process.pid), (
        known: true,
        image: null,
        started: null,
      ));
    }
    expect(WindowsHost.process(4).image, isNull);
    expect(WindowsHost.process(two.pid + (1 << 32)).image, isNull);
  });
}
