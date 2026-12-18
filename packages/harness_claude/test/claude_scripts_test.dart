import 'dart:convert';
import 'dart:io';

import 'package:harness_claude/harness_claude.dart';
import 'package:test/test.dart';

import 'support/claude_harness.dart';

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
        final temp = Directory('/tmp/opencode').createTempSync('cc-quote-');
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
          final temp = Directory('/tmp/opencode').createTempSync('cc-shim-');
          addTearDown(() => temp.deleteSync(recursive: true));
          final shim = Directory('${temp.path}/bin')..createSync();
          _writeExecutable(
            File('${shim.path}/loginctl'),
            '#!/bin/sh\nprintf "KillUserProcesses=yes\\nLinger=no\\n"\n',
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
          final temp = Directory('/tmp/opencode').createTempSync('cc-shim-');
          addTearDown(() => temp.deleteSync(recursive: true));
          final shim = Directory('${temp.path}/bin')..createSync();
          _writeExecutable(
            File('${shim.path}/loginctl'),
            '#!/bin/sh\nprintf "KillUserProcesses=yes\\nLinger=yes\\n"\n',
          );
          _writeExecutable(File('${shim.path}/systemd-run'), r'''#!/bin/sh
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
          await waitFor(
            () => log.readAsStringSync().contains(
              '--unit=codewalk-claude-watch-${run.runId}',
            ),
            reason: 'systemd watchdog',
          );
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
          expect((await run.state()).alive, isTrue);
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
