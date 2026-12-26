import 'dart:convert';
import 'dart:io';

import 'package:harness_claude/harness_claude.dart';
import 'package:harness_claude/src/claude_mutation_scripts.dart';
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
          final temp = claudeTestTemp('cc-shim-');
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
          final temp = claudeTestTemp('cc-shim-');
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

      test(
        'aged empty-owner locks are reaped past the live-owner wait limit',
        () async {
          final launchHarness = make();
          final session = claudeUuid();
          final lock = Directory(
            '${launchHarness.stateRoot}/$session/.launch.lock',
          )..createSync(recursive: true);
          Process.runSync('touch', ['-d', '17 seconds ago', lock.path]);
          final runs = launchHarness.runs();

          final writeHarness = make();
          final run = await writeHarness.launch();
          final writeLock = Directory('${run.runDir}/lock')
            ..createSync(recursive: true);
          Process.runSync('touch', ['-d', '17 seconds ago', writeLock.path]);
          final line = userLine(claudeUuid(), 'SCRIPT:text');

          final launching = launchHarness.launch(
            manager: runs,
            sessionId: session,
          );
          final sending = run.sendLine(line);
          final launched = await launching.timeout(const Duration(seconds: 25));
          expect(launched.pid, isNotNull);
          expect(lock.existsSync(), isFalse);
          expect(
            await sending.timeout(const Duration(seconds: 25)),
            ClaudeSendOutcome.written,
          );
          final journal = File('${run.runDir}/in.jsonl').readAsStringSync();
          expect(journal, contains(line.trim()));
          expect(writeLock.existsSync(), isFalse);
          await run.stop();
        },
        timeout: const Timeout(Duration(seconds: 60)),
      );

      test(
        'aged empty reap markers are reaped within the extended budget',
        () async {
          final launchHarness = make();
          final session = claudeUuid();
          final lock = Directory(
            '${launchHarness.stateRoot}/$session/.launch.lock',
          )..createSync(recursive: true);
          File('${lock.path}/pid').writeAsStringSync('999999999\n');
          final reap = Directory('${lock.path}.reap')..createSync();
          Process.runSync('touch', ['-d', '25 seconds ago', reap.path]);
          final runs = launchHarness.runs();

          final writeHarness = make();
          final run = await writeHarness.launch();
          final writeLock = Directory('${run.runDir}/lock')
            ..createSync(recursive: true);
          File('${writeLock.path}/pid').writeAsStringSync('999999999\n');
          final writeReap = Directory('${writeLock.path}.reap')..createSync();
          Process.runSync('touch', ['-d', '25 seconds ago', writeReap.path]);
          final line = userLine(claudeUuid(), 'SCRIPT:text');

          final launching = launchHarness.launch(
            manager: runs,
            sessionId: session,
          );
          final sending = run.sendLine(line);
          final launched = await launching.timeout(const Duration(seconds: 20));
          expect(launched.pid, isNotNull);
          expect(lock.existsSync(), isFalse);
          expect(reap.existsSync(), isFalse);
          expect(
            await sending.timeout(const Duration(seconds: 20)),
            ClaudeSendOutcome.written,
          );
          final journal = File('${run.runDir}/in.jsonl').readAsStringSync();
          expect(journal, contains(line.trim()));
          expect(writeLock.existsSync(), isFalse);
          await run.stop();
        },
        timeout: const Timeout(Duration(seconds: 45)),
      );

      test('a live-owner lock still times out promptly', () async {
        final owner = await Process.start('sleep', ['60']);
        addTearDown(() async {
          owner.kill(ProcessSignal.sigkill);
          await owner.exitCode;
        });
        final boot = File(
          '/proc/sys/kernel/random/boot_id',
        ).readAsStringSync().trim();

        final launchHarness = make();
        final session = claudeUuid();
        final lock = Directory(
          '${launchHarness.stateRoot}/$session/.launch.lock',
        )..createSync(recursive: true);
        File('${lock.path}/pid').writeAsStringSync('${owner.pid}\n');
        File('${lock.path}/boot').writeAsStringSync('$boot\n');
        final runs = launchHarness.runs();

        final writeHarness = make();
        final run = await writeHarness.launch();
        final writeLock = Directory('${run.runDir}/lock')
          ..createSync(recursive: true);
        File('${writeLock.path}/pid').writeAsStringSync('${owner.pid}\n');
        File('${writeLock.path}/boot').writeAsStringSync('$boot\n');
        final line = userLine(claudeUuid(), 'SCRIPT:text');

        Object? launchError;
        final starting = launchHarness
            .launch(manager: runs, sessionId: session)
            .then<void>(
              (_) {},
              onError: (Object error) {
                launchError = error;
              },
            );
        ClaudeSendOutcome? outcome;
        final sending = run.sendLine(line).then<void>((value) {
          outcome = value;
        });
        // Both scripts count 1000 centiseconds of sleep for a live owner.
        // Each of its retries also runs shell commands, which took as long again
        // on a slow CI machine (#642). The bound only tells an end from a hang.
        const liveOwnerBudget = Duration(milliseconds: 1000 * 10);
        final upperBound = liveOwnerBudget * 3;
        final watch = Stopwatch()..start();
        await Future.wait<void>([
          starting,
          sending,
        ]).timeout(upperBound + const Duration(seconds: 5));
        watch.stop();
        expect(launchError, isA<ClaudeRunException>());
        expect(
          (launchError! as ClaudeRunException).stderr,
          contains('session launch lock timed out'),
        );
        expect(outcome, ClaudeSendOutcome.uncertain);
        expect(watch.elapsed, greaterThanOrEqualTo(const Duration(seconds: 8)));
        expect(watch.elapsed, lessThan(upperBound));
        expect(lock.existsSync(), isTrue);
        expect(writeLock.existsSync(), isTrue);
        await run.stop();
      }, timeout: const Timeout(Duration(seconds: 50)));

      test(
        'an abandoned lock expires with the find and stat of macOS',
        () async {
          final rig = make();
          final shim = Directory('${rig.temp.path}/shim')..createSync();
          _writeExecutable(File('${shim.path}/find'), r'''#!/bin/sh
case "$*" in *-mmin*.*) exit 1 ;; esac
exec /usr/bin/find "$@"
''');
          _writeExecutable(File('${shim.path}/stat'), r'''#!/bin/sh
[ "$1 $2" = '-f %m' ] || exit 1
exec /usr/bin/stat -c %Y "$3"
''');
          rig.env['PATH'] = '${shim.path}:${rig.env['PATH']}';
          final session = claudeUuid();
          final lock = Directory('${rig.stateRoot}/$session/.launch.lock')
            ..createSync(recursive: true);
          Process.runSync('touch', ['-d', '2 minutes ago', lock.path]);
          final run = await rig
              .launch(sessionId: session)
              .timeout(const Duration(seconds: 8));
          expect(lock.existsSync(), isFalse);
          final writing = Directory('${run.runDir}/lock')..createSync();
          Process.runSync('touch', ['-d', '2 minutes ago', writing.path]);
          expect(
            await run
                .sendLine(userLine(claudeUuid(), 'SCRIPT:text'))
                .timeout(const Duration(seconds: 8)),
            ClaudeSendOutcome.written,
          );
          expect(writing.existsSync(), isFalse);
        },
      );

      group('one process holds a lock though mkdir let several pass:', () {
        late TestHarness rig;

        setUp(() {
          rig = make();
          final shim = Directory('${rig.temp.path}/shim')..createSync();
          // Like that of uutils: it looks first, and takes a lost race for
          // success. The loser may find the folder just as its holder leaves.
          _writeExecutable(File('${shim.path}/mkdir'), r'''#!/bin/sh
for last; do :; done
case "$last" in
  */.launch.lock|*/lock|*.reap) ;;
  *) exec /bin/mkdir "$@" ;;
esac
[ ! -e "$last" ] || exit 1
sleep 0.05
/bin/mkdir "$@" 2>/dev/null || { [ -d "$last" ] && sleep 0.05; }
''');
          _writeExecutable(
            File('${shim.path}/rmdir'),
            '#!/bin/sh\nsleep 0.05\nexec /bin/rmdir "\$@"\n',
          );
          // The writer calls it between looking for an answer and adding one.
          _writeExecutable(
            File('${shim.path}/basename'),
            '#!/bin/sh\nsleep 0.1\nexec /usr/bin/basename "\$@"\n',
          );
          rig.env['PATH'] = '${shim.path}:${rig.env['PATH']}';
        });

        void plantStale(String path) {
          Directory(path).createSync(recursive: true);
          File('$path/pid').writeAsStringSync('999999999\n');
          File('$path/boot').writeAsStringSync('oldboot\n');
        }

        test('launch', () async {
          for (final stale in [false, true]) {
            final session = claudeUuid();
            final lock = '${rig.stateRoot}/$session/.launch.lock';
            if (stale) plantStale(lock);
            final results = await Future.wait([
              for (var i = 0; i < 4; i++)
                rig.runs().shell.run(claudeLaunchScript, [
                  rig.claudePath,
                  session,
                  claudeUuid(),
                  'session-id',
                  'default',
                  '',
                  '',
                  '',
                  rig.project.path,
                ]),
            ]);
            for (final result in results) {
              if (result.exitCode != 0) continue;
              final pid = (jsonDecode(result.stdoutText) as Map)['pid'] as int;
              Process.killPid(pid, ProcessSignal.sigkill);
            }
            expect([for (final result in results) result.exitCode]..sort(), [
              0,
              4,
              4,
              4,
            ], reason: 'stale: $stale');
            expect(Directory(lock).existsSync(), isFalse);
            expect(Directory('$lock.reap').existsSync(), isFalse);
          }
        });

        test('answers', () async {
          final run = await rig.launch();
          final journal = File('${run.runDir}/in.jsonl');
          for (final stale in [false, true]) {
            final id = claudeUuid();
            if (stale) plantStale('${run.runDir}/lock');
            final outcomes = await Future.wait([
              for (var i = 0; i < 4; i++)
                run.sendAnswer(id, denyLine(id, 'No $i')),
            ]);
            expect(
              outcomes.where((one) => one == ClaudeSendOutcome.written),
              hasLength(1),
              reason: 'stale: $stale, $outcomes',
            );
            expect(
              journal.readAsLinesSync().where((line) => line.contains(id)),
              hasLength(1),
            );
            expect(Directory('${run.runDir}/lock').existsSync(), isFalse);
          }
        });

        test('transcript changes', () async {
          final session = claudeUuid();
          final busy = '${rig.temp.path}/busy';
          final claude = File('${rig.temp.path}/claude');
          // The listing runs under the lock.
          _writeExecutable(
            claude,
            '#!/bin/sh\n'
            '(set -C; : > "$busy") 2>/dev/null || : > "$busy.twice"\n'
            'sleep 0.05\nrm -f "$busy"\nprintf "[]"\n',
          );
          final transcript = File(
            '${rig.config.path}/projects/p/$session.jsonl',
          )..createSync(recursive: true);
          transcript.writeAsStringSync('{"sessionId":"$session"}\n');
          for (final stale in [false, true]) {
            if (stale) plantStale('${rig.stateRoot}/$session/.launch.lock');
            final results = await Future.wait([
              for (var i = 0; i < 4; i++)
                rig.runs().shell.run(claudeMutateTranscriptScript, [
                  claude.path,
                  session,
                  'rename',
                  '{"title":"$i"}',
                ]),
            ]);
            expect([
              for (final result in results) result.exitCode,
            ], everyElement(0));
            expect(
              File('$busy.twice').existsSync(),
              isFalse,
              reason: 'held twice, stale: $stale',
            );
          }
        });
      });
    });
  }
}
