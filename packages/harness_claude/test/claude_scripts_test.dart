import 'dart:convert';
import 'dart:io';

import 'package:harness_claude/harness_claude.dart';
import 'package:test/test.dart';

import 'support/claude_harness.dart';
import 'support/claude_sessions_support.dart';

void main() {
  group('shell quoting and validation', () {
    test(
      'single-quotes every part so any POSIX login shell passes it',
      () async {
        const script = r'''for a in "$@"; do printf "%s\n" "$a"; done''';
        final args = <String>[
          'plain',
          'with space',
          "single'quote",
          '\$HOME \$(touch pwned) `touch pwned` "double"',
          '',
        ];
        final command = claudeShellCommand(script, args);
        expect(command, startsWith("sh -c '"));
        expect(command, contains(r"'\''"));
        final shells = <String>{'/bin/sh'};
        for (final path in ['/bin/bash', '/bin/dash', '/usr/bin/zsh']) {
          if (File(path).existsSync()) shells.add(path);
        }
        final temp = claudeTestTemp('cc-quote-');
        addTearDown(() => temp.deleteSync(recursive: true));
        for (final shell in shells) {
          final result = await Process.run(
            shell,
            ['-c', command],
            workingDirectory: temp.path,
            stdoutEncoding: null,
            stderrEncoding: null,
          );
          expect(result.exitCode, 0, reason: '$shell: ${result.stderr}');
          expect(
            utf8.decode(result.stdout as List<int>).split('\n')..removeLast(),
            args,
            reason: shell,
          );
          expect(File('${temp.path}/pwned').existsSync(), isFalse);
        }
      },
    );

    test('rejects NUL bytes in an argument', () {
      expect(
        () => claudeShellQuote('bad\u0000value'),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('allows only UUIDs and allowlist values', () async {
      final shell = availableShells().first;
      final harness = TestHarness.create(shell, installClaude: false);
      addTearDown(harness.dispose);
      final runs = harness.runs();
      final session = claudeUuid();
      final run = claudeUuid();
      Future<Object?> launch({
        String? s = '',
        String? r = '',
        String mode = 'default',
        String? model,
        String? effort,
        String? agent,
        String? project,
      }) async {
        try {
          return await runs.launch(
            claudePath: harness.claudePath,
            sessionId: s ?? session,
            runId: r ?? run,
            permissionMode: mode,
            model: model,
            effort: effort,
            agent: agent,
            projectDir: project ?? harness.project.path,
          );
        } on Object catch (error) {
          return error;
        }
      }

      expect(await launch(s: 'not-a-uuid'), isA<ArgumentError>());
      expect(await launch(r: 'not-a-uuid'), isA<ArgumentError>());
      expect(await launch(mode: 'bypassPermissions'), isA<ArgumentError>());
      expect(await launch(mode: 'default; rm -rf /'), isA<ArgumentError>());
      expect(await launch(model: 'bad model'), isA<ArgumentError>());
      expect(await launch(model: r'$(id)'), isA<ArgumentError>());
      expect(await launch(effort: 'ultra'), isA<ArgumentError>());
      expect(await launch(agent: 'evil\nagent'), isA<ArgumentError>());
      expect(await launch(project: 'relative/path'), isA<ArgumentError>());
      expect(await launch(project: '/tmp/bad\u0000path'), isA<ArgumentError>());
      expect(await launch(project: ''), isA<ArgumentError>());
      expect(isClaudeToken('bad id with spaces'), isFalse);
    });
  });

  group('probe and agents', () {
    for (final shell in availableShells()) {
      test(
        '[${shell.name}] probe locates claude, reduces auth and lists helpers',
        () async {
          final harness = TestHarness.create(
            shell,
            extraEnv: {'FAKE_CLAUDE_VERSION': '2.1.399'},
          );
          addTearDown(harness.dispose);
          final runs = harness.runs();
          final raw = await runs.shell.run(claudeProbeScript, const []);
          expect(raw.exitCode, 0, reason: raw.stderrText);
          expect(raw.stdoutText, isNot(contains('private@example.invalid')));
          expect(raw.stdoutText.toLowerCase(), isNot(contains('email')));
          expect(raw.stdoutText.toLowerCase(), isNot(contains('organization')));
          final probe = await runs.probe();
          expect(probe.os, isNotNull);
          expect(probe.arch, isNotNull);
          expect(probe.claudePath, harness.claudePath);
          expect(probe.version, '2.1.399 (Claude Code)');
          expect(probe.auth.loggedIn, isTrue);
          expect(probe.auth.authMethod, 'claude.ai');
          expect(probe.auth.apiProvider, 'firstParty');
          expect(probe.stateRoot, harness.stateRoot);
          expect(probe.helpers['tail'], isTrue);
          expect(probe.helpers['mkfifo'], isTrue);
          expect(probe.helpers.containsKey('setsid'), isTrue);
          expect(probe.hasSetsid || probe.hasPerl, isTrue);
          expect(probe.canDetach, isTrue);

          final signedOut = TestHarness.create(
            shell,
            extraEnv: {'FAKE_CLAUDE_LOGGED_IN': '0'},
          );
          addTearDown(signedOut.dispose);
          final out = await signedOut.runs().probe();
          expect(out.claudePath, signedOut.claudePath);
          expect(out.auth.loggedIn, isFalse);
          expect(out.auth.authMethod, isNull);
          expect(out.auth.apiProvider, isNull);
        },
      );

      test('[${shell.name}] probe reports a missing claude', () async {
        final harness = TestHarness.create(shell, installClaude: false);
        addTearDown(harness.dispose);
        final probe = await harness.runs().probe();
        expect(probe.claudePath, isNull);
        expect(probe.version, isNull);
        expect(probe.auth.loggedIn, isFalse);
        expect(probe.stateRoot, harness.stateRoot);
      });

      test(
        '[${shell.name}] launch refuses KillUserProcesses without linger',
        () async {
          final temp = claudeTestTemp('cc-shim-');
          addTearDown(() => temp.deleteSync(recursive: true));
          final shim = Directory('${temp.path}/bin')..createSync();
          _writeExecutable(
            File('${shim.path}/loginctl'),
            '#!/bin/sh\nprintf "Linger=no\\n"\n',
          );
          _writeExecutable(
            File('${shim.path}/busctl'),
            '#!/bin/sh\nprintf "b true\\n"\n',
          );
          final harness = TestHarness.create(
            shell,
            extraEnv: {'PATH': '${shim.path}:/usr/bin:/bin'},
          );
          addTearDown(harness.dispose);
          final runs = harness.runs();
          final session = claudeUuid();
          final runId = claudeUuid();
          Object? error;
          try {
            await runs.launch(
              claudePath: harness.claudePath,
              sessionId: session,
              runId: runId,
              projectDir: harness.project.path,
            );
          } on Object catch (caught) {
            error = caught;
          }
          expect(error, isA<ClaudeRunException>());
          expect(
            (error! as ClaudeRunException).stderr,
            contains('KillUserProcesses'),
          );
          expect(
            Directory('${harness.stateRoot}/$session/$runId').existsSync(),
            isFalse,
          );
        },
      );

      test(
        '[${shell.name}] systemd detach starts the launch, watchdog and writer',
        () async {
          final temp = claudeTestTemp('cc-shim-');
          addTearDown(() => temp.deleteSync(recursive: true));
          final shim = Directory('${temp.path}/bin')..createSync();
          _writeExecutable(
            File('${shim.path}/loginctl'),
            '#!/bin/sh\nprintf "Linger=yes\\n"\n',
          );
          _writeExecutable(
            File('${shim.path}/busctl'),
            '#!/bin/sh\nprintf "b true\\n"\n',
          );
          _writeExecutable(File('${shim.path}/systemd-run'), r'''#!/bin/sh
if [ "$1" = "--help" ]; then
  printf '%s\n' '--setenv=NAME[=VALUE] --expand-environment=BOOL --user --collect --quiet'
  exit 0
fi
if [ -n "${SYSTEMD_RUN_LOG:-}" ]; then
  printf '%s\n' "$*" >> "$SYSTEMD_RUN_LOG"
fi
while [ "$#" -gt 0 ]; do
  case "$1" in
    --unit=*|--user|--collect|--quiet) shift ;;
    --*) shift ;;
    *) break ;;
  esac
done
nohup "$@" </dev/null >/dev/null 2>&1 &
exit 0
''');
          final log = File('${temp.path}/systemd.log');
          final environment = {
            'PATH': '${shim.path}:/usr/bin:/bin',
            'SYSTEMD_RUN_LOG': log.path,
            'ANTHROPIC_API_KEY': 'test-ant-key',
            'ANTHROPIC_BASE_URL': 'http://127.0.0.1:9',
            'ANTHROPIC_PATTERN': "value with space and 'quote' and *",
            'CLAUDE_CODE_TEST_FLAG': 'on',
            'HTTP_PROXY': 'http://proxy.invalid:8080',
            'HTTPS_PROXY': 'https://proxy.invalid:8443',
            'NO_PROXY': 'localhost,127.0.0.1',
            'ALL_PROXY': 'socks5://proxy.invalid:1080',
            'http_proxy': 'http://lower.invalid:8080',
            'https_proxy': 'https://lower.invalid:8443',
            'no_proxy': 'lower.local',
            'all_proxy': 'socks5://lower.invalid:1080',
            'SECRET_OTHER': 'not-forwarded',
          };
          final harness = TestHarness.create(shell, extraEnv: environment);
          addTearDown(harness.dispose);
          final runs = harness.runs();
          final run = await harness.launch(manager: runs);
          final unit = 'codewalk-claude-${run.runId}';
          await waitFor(
            () =>
                log.existsSync() &&
                log.readAsStringSync().contains('--unit=$unit'),
            reason: 'systemd launch',
          );
          final launchLine = log.readAsLinesSync().firstWhere(
            (line) => line.contains('--unit=$unit '),
          );
          for (final variable in {
            'CLAUDE_CONFIG_DIR': harness.config.path,
            'PATH': '${shim.path}:/usr/bin:/bin',
            'ANTHROPIC_API_KEY': 'test-ant-key',
            'ANTHROPIC_BASE_URL': 'http://127.0.0.1:9',
            'ANTHROPIC_PATTERN': "value with space and 'quote' and *",
            'CLAUDE_CODE_TEST_FLAG': 'on',
            'HTTP_PROXY': 'http://proxy.invalid:8080',
            'HTTPS_PROXY': 'https://proxy.invalid:8443',
            'NO_PROXY': 'localhost,127.0.0.1',
            'ALL_PROXY': 'socks5://proxy.invalid:1080',
            'http_proxy': 'http://lower.invalid:8080',
            'https_proxy': 'https://lower.invalid:8443',
            'no_proxy': 'lower.local',
            'all_proxy': 'socks5://lower.invalid:1080',
          }.entries) {
            expect(
              launchLine,
              contains('--setenv=${variable.key}'),
              reason: variable.key,
            );
            expect(
              launchLine,
              contains('--expand-environment=no'),
              reason: variable.key,
            );
          }
          expect(launchLine, isNot(contains('--setenv=ANTHROPIC_API_KEY=')));
          for (final secret in [
            'test-ant-key',
            'proxy.invalid',
            'lower.invalid',
            'value with space',
          ]) {
            expect(launchLine, isNot(contains(secret)), reason: secret);
          }
          expect(launchLine, isNot(contains('SECRET_OTHER')));
          await waitFor(
            () => log.readAsStringSync().contains(
              '--unit=codewalk-claude-watch-${run.runId}',
            ),
            reason: 'systemd watchdog',
          );
          final watchLine = log.readAsLinesSync().firstWhere(
            (line) =>
                line.contains('--unit=codewalk-claude-watch-${run.runId}'),
          );
          expect(watchLine, contains('--expand-environment=no'));
          expect(watchLine, isNot(contains('test-ant-key')));
          final uuid = claudeUuid();
          expect(
            await run.sendLine(userLine(uuid, 'SCRIPT:text')),
            ClaudeSendOutcome.written,
          );
          await waitFor(
            () => log.readAsStringSync().contains(
              '--unit=codewalk-claude-write-${run.runId}-',
            ),
            reason: 'systemd writer',
          );
          final writeLine = log.readAsLinesSync().firstWhere(
            (line) =>
                line.contains('--unit=codewalk-claude-write-${run.runId}-'),
          );
          expect(writeLine, contains('--expand-environment=no'));
          expect(writeLine, isNot(contains('test-ant-key')));
          expect((await run.state()).alive, isTrue);
          await run.stop();
        },
      );

      for (final path in ['setsid', 'perl', 'systemd-run']) {
        test('[${shell.name}] claude keeps the umask of the user through '
            '$path (#648)', () async {
          final temp = claudeTestTemp('cc-umask-');
          addTearDown(() => temp.deleteSync(recursive: true));
          final shim = Directory('${temp.path}/bin')..createSync();
          final unit = path == 'systemd-run';
          _writeExecutable(
            File('${shim.path}/loginctl'),
            '#!/bin/sh\nprintf "Linger=${unit ? 'yes' : 'no'}\\n"\n',
          );
          _writeExecutable(
            File('${shim.path}/busctl'),
            '#!/bin/sh\nprintf "b ${unit ? 'true' : 'false'}\\n"\n',
          );
          if (unit) {
            final real = File('${shim.path}/real-systemd-run');
            _writeFaithfulSystemdRun(real);
            // A unit does not inherit the umask of who asked for it.
            _writeExecutable(
              File('${shim.path}/systemd-run'),
              '#!/bin/sh\numask 027\nexec ${real.path} "\$@"\n',
            );
          }
          var system = '/usr/bin:/bin';
          if (path == 'perl') {
            final bin = Directory('${temp.path}/system')..createSync();
            Process.runSync('sh', [
              '-c',
              r'ln -s /usr/bin/* "$1"; rm "$1/setsid"',
              'sh',
              bin.path,
            ]);
            system = bin.path;
          }
          final harness = TestHarness.create(
            shell,
            extraEnv: {'PATH': '${shim.path}:$system'},
          );
          addTearDown(harness.dispose);
          final runId = claudeUuid();
          final session = claudeUuid();
          final launched = await harness
              .runs()
              .shell
              .run('umask 022\n$claudeLaunchScript', [
                harness.claudePath,
                session,
                runId,
                'session-id',
                'default',
                '',
                '',
                '',
                harness.project.path,
              ]);
          expect(launched.exitCode, 0, reason: launched.stderrText);
          final pid = (jsonDecode(launched.stdoutText) as Map)['pid'] as int;
          addTearDown(() => Process.killPid(pid, ProcessSignal.sigkill));
          // The pid is known a moment before the umask is set.
          await waitFor(
            () => File(
              '/proc/$pid/status',
            ).readAsStringSync().contains(RegExp(r'Umask:\s+0022')),
            reason: 'umask of the user',
          );
          final kept = Directory('${harness.stateRoot}/$session/$runId');
          final entries = kept.listSync(recursive: true);
          expect(
            entries.map((entry) => entry.path.split('/').last),
            containsAll(['out.jsonl', 'in.jsonl', 'err.log', 'meta', 'in']),
          );
          for (final entry in [kept, ...entries]) {
            expect(entry.statSync().mode & 0x3F, 0, reason: entry.path);
          }
        });
      }

      test('[${shell.name}] systemd detach forwards env by name and keeps '
          'arguments literal', () async {
        final temp = claudeTestTemp('cc-shim-');
        addTearDown(() => temp.deleteSync(recursive: true));
        final shim = Directory('${temp.path}/bin')..createSync();
        _writeExecutable(
          File('${shim.path}/loginctl'),
          '#!/bin/sh\nprintf "Linger=yes\\n"\n',
        );
        _writeExecutable(
          File('${shim.path}/busctl'),
          '#!/bin/sh\nprintf "b true\\n"\n',
        );
        _writeFaithfulSystemdRun(File('${shim.path}/systemd-run'));
        final log = File('${temp.path}/systemd.jsonl');
        final record = Directory('${temp.path}/record')..createSync();
        final wrapper = File('${temp.path}/claude-wrapper')
          ..writeAsStringSync('''#!/bin/sh
pwd > '${record.path}/cwd'
env > '${record.path}/env'
exec python3 ${claudeShellQuote(fakeClaudePath())} "\$@"
''');
        Process.runSync('chmod', ['755', wrapper.path]);
        final project = Directory('${temp.path}/proj\$HOME')..createSync();
        final stateRoot = '${temp.path}/state\$HOME/codewalk/claude';
        final pattern = "line one\nline two \$HOME and 'quote'";
        final harness = TestHarness.create(
          shell,
          extraEnv: {
            'PATH': '${shim.path}:/usr/bin:/bin',
            'SYSTEMD_RUN_LOG': log.path,
            'XDG_STATE_HOME': '${temp.path}/state\$HOME',
            'ANTHROPIC_API_KEY': 'sk-secret-value-123',
            'ANTHROPIC_PATTERN': pattern,
            'CLAUDE_CODE_TEST_FLAG': 'on',
            'HTTP_PROXY': 'http://proxy.invalid:8080',
            'SECRET_OTHER': 'not-forwarded',
          },
        );
        addTearDown(harness.dispose);
        final runs = harness.runs(stateRoot: stateRoot);
        final run = await runs.launch(
          claudePath: wrapper.path,
          sessionId: claudeUuid(),
          runId: claudeUuid(),
          projectDir: project.path,
        );
        expect(run.pid, isNotNull);
        expect((await run.state()).alive, isTrue);
        await waitFor(
          () => File('${record.path}/cwd').existsSync(),
          reason: 'wrapper cwd recorded',
        );
        expect(
          File('${record.path}/cwd').readAsStringSync().trim(),
          project.path,
        );
        final envText = File('${record.path}/env').readAsStringSync();
        expect(envText, contains('ANTHROPIC_API_KEY=sk-secret-value-123\n'));
        expect(envText, contains('ANTHROPIC_PATTERN=$pattern\n'));
        expect(envText, contains('CLAUDE_CONFIG_DIR=${harness.config.path}'));
        expect(envText, contains('PATH=${shim.path}:/usr/bin:/bin'));
        expect(envText, isNot(contains('SECRET_OTHER')));

        expect(
          await run.sendLine(userLine(claudeUuid(), 'SCRIPT:text')),
          ClaudeSendOutcome.written,
        );
        await waitFor(
          () =>
              log.existsSync() &&
              log.readAsStringSync().contains(
                '--unit=codewalk-claude-watch-${run.runId}',
              ) &&
              log.readAsStringSync().contains(
                '--unit=codewalk-claude-write-${run.runId}-',
              ),
          reason: 'watchdog and writer with systemd',
        );
        final entries = [
          for (final line in log.readAsLinesSync())
            (jsonDecode(line) as List<Object?>).cast<String>(),
        ];
        final all = [for (final entry in entries) ...entry];
        expect(all, contains('--expand-environment=no'));
        expect(
          all,
          containsAll([
            '--setenv=PATH',
            '--setenv=CLAUDE_CONFIG_DIR',
            '--setenv=ANTHROPIC_API_KEY',
            '--setenv=ANTHROPIC_PATTERN',
            '--setenv=CLAUDE_CODE_TEST_FLAG',
            '--setenv=HTTP_PROXY',
          ]),
        );
        expect(
          all.where(
            (arg) =>
                arg.startsWith('--setenv=') &&
                arg.substring('--setenv='.length).contains('='),
          ),
          isEmpty,
        );
        final launchArgs = entries.firstWhere(
          (entry) => entry.contains('--unit=codewalk-claude-${run.runId}'),
        );
        expect(launchArgs, contains('--expand-environment=no'));
        final watchArgs = entries.firstWhere(
          (entry) =>
              entry.contains('--unit=codewalk-claude-watch-${run.runId}'),
        );
        expect(watchArgs, contains('--expand-environment=no'));
        final writeArgs = entries.firstWhere(
          (entry) => entry.any(
            (arg) =>
                arg.startsWith('--unit=codewalk-claude-write-${run.runId}-'),
          ),
        );
        expect(writeArgs, contains('--expand-environment=no'));
        final joined = all.join('\n');
        for (final secret in [
          'sk-secret-value-123',
          'line one',
          'line two',
          'proxy.invalid',
          'not-forwarded',
        ]) {
          expect(joined, isNot(contains(secret)), reason: secret);
        }
        expect((await run.state()).alive, isTrue);
        await run.stop();
      });

      test('[${shell.name}] systemd detach refuses a systemd-run without '
          '--expand-environment and passes no secret in argv', () async {
        final temp = claudeTestTemp('cc-shim-');
        addTearDown(() => temp.deleteSync(recursive: true));
        final shim = Directory('${temp.path}/bin')..createSync();
        _writeExecutable(
          File('${shim.path}/loginctl'),
          '#!/bin/sh\nprintf "Linger=yes\\n"\n',
        );
        _writeExecutable(
          File('${shim.path}/busctl'),
          '#!/bin/sh\nprintf "b true\\n"\n',
        );
        final log = File('${temp.path}/systemd.log');
        _writeExecutable(File('${shim.path}/systemd-run'), r'''#!/bin/sh
if [ "$1" = "--help" ]; then
  printf '%s\n' '--setenv=NAME[=VALUE] --user --collect --quiet --unit=NAME'
  exit 0
fi
if [ -n "${SYSTEMD_RUN_LOG:-}" ]; then
  printf '%s\n' "$*" >> "$SYSTEMD_RUN_LOG"
fi
exit 0
''');
        final harness = TestHarness.create(
          shell,
          extraEnv: {
            'PATH': '${shim.path}:/usr/bin:/bin',
            'SYSTEMD_RUN_LOG': log.path,
            'ANTHROPIC_API_KEY': 'sk-secret-value-123',
            'HTTP_PROXY': 'http://proxy.invalid:8080',
          },
        );
        addTearDown(harness.dispose);
        final session = claudeUuid();
        final runId = claudeUuid();
        Object? error;
        try {
          await harness.runs().launch(
            claudePath: harness.claudePath,
            sessionId: session,
            runId: runId,
            projectDir: harness.project.path,
          );
        } on Object catch (caught) {
          error = caught;
        }
        expect(error, isA<ClaudeRunException>());
        expect(
          (error! as ClaudeRunException).stderr,
          contains('--expand-environment=no'),
        );
        expect(
          Directory('${harness.stateRoot}/$session/$runId').existsSync(),
          isFalse,
        );
        if (log.existsSync()) {
          final argv = log.readAsStringSync();
          expect(argv, isNot(contains('sk-secret-value-123')));
          expect(argv, isNot(contains('proxy.invalid')));
        }
      });

      test('[${shell.name}] writer fails fast when systemd-run is '
          'unsupported or lingering is missing', () async {
        for (final (busctl, loginctl, message) in [
          (
            'printf "b true\\n"',
            'printf "Linger=yes\\n"',
            '--expand-environment=no',
          ),
          ('exit 1', 'printf "Linger=yes\\n"', '--expand-environment=no'),
          ('printf "b true\\n"', 'printf "Linger=no\\n"', 'KillUserProcesses'),
        ]) {
          final temp = claudeTestTemp('cc-shim-');
          addTearDown(() => temp.deleteSync(recursive: true));
          final shim = Directory('${temp.path}/bin')..createSync();
          _writeExecutable(
            File('${shim.path}/loginctl'),
            '#!/bin/sh\n$loginctl\n',
          );
          _writeExecutable(File('${shim.path}/busctl'), '#!/bin/sh\n$busctl\n');
          _writeExecutable(File('${shim.path}/systemd-run'), r'''#!/bin/sh
if [ "$1" = "--help" ]; then
  printf '%s\n' '--setenv=NAME[=VALUE] --user --collect --quiet --unit=NAME'
  exit 0
fi
exit 0
''');
          final harness = TestHarness.create(
            shell,
            extraEnv: {'PATH': '${shim.path}:/usr/bin:/bin'},
          );
          addTearDown(harness.dispose);
          final rdir = Directory(
            '${harness.stateRoot}/${claudeUuid()}/${claudeUuid()}',
          )..createSync(recursive: true);
          final bytes = utf8.encode(userLine(claudeUuid(), 'SCRIPT:text'));
          final watch = Stopwatch()..start();
          final result = await harness.runs().shell.run(
            claudeWriteScript,
            [rdir.path, '${bytes.length}', 'line', ''],
            stdin: bytes,
            timeout: const Duration(seconds: 8),
          );
          watch.stop();
          expect(result.exitCode, 1, reason: message);
          expect(result.stderrText, contains(message));
          expect(watch.elapsed, lessThan(const Duration(seconds: 5)));
          final files = Directory(
            '${rdir.path}/msg',
          ).listSync().whereType<File>().toList();
          expect(
            files.where((file) => file.path.endsWith('.part')),
            isEmpty,
            reason: 'no staged payload left',
          );
          final statuses = files
              .where((file) => file.path.endsWith('.status'))
              .toList();
          expect(statuses, hasLength(1), reason: 'status written');
          expect(statuses.single.readAsStringSync().trim(), '1');
        }
      });

      test(
        '[${shell.name}] probe reads KillUserProcesses from the logind Manager',
        () async {
          final temp = claudeTestTemp('cc-shim-');
          addTearDown(() => temp.deleteSync(recursive: true));
          final shim = Directory('${temp.path}/bin')..createSync();
          _writeExecutable(
            File('${shim.path}/loginctl'),
            '#!/bin/sh\nprintf "Linger=no\\n"\n',
          );
          _writeExecutable(
            File('${shim.path}/busctl'),
            '#!/bin/sh\nprintf "b true\\n"\n',
          );
          final harness = TestHarness.create(
            shell,
            installClaude: false,
            extraEnv: {'PATH': '${shim.path}:/usr/bin:/bin'},
          );
          addTearDown(harness.dispose);
          final raw = await harness.runs().shell.run(
            claudeProbeScript,
            const [],
          );
          expect(raw.exitCode, 0, reason: raw.stderrText);
          final decoded = jsonDecode(raw.stdoutText) as Map;
          expect(decoded['killUserProcesses'], isTrue);
          expect(decoded['linger'], isFalse);
          _writeExecutable(
            File('${shim.path}/busctl'),
            '#!/bin/sh\nprintf "b false\\n"\n',
          );
          final rawFalse = await harness.runs().shell.run(
            claudeProbeScript,
            const [],
          );
          final decodedFalse = jsonDecode(rawFalse.stdoutText) as Map;
          expect(decodedFalse['killUserProcesses'], isFalse);
        },
      );

      test('[${shell.name}] unknown KillUserProcesses uses systemd-run when '
          'lingering', () async {
        final temp = claudeTestTemp('cc-shim-');
        addTearDown(() => temp.deleteSync(recursive: true));
        final shim = Directory('${temp.path}/bin')..createSync();
        _writeExecutable(
          File('${shim.path}/loginctl'),
          '#!/bin/sh\nprintf "Linger=yes\\n"\n',
        );
        _writeExecutable(File('${shim.path}/busctl'), '#!/bin/sh\nexit 1\n');
        _writeExecutable(File('${shim.path}/systemd-run'), r'''#!/bin/sh
if [ "$1" = "--help" ]; then
  printf '%s\n' '--setenv=NAME[=VALUE] --expand-environment=BOOL --user --collect --quiet'
  exit 0
fi
if [ -n "${SYSTEMD_RUN_LOG:-}" ]; then
  printf '%s\n' "$*" >> "$SYSTEMD_RUN_LOG"
fi
while [ "$#" -gt 0 ]; do
  case "$1" in
    --unit=*|--user|--collect|--quiet) shift ;;
    --*) shift ;;
    *) break ;;
  esac
done
nohup "$@" </dev/null >/dev/null 2>&1 &
exit 0
''');
        final log = File('${temp.path}/systemd.log');
        final harness = TestHarness.create(
          shell,
          extraEnv: {
            'PATH': '${shim.path}:/usr/bin:/bin',
            'SYSTEMD_RUN_LOG': log.path,
          },
        );
        addTearDown(harness.dispose);
        final runs = harness.runs();
        final run = await harness.launch(manager: runs);
        final unit = 'codewalk-claude-${run.runId}';
        await waitFor(
          () =>
              log.existsSync() &&
              log.readAsStringSync().contains('--unit=$unit '),
          reason: 'systemd launch with unknown kill value',
        );
        await run.stop();
      });

      test(
        '[${shell.name}] unknown KillUserProcesses without linger uses setsid',
        () async {
          final temp = claudeTestTemp('cc-shim-');
          addTearDown(() => temp.deleteSync(recursive: true));
          final shim = Directory('${temp.path}/bin')..createSync();
          _writeExecutable(
            File('${shim.path}/loginctl'),
            '#!/bin/sh\nprintf "Linger=no\\n"\n',
          );
          _writeExecutable(File('${shim.path}/busctl'), '#!/bin/sh\nexit 1\n');
          _writeExecutable(
            File('${shim.path}/systemd-run'),
            '#!/bin/sh\nprintf used >> "\$SYSTEMD_RUN_LOG"\nexit 1\n',
          );
          final log = File('${temp.path}/systemd.log');
          final harness = TestHarness.create(
            shell,
            extraEnv: {
              'PATH': '${shim.path}:/usr/bin:/bin',
              'SYSTEMD_RUN_LOG': log.path,
            },
          );
          addTearDown(harness.dispose);
          final runs = harness.runs();
          final run = await harness.launch(manager: runs);
          expect(log.existsSync(), isFalse);
          await run.stop();
        },
      );

      test(
        '[${shell.name}] agents returns the JSON file named by env',
        () async {
          final harness = TestHarness.create(shell);
          addTearDown(harness.dispose);
          final file = File('${harness.temp.path}/agents.json')
            ..writeAsStringSync(
              jsonEncode([
                {'pid': 42, 'sessionId': 'abc', 'kind': 'interactive'},
              ]),
            );
          final runs = harness.runs(
            environment: {'FAKE_CLAUDE_AGENTS_FILE': file.path},
          );
          final stdout = await runs.agents(fakeClaudePath());
          expect(jsonDecode(stdout), [
            {'pid': 42, 'sessionId': 'abc', 'kind': 'interactive'},
          ]);
          expect(() => claudeParseAgents('not json'), throwsFormatException);
          expect(() => claudeParseAgents(''), throwsFormatException);
          for (final bad in [
            '[{}]',
            '[1]',
            '[{"sessionId":1}]',
            '[{"pid":42}]',
            '[{"sessionId":"","pid":42}]',
            '[{"sessionId":"abc","pid":0}]',
            '[{"sessionId":"abc","pid":null}]',
            '[{"sessionId":"abc","pid":"42"}]',
            '[{"sessionId":"x","pid":"7"}]',
            '[{"sessionId":"x","pid":0}]',
            '[{"sessionId":"x","pid":7.5}]',
            '[{"sessionId":42,"pid":42}]',
            '[{"sessionId":"abc","pid":42}, null]',
          ]) {
            expect(
              () => claudeParseAgents(bad),
              throwsFormatException,
              reason: bad,
            );
          }
          expect(
            claudeParseAgents(
              '[{"session_id":"abc","pid":42}]',
            ).single.sessionId,
            'abc',
          );
          expect(
            claudeParseAgents('[{"sessionId":"abc","pid":42}]').single.pid,
            42,
          );
          // Real Claude Code 2.1.352 shape, redacted: background agents have
          // no pid.
          const fixture =
              '[{"id":"agent-1","cwd":"/redacted/a","kind":'
              '"background","startedAt":1700000000,"sessionId":'
              '"11111111-1111-4111-8111-111111111111","name":"bg",'
              '"state":"running"},{"pid":165062,"cwd":"/redacted/b","kind":'
              '"interactive","startedAt":1700000001,"sessionId":'
              '"22222222-2222-4222-8222-222222222222","name":"one",'
              '"status":"idle"},{"pid":194507,"cwd":"/redacted/c","kind":'
              '"interactive","startedAt":1700000002,"sessionId":'
              '"33333333-3333-4333-8333-333333333333","name":"two",'
              '"status":"busy"}]';
          final agents = claudeParseAgents(fixture);
          expect(agents, hasLength(3));
          expect(agents[0].pid, isNull);
          expect(agents[0].status, 'running');
          expect(agents[1].pid, 165062);
          expect(agents[1].status, 'idle');
          expect(agents[2].pid, 194507);
          final bgRef = sessionRef('11111111-1111-4111-8111-111111111111');
          final bgOwner = claudeExternalOwner(bgRef, agents, {165062});
          expect(bgOwner, isNotNull);
          expect(bgOwner!.pid, isNull);
          expect(bgOwner.kind, 'background');
          expect(bgOwner.reason, isNot(contains('null')));
          // A pid-less record for our session is still an external holder.
          expect(claudeExternalOwner(bgRef, agents, {165062}), isNotNull);
          final ownRef = sessionRef('22222222-2222-4222-8222-222222222222');
          expect(claudeExternalOwner(ownRef, agents, {165062}), isNull);
          // A pid-less agent is never "own", even beside our matching pid.
          final mixed = claudeParseAgents(
            '[{"sessionId":"22222222-2222-4222-8222-222222222222",'
            '"kind":"background","id":"agent-2"},'
            '{"pid":165062,"sessionId":'
            '"22222222-2222-4222-8222-222222222222","kind":"interactive"}]',
          );
          final mixedOwner = claudeExternalOwner(ownRef, mixed, {165062});
          expect(mixedOwner, isNotNull);
          expect(mixedOwner!.pid, isNull);
          final otherRef = sessionRef('33333333-3333-4333-8333-333333333333');
          expect(claudeExternalOwner(otherRef, agents, {165062})!.pid, 194507);
        },
      );
    }
  });

  test('canDetach requires systemd-run and linger with KillUserProcesses', () {
    ClaudeProbe probe({
      bool kill = true,
      bool linger = true,
      bool systemd = true,
    }) => ClaudeProbe.fromJson({
      'helpers': {'systemd-run': systemd, 'setsid': true, 'perl': true},
      'killUserProcesses': kill,
      'linger': linger,
    });
    expect(probe().canDetach, isTrue);
    expect(probe(linger: false).canDetach, isFalse);
    expect(probe(systemd: false).canDetach, isFalse);
    expect(probe(kill: false, linger: false, systemd: false).canDetach, isTrue);

    ClaudeProbe unknown({required bool linger, required bool systemd}) =>
        ClaudeProbe.fromJson({
          'helpers': {'systemd-run': systemd, 'setsid': false, 'perl': false},
          'killUserProcesses': null,
          'linger': linger,
        });
    expect(unknown(linger: true, systemd: true).canDetach, isTrue);
    expect(unknown(linger: false, systemd: true).canDetach, isFalse);
  });

  test('on this computer a run needs no lingering to go on (#763)', () {
    ClaudeProbe local(Map<String, bool> helpers) => ClaudeProbe.fromJson({
      'helpers': helpers,
      'killUserProcesses': true,
      'linger': false,
      'local': true,
    });
    expect(local({'setsid': true}).canDetach, isTrue);
    expect(local({'perl': true}).canDetach, isTrue);
    expect(local({'systemd-run': true}).canDetach, isFalse);
  });

  test('the watchdog defaults to a 60 second interval', () {
    expect(
      claudeLaunchScript,
      contains('CODEWALK_CLAUDE_WATCHDOG_INTERVAL:-60'),
    );
  });
}

void _writeExecutable(File file, String text) {
  file.writeAsStringSync(text);
  Process.runSync('chmod', ['755', file.path]);
}

void _writeFaithfulSystemdRun(File file) {
  _writeExecutable(file, r'''#!/usr/bin/env python3
import json, os, re, subprocess, sys
argv = sys.argv[1:]
if '--help' in argv:
    if os.environ.get('SYSTEMD_RUN_NO_EXPAND') == '1':
        print('--setenv=NAME[=VALUE] --user --collect --quiet --unit=NAME')
    else:
        print('--setenv=NAME[=VALUE] --expand-environment=BOOL --user --collect --quiet --unit=NAME')
    sys.exit(0)
log = os.environ.get('SYSTEMD_RUN_LOG')
if log:
    with open(log, 'a', encoding='utf-8') as handle:
        handle.write(json.dumps(argv) + '\n')
expand = True
i = 0
selected = {}
while i < len(argv):
    arg = argv[i]
    if arg == '--expand-environment=no':
        expand = False
        i += 1
        continue
    if arg == '--expand-environment=yes':
        expand = True
        i += 1
        continue
    if arg in ('--user', '--collect', '--quiet'):
        i += 1
        continue
    if arg.startswith('--unit='):
        i += 1
        continue
    if arg.startswith('--setenv='):
        spec = arg[len('--setenv='):]
        if '=' in spec:
            name, value = spec.split('=', 1)
            selected[name] = value
        else:
            selected[spec] = os.environ.get(spec, '')
        i += 1
        continue
    if arg == '--':
        i += 1
        break
    if arg.startswith('--'):
        i += 1
        continue
    break
command = argv[i:]
base = {
    'PATH': '/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin',
    'HOME': os.environ.get('HOME', '/tmp'),
    'USER': os.environ.get('USER', 'user'),
    'LANG': os.environ.get('LANG', 'C.UTF-8'),
    'TMPDIR': os.environ.get('TMPDIR', '/tmp'),
}
child = dict(base)
child.update(selected)
if expand:
    pattern = re.compile(r'\$\$|\$\{([A-Za-z_][A-Za-z0-9_]*)\}|\$([A-Za-z_][A-Za-z0-9_]*)')
    def substitute(match):
        if match.group(0) == '$$':
            return '$'
        name = match.group(1) or match.group(2)
        return child.get(name, '')
    command = [pattern.sub(substitute, part) for part in command]
if not command:
    sys.exit(1)
subprocess.Popen(
    command,
    env=child,
    stdin=subprocess.DEVNULL,
    stdout=subprocess.DEVNULL,
    stderr=subprocess.DEVNULL,
    start_new_session=True,
)
sys.exit(0)
''');
}
