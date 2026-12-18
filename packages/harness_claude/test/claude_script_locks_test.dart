import 'dart:convert';
import 'dart:io';

import 'package:harness_claude/harness_claude.dart';
import 'package:test/test.dart';

import 'support/claude_harness.dart';

void _writeExecutable(File file, String text) {
  file.writeAsStringSync(text);
  Process.runSync('chmod', ['755', file.path]);
}

void main() {
  for (final shell in availableShells()) {
    group('[${shell.name}] script lock reaping', () {
      late TestHarness harness;

      TestHarness make({Map<String, String> extraEnv = const {}}) {
        final created = TestHarness.create(shell, extraEnv: extraEnv);
        addTearDown(created.dispose);
        return created;
      }

      test(
        'reaping a stale empty launch lock keeps a fresh lock in place',
        () async {
          final temp = Directory('/tmp/opencode').createTempSync('cc-shim-');
          addTearDown(() => temp.deleteSync(recursive: true));
          final shim = Directory('${temp.path}/bin')..createSync();
          final realMkdir =
              (Process.runSync('/bin/sh', ['-c', 'command -v mkdir']).stdout
                      as String)
                  .trim();
          final go = File('${temp.path}/go');
          _writeExecutable(File('${shim.path}/mkdir'), r'''#!/bin/sh
"$REAL_MKDIR" "$@" || exit $?
case "$*" in
  *.reap)
    if [ ! -f "$REAP_PAUSED" ]; then
      : > "$REAP_PAUSED"
      i=0
      while [ ! -f "$REAP_GO" ] && [ "$i" -lt 500 ]; do
        sleep 0.02
        i=$((i + 1))
      done
    fi
    ;;
esac
exit 0
''');
          addTearDown(() {
            if (!go.existsSync()) go.writeAsStringSync('go');
          });
          harness = make(
            extraEnv: {
              'PATH':
                  '${shim.path}:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin',
              'REAL_MKDIR': realMkdir,
              'REAP_PAUSED': '${temp.path}/paused',
              'REAP_GO': go.path,
            },
          );
          final session = claudeUuid();
          final lock = Directory('${harness.stateRoot}/$session/.launch.lock')
            ..createSync(recursive: true);
          Process.runSync('touch', ['-d', '2 minutes ago', lock.path]);
          final launch = harness.runs().shell.run(claudeLaunchScript, [
            harness.claudePath,
            session,
            claudeUuid(),
            'session-id',
            'default',
            '',
            '',
            '',
            harness.project.path,
          ]);
          await waitFor(
            () => File('${temp.path}/paused').existsSync(),
            reason: 'launch reaper paused after mkdir',
          );
          lock.deleteSync(recursive: true);
          lock.createSync();
          go.writeAsStringSync('go');
          await Future<void>.delayed(const Duration(milliseconds: 300));
          expect(
            lock.existsSync(),
            isTrue,
            reason: 'fresh empty lock survives stale reap',
          );
          expect(File('${lock.path}/pid').existsSync(), isFalse);
          Process.runSync('touch', ['-d', '2 minutes ago', lock.path]);
          final result = await launch.timeout(const Duration(seconds: 8));
          expect(result.exitCode, 0, reason: result.stderrText);
          expect(lock.existsSync(), isFalse);
          final pid = (jsonDecode(result.stdoutText) as Map)['pid'] as int;
          Process.killPid(pid, ProcessSignal.sigkill);
        },
      );

      test(
        'reaping a stale empty writer lock keeps a fresh lock in place',
        () async {
          final temp = Directory('/tmp/opencode').createTempSync('cc-shim-');
          addTearDown(() => temp.deleteSync(recursive: true));
          final shim = Directory('${temp.path}/bin')..createSync();
          final realMkdir =
              (Process.runSync('/bin/sh', ['-c', 'command -v mkdir']).stdout
                      as String)
                  .trim();
          final go = File('${temp.path}/go');
          _writeExecutable(File('${shim.path}/mkdir'), r'''#!/bin/sh
"$REAL_MKDIR" "$@" || exit $?
case "$*" in
  *.reap)
    if [ ! -f "$REAP_PAUSED" ]; then
      : > "$REAP_PAUSED"
      i=0
      while [ ! -f "$REAP_GO" ] && [ "$i" -lt 500 ]; do
        sleep 0.02
        i=$((i + 1))
      done
    fi
    ;;
esac
exit 0
''');
          addTearDown(() {
            if (!go.existsSync()) go.writeAsStringSync('go');
          });
          harness = make(
            extraEnv: {
              'PATH':
                  '${shim.path}:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin',
              'REAL_MKDIR': realMkdir,
              'REAP_PAUSED': '${temp.path}/paused',
              'REAP_GO': go.path,
            },
          );
          final run = await harness.launch();
          final lock = Directory('${run.runDir}/lock')..createSync();
          Process.runSync('touch', ['-d', '2 minutes ago', lock.path]);
          final line = userLine(claudeUuid(), 'SCRIPT:text');
          final sending = run.sendLine(line);
          await waitFor(
            () => File('${temp.path}/paused').existsSync(),
            reason: 'writer reaper paused after mkdir',
          );
          lock.deleteSync(recursive: true);
          lock.createSync();
          go.writeAsStringSync('go');
          await Future<void>.delayed(const Duration(milliseconds: 300));
          expect(
            lock.existsSync(),
            isTrue,
            reason: 'fresh empty lock survives stale reap',
          );
          expect(File('${lock.path}/pid').existsSync(), isFalse);
          Process.runSync('touch', ['-d', '2 minutes ago', lock.path]);
          expect(
            await sending.timeout(const Duration(seconds: 8)),
            ClaudeSendOutcome.written,
          );
          final journal = File('${run.runDir}/in.jsonl').readAsStringSync();
          expect(journal, contains(line.trim()));
          expect(lock.existsSync(), isFalse);
          await run.stop();
        },
      );
    });
  }
}
