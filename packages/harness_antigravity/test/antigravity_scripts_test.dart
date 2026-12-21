import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:harness_antigravity/harness_antigravity.dart';
import 'package:test/test.dart';

import 'support/antigravity_harness.dart';

void main() {
  AgyHarness make({
    bool systemd = false,
    Map<String, String> extra = const {},
  }) {
    final h = AgyHarness(systemd: systemd, extra: extra);
    addTearDown(h.dispose);
    return h;
  }

  void ok(AntigravityShellResult result) {
    expect(result.exitCode, 0, reason: result.stderrText);
  }

  Future<void> start(AgyHarness h) async {
    ok(await h.execute(antigravityOwnScript, ['s1']));
    final result = await h.launch();
    ok(result);
    expect(jsonDecode(result.stdoutText), containsPair('run', 'r1'));
  }

  Future<bool> alive(AgyHarness h) async {
    final result = await h.execute(antigravityStatusScript, ['s1', 'r1']);
    ok(result);
    return jsonDecode(result.stdoutText)['alive'] as bool;
  }

  test(
    'probe reports names only, checks login via filtered ACP list',
    () async {
      final h = make(extra: {'GOOGLE_API_KEY': 'sentinel'});
      final raw = await h.execute(antigravityProbeScript, []);
      ok(raw);
      expect(raw.stdoutText, isNot(contains('sentinel')));
      final probe = await h.probe();
      expect(probe.agyPath, h.agy);
      expect(probe.apiKeyEnv, ['GOOGLE_API_KEY']);
      expect(probe.compatible, isTrue);
      expect(probe.canKeepRunning, isTrue);
      expect(await probe.checkLogin(h.shell), AntigravityLogin.signedIn);
      final out = make(extra: {'LOGIN': 'out'});
      expect(
        await (await out.probe()).checkLogin(out.shell),
        AntigravityLogin.signedOut,
      );
      final wrong = make(extra: {'PROTOCOL': '2'});
      expect(
        await (await wrong.probe()).checkLogin(wrong.shell),
        AntigravityLogin.failed,
      );
    },
  );

  test(
    'foreground calls respect deadline and include replay before final result',
    () async {
      final h = make(extra: {'LOGIN': 'hang'});
      Future<AntigravityShellResult> call(String method) => antigravityOneshot(
        h.shell,
        h.agy,
        h.project,
        [
          AcpRequest.initialize('cw.test.1'),
          AcpRequest('cw.test.2', method, {'cwd': h.project, 'mcpServers': []}),
        ],
        seconds: 1,
      );
      expect((await call(AcpMethod.list)).exitCode, 124);
      for (final method in [
        AcpMethod.newSession,
        AcpMethod.fork,
        AcpMethod.load,
      ]) {
        final result = await call(method);
        ok(result);
        final messages = const LineSplitter()
            .convert(result.stdoutText)
            .map(AcpMessage.parse)
            .toList();
        expect((messages.last as AcpResponse).id, 'cw.test.2');
        if (method == AcpMethod.load) {
          expect(messages[1], isA<AcpNotification>());
        } else {
          expect((messages.last as AcpResponse).result, {
            'sessionId': method == AcpMethod.fork ? 'copy' : 's1',
          });
        }
      }
    },
  );

  test(
    'ownership, concurrent launch, live status, stop and age pruning',
    () async {
      final h = make();
      expect((await h.launch()).exitCode, 8);
      expect((await h.execute(antigravityOwnScript, ['../s1'])).exitCode, 64);
      ok(await h.execute(antigravityOwnScript, ['s1']));
      expect((await h.execute(antigravityOwnedScript, [])).stdoutText, 's1\n');
      final launches = await Future.wait([h.launch(), h.launch('r2')]);
      expect(launches.map((r) => r.exitCode), unorderedEquals([0, 4]));
      final status = await h.execute(antigravityStatusScript, []);
      final run = jsonDecode(status.stdoutText)['run'] as String;
      expect(jsonDecode(status.stdoutText)['alive'], isTrue);
      final dir = '${h.session}/$run';
      expect(File('$dir/meta').readAsStringSync(), contains('version=1.6.1'));
      Future<void> age() async {
        expect(
          (await Process.run('find', [
            dir,
            '-exec',
            'touch',
            '-d',
            '10 days ago',
            '{}',
            '+',
          ])).exitCode,
          0,
        );
      }

      await age();
      ok(await h.execute(antigravityPruneScript, ['7']));
      expect(Directory(dir).existsSync(), isTrue);
      ok(await h.execute(antigravityStopScript, ['s1', run]));
      await age();
      ok(await h.execute(antigravityPruneScript, ['7']));
      expect(Directory(dir).existsSync(), isFalse);
      expect(File('${h.session}/owned').existsSync(), isTrue);
    },
  );

  test(
    'writes stage whole records; follow seeks by byte; answers use typed CAS',
    () async {
      final h = make();
      await start(h);
      Future<AntigravityShellResult> write(AcpMessage message) =>
          antigravityWrite(h.shell, 's1', 'r1', message);
      for (final line in [
        '',
        'bad',
        '[1]',
        '{}\n',
        '{}\n{}',
        '{"key":}',
        '{bad}',
        '{"key":"\r"}',
        '{}{}',
      ]) {
        final result = await h.execute(antigravityWriteScript, [
          's1',
          'r1',
          '${utf8.encode(line).length}',
        ], input: line);
        expect(result.exitCode, 2, reason: '$line: ${result.stderrText}');
      }
      expect(
        (await h.execute(antigravityWriteScript, [
          's1',
          'r1',
          '52',
        ], input: '{}')).exitCode,
        2,
      );
      expect(File('${h.run}/in.jsonl').lengthSync(), 0);
      ok(await write(AcpRequest.initialize('cw.r1.1')));
      final out = File('${h.run}/out.jsonl');
      for (var i = 0; i < 100 && out.lengthSync() == 0; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(out.readAsLinesSync(), hasLength(1));
      final offset = out.lengthSync();
      final follow = await h.shell.start(antigravityFollowScript, [
        's1',
        'r1',
        '$offset',
      ]);
      addTearDown(follow.kill);
      unawaited(follow.stderr.drain<void>());
      final lines = follow.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .map(AcpMessage.parse);
      final responses = lines
          .take(5)
          .toList()
          .timeout(const Duration(seconds: 10));
      ok(
        await write(
          AcpRequest('cw.r1.2', AcpMethod.resume, {'sessionId': 's1'}),
        ),
      );
      ok(
        await write(
          AcpRequest('cw.r1.3', AcpMethod.prompt, {
            'prompt': [
              {'type': 'text', 'text': 'a"b\\\n🌕: {,}'},
            ],
          }),
        ),
      );
      final answers = await Future.wait([
        write(AcpResponse('1', {})),
        write(AcpResponse('1', {'other': true})),
      ]);
      expect(answers.map((r) => r.exitCode), unorderedEquals([0, 3]));
      ok(await write(AcpResponse(1, {})));
      ok(await write(AcpResponse('2', {'action': 'decline'})));
      final messages = await responses;
      expect((messages.first as AcpResponse).id, 'cw.r1.2');
      expect((messages.last as AcpResponse).id, 'cw.r1.3');
      expect(File('${h.run}/answers.log').readAsLinesSync(), [
        '"1"',
        '1',
        '"2"',
      ]);
      expect(
        File('${h.run}/in.jsonl').readAsLinesSync().map(AcpMessage.parse),
        hasLength(6),
      );
      ok(await h.execute(antigravityStopScript, ['s1', 'r1']));
      expect(await alive(h), isFalse);
      expect((await write(AcpResponse('3', {}))).exitCode, 4);
    },
  );

  test('resync on short log, changed run and missing file', () async {
    final h = make();
    await start(h);
    Future<void> resync(String offset) async {
      final result = await h.execute(antigravityFollowScript, [
        's1',
        'r1',
        offset,
      ]);
      expect(result.exitCode, 5);
      expect(result.stdoutText, '{"codewalk":"resync"}\n');
    }

    await resync('100');
    final file = File('${h.run}/meta');
    final original = file.readAsStringSync();
    try {
      file.writeAsStringSync(original.replaceFirst('run=r1', 'run=r2'));
      await resync('0');
    } finally {
      file.writeAsStringSync(original);
    }
    ok(await h.execute(antigravityStopScript, ['s1', 'r1']));
    File('${h.run}/out.jsonl').deleteSync();
    await resync('0');
  });

  test(
    'systemd receives the SSH environment by name without secrets in argv',
    () async {
      final h = make(
        systemd: true,
        extra: {
          'GEMINI_API_KEY': 'sentinel',
          'GOOGLE_X': '1',
          'AGY_X': '1',
          'HTTP_PROXY': 'x',
          'https_proxy': 'x',
          'NO_PROXY': 'x',
          'ALL_PROXY': 'x',
          'UNRELATED': 'x',
        },
      );
      await start(h);
      final flags = File('${h.home}/flags').readAsLinesSync();
      for (final key in [
        'SSH_CONNECTION',
        'PATH',
        'HOME',
        'XDG_STATE_HOME',
        'GEMINI_API_KEY',
        'GOOGLE_X',
        'AGY_X',
        'HTTP_PROXY',
        'https_proxy',
        'NO_PROXY',
        'ALL_PROXY',
      ]) {
        expect(flags, contains('--setenv=$key'));
      }
      expect(flags.join(), isNot(contains('sentinel')));
      expect(flags.join(), isNot(contains('UNRELATED')));
      expect(flags.join(), isNot(contains('FORCE_FILE')));
      expect(await alive(h), isTrue);
    },
  );

  test('reaps stale locks and refuses to signal a reused pid', () async {
    final h = make();
    ok(await h.execute(antigravityOwnScript, ['s1']));
    Directory('${h.session}/lock').createSync();
    File('${h.session}/lock/owner').writeAsStringSync('old-boot 2 100\n');
    await start(h);
    final meta = File('${h.run}/meta');
    final original = meta.readAsStringSync();
    try {
      meta.writeAsStringSync(
        original.replaceFirst(RegExp(r'ticks=\d+'), 'ticks=0'),
      );
      expect(
        (await h.execute(antigravityStopScript, ['s1', 'r1'])).exitCode,
        4,
      );
    } finally {
      meta.writeAsStringSync(original);
    }
    expect(await alive(h), isTrue);
  });

  test('watchdog requires both journals to be idle', () async {
    final h = make(extra: {'CODEWALK_AGY_WATCHDOG_MINUTES': '1'});
    await start(h);
    void age(String name) => File(
      '${h.run}/$name.jsonl',
    ).setLastModifiedSync(DateTime.now().subtract(const Duration(minutes: 10)));
    age('out');
    await Future<void>.delayed(const Duration(milliseconds: 1200));
    expect(await alive(h), isTrue);
    age('in');
    for (var i = 0; i < 40 && await alive(h); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    expect(await alive(h), isFalse);
  });

  test(
    'presence lock blocks held, symlinked and non-regular paths; frees on close',
    () async {
      final h = make();
      final pdir = Directory('${h.home}/.gemini/antigravity-cli/presence')
        ..createSync(recursive: true);
      final lock = '${pdir.path}/s1.lock';
      expect((await h.execute(antigravityHeldScript, ['s1'])).stdoutText, '');
      File(lock).writeAsStringSync('');
      expect((await h.execute(antigravityHeldScript, ['s1'])).stdoutText, '');
      expect((await h.execute(antigravityHeldScript, ['../bad'])).exitCode, 64);

      final holder = await Process.start('flock', [
        '-x',
        lock,
        'sh',
        '-c',
        'echo ready; read _',
      ]);
      addTearDown(() => holder.kill());
      await holder.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .first;
      expect(
        (await h.execute(antigravityHeldScript, ['s1', 's2'])).stdoutText,
        's1\n',
      );
      expect((await h.execute(antigravityOwnScript, ['s1'])).exitCode, 9);

      holder.stdin.writeln();
      expect(await holder.exitCode, 0);
      expect((await h.execute(antigravityHeldScript, ['s1'])).stdoutText, '');
      ok(await h.execute(antigravityOwnScript, ['s1']));

      final holder2 = await Process.start('flock', [
        '-x',
        lock,
        'sh',
        '-c',
        'echo ready; read _',
      ]);
      addTearDown(() => holder2.kill());
      await holder2.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .first;
      expect((await h.launch()).exitCode, 9);
      holder2.stdin.writeln();
      expect(await holder2.exitCode, 0);
      ok(await h.launch());
      ok(await h.execute(antigravityStopScript, ['s1', 'r1']));

      final linkPath = '${pdir.path}/sym.lock';
      Link(linkPath).createSync(lock);
      final dirPath = '${pdir.path}/dir.lock';
      Directory(dirPath).createSync();
      expect(
        (await h.execute(antigravityHeldScript, ['sym', 'dir'])).stdoutText,
        'sym\ndir\n',
      );

      // Two concurrent shared probes do not block each other.
      final shared = await Process.start('flock', [
        '-s',
        lock,
        'sh',
        '-c',
        'echo ready; read _',
      ]);
      addTearDown(shared.kill);
      await shared.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .first;
      expect((await h.execute(antigravityHeldScript, ['s1'])).stdoutText, '');
      shared.stdin.writeln();
      expect(await shared.exitCode, 0);

      // Relative or unset HOME fails closed even when XDG_STATE_HOME is valid.
      for (final env in [
        {'XDG_STATE_HOME': '${h.home}/state', 'HOME': 'relative'},
        {'XDG_STATE_HOME': '${h.home}/state'},
      ]) {
        final bad = LocalAntigravityShell(
          includeParentEnvironment: false,
          workingDirectory: h.home,
          environment: {'PATH': '${h.home}:/usr/bin:/bin', ...env},
        );
        expect(
          (await bad.run(antigravityHeldScript, ['s1'])).stdoutText,
          's1\n',
        );
      }

      // Symlinked .gemini parent fails closed.
      final symHome = Directory.systemTemp.createTempSync('cw-agy-sym-');
      addTearDown(() => symHome.deleteSync(recursive: true));
      Link('${symHome.path}/.gemini').createSync('${h.home}/.gemini');
      final symShell = LocalAntigravityShell(
        includeParentEnvironment: false,
        workingDirectory: h.home,
        environment: {
          'HOME': symHome.path,
          'PATH': '${h.home}:/usr/bin:/bin',
          'XDG_STATE_HOME': '${h.home}/state',
        },
      );
      expect(
        (await symShell.run(antigravityHeldScript, ['s1'])).stdoutText,
        's1\n',
      );
    },
  );
}
