import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:harness_claude/harness_claude.dart';
import 'package:test/test.dart';

import 'support/claude_harness.dart';

Future<void> _waitUntil(
  Future<bool> Function() condition, {
  Duration timeout = const Duration(seconds: 10),
  String reason = 'state',
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!(await condition())) {
    if (DateTime.now().isAfter(deadline)) {
      throw TimeoutException('Timed out waiting for $reason');
    }
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

void _writeExecutable(File file, String text) {
  file.writeAsStringSync(text);
  Process.runSync('chmod', ['755', file.path]);
}

List<String> _lineTexts(List<ClaudeAttachmentEvent> events) => [
  for (final event in events)
    if (event is ClaudeLogLineEvent) event.line,
];

/// The journal of [run] holds what its launch sent and nothing else, so
/// neither does its answer.
void expectNothingWritten(ClaudeRun run) {
  expect(File('${run.runDir}/in.jsonl').readAsLinesSync(), [
    contains('"subtype":"initialize"'),
  ]);
  expect(
    File('${run.runDir}/out.jsonl').readAsStringSync(),
    isNot(contains('"type":"user"')),
  );
}

void main() {
  for (final shell in availableShells()) {
    group('[${shell.name}] run manager and scripts', () {
      late TestHarness harness;

      TestHarness make({
        Map<String, String> extraEnv = const {},
        String? projectName,
      }) {
        final created = TestHarness.create(
          shell,
          extraEnv: extraEnv,
          projectName: projectName,
        );
        addTearDown(created.dispose);
        return created;
      }

      test('launch → initialize → text turn via follow', () async {
        harness = make();
        final run = await harness.launch(
          model: 'sonnet',
          effort: 'high',
          agent: 'Plan',
        );
        expect(run.pid, isNotNull);
        final attachment = await run.attach();
        harness.track(attachment);
        final probe = AttachmentProbe(attachment);
        addTearDown(probe.cancel);
        final initialized = await attachment.initialized.timeout(
          const Duration(seconds: 10),
        );
        expect(initialized, isNotNull);
        expect(initialized!.models, isNotEmpty);
        expect(
          initialized.models.any(
            (model) =>
                model.value == 'sonnet' &&
                model.supportedEffortLevels.contains('high'),
          ),
          isTrue,
        );
        expect(initialized.commands.map((c) => c.name), contains('compact'));
        expect(initialized.agents, isNotEmpty);
        expect(initialized.capabilities, isNotEmpty);
        expect(initialized.account.keys, ['apiKeySource']);
        expect(initialized.currentPermissionMode, 'default');
        final uuid = claudeUuid();
        expect(
          await run.sendLine(userLine(uuid, 'SCRIPT:text')),
          ClaudeSendOutcome.written,
        );
        await probe.waitFor(
          () => probe.frames.any((frame) => frame is Result),
          reason: 'result frame',
        );
        final result = probe.frames.whereType<Result>().single;
        expect(result.subtype, 'success');
        expect(result.text, '17*23 is **391**.');
        expect(probe.frames.whereType<AssistantMessage>(), isNotEmpty);
        expect(
          probe.frames.whereType<UserMessage>().any((u) => u.replay),
          isTrue,
        );
        expect(
          probe.frames.whereType<CommandLifecycle>().map(
            (frame) => frame.state,
          ),
          containsAllInOrder(['queued', 'started', 'completed']),
        );
        final state = await run.state();
        expect(state.alive, isTrue);
        expect(state.meta!.pid, run.pid);
        expect(state.meta!.runId, run.runId);
        expect(state.outSize, greaterThanOrEqualTo(attachment.cursor.offset));
        await attachment.close();
        expect((await run.stop()).stopped, isTrue);
        await _waitUntil(
          () async => !(await run.state()).alive,
          reason: 'run death',
        );
      });

      test('follower stops and a new follower resumes from the cursor with '
          'nothing lost or repeated', () async {
        harness = make(
          extraEnv: {
            'FAKE_CLAUDE_SLOW_FIRST_DELAY': '0.05',
            'FAKE_CLAUDE_SLOW_DELAY': '0.05',
          },
        );
        final run = await harness.launch();
        final first = await run.attach(initialize: false);
        harness.track(first);
        final probe1 = AttachmentProbe(first);
        addTearDown(probe1.cancel);
        expect(
          await run.sendLine(userLine(claudeUuid(), 'SCRIPT:slow')),
          ClaudeSendOutcome.written,
        );
        await probe1.waitFor(
          () => probe1.frames.whereType<StreamDelta>().any(
            (frame) => frame.deltaKind == StreamDeltaKind.text,
          ),
          reason: 'first delta',
        );
        await first.close();
        await Future<void>.delayed(const Duration(milliseconds: 60));
        final cursor = first.cursor;
        expect(cursor.runId, run.runId);
        expect(cursor.offset, greaterThan(0));
        final lines1 = _lineTexts(probe1.events);

        final second = await run.attach(cursor: cursor, initialize: false);
        harness.track(second);
        final probe2 = AttachmentProbe(second);
        addTearDown(probe2.cancel);
        await probe2.waitFor(
          () => probe2.frames.whereType<CommandLifecycle>().any(
            (frame) => frame.state == 'completed',
          ),
          timeout: const Duration(seconds: 12),
          reason: 'completion after reattach',
        );
        final outFile = File('${run.runDir}/out.jsonl');
        await _waitUntil(
          () async =>
              second.cursor.offset >= outFile.lengthSync() &&
              probe2.events.isNotEmpty,
          timeout: const Duration(seconds: 5),
          reason: 'catch up',
        );
        await Future<void>.delayed(const Duration(milliseconds: 50));
        final lines2 = _lineTexts(probe2.events);
        final expected = outFile.readAsLinesSync();
        expect([...lines1, ...lines2], expected);
        expect(lines2, isNotEmpty);
        expect(second.cursor.offset, outFile.lengthSync());
        await second.close();
        await run.stop();
      });

      test('wrong length or trailing newlines write nothing and keep the '
          'process alive', () async {
        harness = make();
        final run = await harness.launch();
        final shell = harness.runs().shell;
        final line = userLine(claudeUuid(), 'SCRIPT:text');
        final bytes = utf8.encode(line);
        final wrongLength = await shell.run(claudeWriteScript, [
          run.runDir,
          '${bytes.length + 1}',
          'line',
          '',
        ], stdin: bytes);
        expect(wrongLength.exitCode, 2, reason: wrongLength.stderrText);
        final doubleNewline = utf8.encode('{}\n\n');
        final badNewline = await shell.run(claudeWriteScript, [
          run.runDir,
          '${doubleNewline.length}',
          'line',
          '',
        ], stdin: doubleNewline);
        expect(badNewline.exitCode, 2);
        final bareNewline = utf8.encode('\n');
        final bare = await shell.run(claudeWriteScript, [
          run.runDir,
          '${bareNewline.length}',
          'line',
          '',
        ], stdin: bareNewline);
        expect(bare.exitCode, 2);
        final twoLines = utf8.encode('a\nb\n');
        final two = await shell.run(claudeWriteScript, [
          run.runDir,
          '${twoLines.length}',
          'line',
          '',
        ], stdin: twoLines);
        expect(two.exitCode, 2);
        expectNothingWritten(run);
        expect(await run.sendLine('{}'), ClaudeSendOutcome.rejected);
        final state = await run.state();
        expect(state.alive, isTrue);
      });

      test(
        'a writer killed while reading stdin leaves nothing written',
        () async {
          harness = make();
          final run = await harness.launch();
          final shell = harness.runs().shell;
          final bytes = utf8.encode(userLine(claudeUuid(), 'SCRIPT:text'));
          final writer = await shell.start(claudeWriteScript, [
            run.runDir,
            '${bytes.length}',
            'line',
            '',
          ]);
          writer.stdin.add(bytes.sublist(0, 5));
          await Future<void>.delayed(const Duration(milliseconds: 150));
          writer.kill();
          await writer.stdin.close();
          await writer.exitCode.timeout(
            const Duration(seconds: 3),
            onTimeout: () => null,
          );
          await Future<void>.delayed(const Duration(milliseconds: 150));
          expectNothingWritten(run);
          final state = await run.state();
          expect(state.alive, isTrue);
        },
      );

      test('duplicate answers are compare-and-set and initialize lists a '
          'pending permission', () async {
        harness = make();
        final run = await harness.launch();
        final attachment = await run.attach();
        harness.track(attachment);
        final probe = AttachmentProbe(attachment);
        addTearDown(probe.cancel);
        expect(await attachment.initialized, isNotNull);
        final uuid = claudeUuid();
        expect(
          await run.sendLine(userLine(uuid, 'SCRIPT:sh')),
          ClaudeSendOutcome.written,
        );
        await probe.waitFor(
          () => probe.frames.whereType<PermissionRequest>().isNotEmpty,
          reason: 'permission request',
        );
        final request = probe.frames.whereType<PermissionRequest>().single;
        // A fresh follower's initialize reports the pending permission.
        final resumed = await run.attach(
          cursor: attachment.cursor,
          initialize: true,
        );
        harness.track(resumed);
        final probe2 = AttachmentProbe(resumed);
        addTearDown(probe2.cancel);
        final pendingInit = await resumed.initialized.timeout(
          const Duration(seconds: 10),
        );
        expect(pendingInit, isNotNull);
        expect(
          pendingInit!.pendingPermissions.map((p) => p.requestId),
          contains(request.requestId),
        );
        expect(pendingInit.sessionState, 'requires_action');
        expect(pendingInit.workInFlight['busy'], isTrue);
        await resumed.close();

        final answer = allowLine(request.requestId, request.input);
        expect(
          await run.sendAnswer(request.requestId, answer),
          ClaudeSendOutcome.written,
        );
        final retry = await run.sendAnswer(request.requestId, answer);
        expect(retry, ClaudeSendOutcome.written);
        final other = await run.sendAnswer(
          request.requestId,
          denyLine(request.requestId, 'No'),
        );
        expect(other, ClaudeSendOutcome.alreadyAnswered);
        await probe.waitFor(
          () => probe.frames.whereType<CommandLifecycle>().any(
            (frame) => frame.state == 'completed',
          ),
          reason: 'completed after answer',
        );
        final journalLines = File('${run.runDir}/in.jsonl').readAsLinesSync();
        expect(
          journalLines.where((line) => line.contains(request.requestId)).length,
          1,
        );
        expect(
          File(
            '${run.runDir}/delivered/answer-${request.requestId}',
          ).existsSync(),
          isTrue,
        );
        await attachment.close();
        await run.stop();
      });

      test('an answer request id made only of dots is rejected', () async {
        harness = make();
        final run = await harness.launch();
        final shell = harness.runs().shell;
        final bytes = utf8.encode('{}\n');
        for (final rid in ['.', '..', '...']) {
          final result = await shell.run(claudeWriteScript, [
            run.runDir,
            '${bytes.length}',
            'answer',
            rid,
          ], stdin: bytes);
          expect(result.exitCode, 64, reason: 'rid $rid');
          expect(
            Directory('${run.runDir}/delivered').existsSync(),
            isFalse,
            reason: 'no marker for rid $rid',
          );
        }
        expect(isClaudeToken('.'), isFalse);
        expect(isClaudeToken('..'), isFalse);
        expect(isClaudeToken('answer'), isTrue);
        await run.stop();
      });

      test('an identical retry of a reserved but undelivered answer completes '
          'delivery', () async {
        final temp = claudeTestTemp('cc-shim-');
        addTearDown(() => temp.deleteSync(recursive: true));
        final shim = Directory('${temp.path}/bin')..createSync();
        final realCat =
            (Process.runSync('/bin/sh', ['-c', 'command -v cat']).stdout
                    as String)
                .trim();
        _writeExecutable(File('${shim.path}/cat'), r'''#!/bin/sh
if [ "$#" -eq 1 ]; then
  case "$1" in
    *.part)
      count=$("$REAL_CAT" "$COPY_COUNT_FILE" 2>/dev/null || printf 0)
      count=$((count + 1))
      printf '%s\n' "$count" > "$COPY_COUNT_FILE"
      if [ -f "$COPY_ARM_FILE" ] && [ "$count" -eq 2 ] && [ ! -f "$COPY_FAIL_FILE" ]; then
        : > "$COPY_FAIL_FILE"
        exit 1
      fi
      ;;
  esac
fi
exec "$REAL_CAT" "$@"
''');
        final armFile = File('${temp.path}/arm');
        final countFile = File('${temp.path}/count');
        harness = make(
          extraEnv: {
            'PATH':
                '${shim.path}:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin',
            'REAL_CAT': realCat,
            'COPY_COUNT_FILE': countFile.path,
            'COPY_ARM_FILE': armFile.path,
            'COPY_FAIL_FILE': '${temp.path}/failed',
          },
        );
        final run = await harness.launch();
        final attachment = await run.attach();
        harness.track(attachment);
        final probe = AttachmentProbe(attachment);
        addTearDown(probe.cancel);
        expect(await attachment.initialized, isNotNull);
        expect(
          await run.sendLine(userLine(claudeUuid(), 'SCRIPT:sh')),
          ClaudeSendOutcome.written,
        );
        await probe.waitFor(
          () => probe.frames.whereType<PermissionRequest>().isNotEmpty,
          reason: 'permission request',
        );
        final request = probe.frames.whereType<PermissionRequest>().single;
        final answer = allowLine(request.requestId, request.input);
        countFile.writeAsStringSync('0\n');
        armFile.writeAsStringSync('go');
        expect(
          await run.sendAnswer(request.requestId, answer),
          ClaudeSendOutcome.uncertain,
        );
        final journal = File('${run.runDir}/in.jsonl');
        expect(
          journal
              .readAsLinesSync()
              .where((line) => line.contains(request.requestId))
              .length,
          1,
        );
        expect(
          File(
            '${run.runDir}/delivered/answer-${request.requestId}',
          ).existsSync(),
          isFalse,
        );
        await Future<void>.delayed(const Duration(milliseconds: 150));
        expect(
          probe.frames.whereType<CommandLifecycle>().any(
            (frame) => frame.state == 'completed',
          ),
          isFalse,
          reason: 'answer not delivered by the failed copy',
        );
        expect(
          await run.sendAnswer(request.requestId, answer),
          ClaudeSendOutcome.written,
        );
        await probe.waitFor(
          () => probe.frames.whereType<CommandLifecycle>().any(
            (frame) => frame.state == 'completed',
          ),
          reason: 'completed after the retry delivered the answer',
        );
        expect(
          File(
            '${run.runDir}/delivered/answer-${request.requestId}',
          ).existsSync(),
          isTrue,
        );
        expect(
          journal
              .readAsLinesSync()
              .where((line) => line.contains(request.requestId))
              .length,
          1,
        );
        expect(
          await run.sendAnswer(
            request.requestId,
            denyLine(request.requestId, 'No'),
          ),
          ClaudeSendOutcome.alreadyAnswered,
        );
        await attachment.close();
        await run.stop();
      });

      test(
        'a dead pid reports dead and a live session refuses a second launch',
        () async {
          harness = make();
          final session = claudeUuid();
          final run = await harness.launch(sessionId: session);
          await expectLater(
            harness.launch(sessionId: session, runId: claudeUuid()),
            throwsA(
              isA<ClaudeRunException>().having(
                (error) => error.exitCode,
                'exitCode',
                4,
              ),
            ),
          );
          expect((await run.stop()).stopped, isTrue);
          await _waitUntil(
            () async => !(await run.state()).alive,
            reason: 'dead process',
          );
          expect(
            await run.sendLine(userLine(claudeUuid(), 'SCRIPT:text')),
            ClaudeSendOutcome.dead,
          );
        },
      );

      test('truncated or rotated logs produce a resync signal', () async {
        harness = make();
        final run = await harness.launch();
        final attachment = await run.attach(initialize: false);
        harness.track(attachment);
        final probe = AttachmentProbe(attachment);
        addTearDown(probe.cancel);
        expect(
          await run.sendLine(userLine(claudeUuid(), 'SCRIPT:text')),
          ClaudeSendOutcome.written,
        );
        await probe.waitFor(
          () => probe.frames.any((frame) => frame is Result),
          reason: 'first result',
        );
        final cursor = attachment.cursor;
        await attachment.close();
        expect(cursor.offset, greaterThan(10));

        final outFile = File('${run.runDir}/out.jsonl');
        outFile.writeAsStringSync('{"short":true}\n');
        final truncated = await run.attach(cursor: cursor, initialize: false);
        final probeTruncated = AttachmentProbe(truncated);
        addTearDown(probeTruncated.cancel);
        await probeTruncated.waitFor(
          () => probeTruncated.events.any(
            (event) => event is ClaudeResyncRequired,
          ),
          reason: 'truncation resync',
        );
        expect(truncated.cursor.offset, cursor.offset);
        await truncated.close();

        final rotated = await run.attach(
          cursor: ClaudeCursor(runId: claudeUuid(), offset: 0),
          initialize: false,
        );
        final probeRotated = AttachmentProbe(rotated);
        addTearDown(probeRotated.cancel);
        await probeRotated.waitFor(
          () =>
              probeRotated.events.any((event) => event is ClaudeResyncRequired),
          reason: 'run-changed resync',
        );
        await rotated.close();

        final shell = harness.runs().shell;
        final marker = await shell.run(claudeFollowScript, [
          run.runDir,
          claudeUuid(),
          '0',
        ]);
        expect(marker.exitCode, 5);
        expect(marker.stdoutText.trim(), '{"codewalk":"resync"}');
        final short = await shell.run(claudeFollowScript, [
          run.runDir,
          run.runId,
          '${cursor.offset + 1000}',
        ]);
        expect(short.exitCode, 5);
        expect(short.stdoutText.trim(), '{"codewalk":"resync"}');
        await run.stop();
      });

      test('stop refuses a wrong session and then stops the run', () async {
        harness = make();
        final run = await harness.launch();
        final wrong = await run.stop(sessionId: claudeUuid());
        expect(wrong.stopped, isFalse);
        expect(wrong.reason, 'session-mismatch');
        expect((await run.state()).alive, isTrue);
        final stopped = await run.stop();
        expect(stopped.stopped, isTrue);
        expect(stopped.signal, 'TERM');
        expect(stopped.pid, run.pid);
        await _waitUntil(
          () async => !(await run.state()).alive,
          reason: 'run stopped',
        );
      });

      test(
        'runs lists live and dead runs and prune deletes old dead runs',
        () async {
          harness = make();
          final run = await harness.launch();
          final manager = harness.runs();
          final oldSession = claudeUuid();
          final oldRun = claudeUuid();
          final oldDir = Directory('${harness.stateRoot}/$oldSession/$oldRun')
            ..createSync(recursive: true);
          File('${oldDir.path}/meta').writeAsStringSync(
            'pid=999999\nboot=oldboot\nsession=$oldSession\nrun=$oldRun\n'
            'started=2020-01-01T00:00:00Z\nmode=default\n',
          );
          File('${oldDir.path}/out.jsonl').writeAsStringSync('{"old":true}\n');
          final recentSession = claudeUuid();
          final recentRun = claudeUuid();
          final recentDir = Directory(
            '${harness.stateRoot}/$recentSession/$recentRun',
          )..createSync(recursive: true);
          File('${recentDir.path}/meta').writeAsStringSync(
            'pid=999998\nboot=oldboot\nsession=$recentSession\nrun=$recentRun\n'
            'started=2020-01-01T00:00:00Z\nmode=default\n',
          );
          final oldPaths = [
            for (final entity in oldDir.listSync(recursive: true)) entity.path,
            oldDir.path,
          ];
          final touched = Process.runSync('touch', [
            '-d',
            '8 days ago',
            ...oldPaths,
          ]);
          expect(touched.exitCode, 0, reason: touched.stderr.toString());

          final listed = await manager.listRuns();
          expect(
            listed.any(
              (entry) =>
                  entry.runId == run.runId &&
                  entry.alive &&
                  entry.sessionId == run.sessionId,
            ),
            isTrue,
          );
          expect(
            listed.any((entry) => entry.runId == oldRun && !entry.alive),
            isTrue,
          );
          final removed = await manager.prune();
          expect(removed, [oldDir.path]);
          expect(oldDir.existsSync(), isFalse);
          expect(recentDir.existsSync(), isTrue);
          expect((await run.state()).alive, isTrue);
          await run.stop();
        },
      );

      test('adversarial project paths are passed safely and bad script args '
          'are refused', () async {
        const tricky = 'pro j "q\' \$(touch pwned) `id`\nline';
        harness = make(projectName: tricky);
        expect(harness.project.path, contains('\n'));
        final run = await harness.launch();
        final attachment = await run.attach(initialize: false);
        harness.track(attachment);
        final probe = AttachmentProbe(attachment);
        addTearDown(probe.cancel);
        expect(
          await run.sendLine(userLine(claudeUuid(), 'SCRIPT:text')),
          ClaudeSendOutcome.written,
        );
        await probe.waitFor(
          () => probe.frames.any((frame) => frame is SystemInit),
          reason: 'system init',
        );
        expect(
          probe.frames.whereType<SystemInit>().first.cwd,
          harness.project.path,
        );
        await attachment.close();
        await run.stop();
        final pwned = Directory(harness.temp.path)
            .listSync(recursive: true)
            .where((entity) => entity.path.endsWith('/pwned'))
            .toList();
        expect(pwned, isEmpty);

        final shell = harness.runs().shell;
        final badSession = await shell.run(claudeLaunchScript, [
          fakeClaudePath(),
          'not-a-uuid',
          claudeUuid(),
          'session-id',
          'default',
          '',
          '',
          '',
          harness.project.path,
        ]);
        expect(badSession.exitCode, 64);
        final badModel = await shell.run(claudeLaunchScript, [
          fakeClaudePath(),
          claudeUuid(),
          claudeUuid(),
          'session-id',
          'default',
          'bad model',
          '',
          '',
          harness.project.path,
        ]);
        expect(badModel.exitCode, 64);
        for (final bad in ['-bad', 'bad model', 'bad"quote', 'bad\nmodel']) {
          final result = await shell.run(claudeLaunchScript, [
            fakeClaudePath(),
            claudeUuid(),
            claudeUuid(),
            'session-id',
            'default',
            bad,
            '',
            '',
            harness.project.path,
          ]);
          expect(result.exitCode, 64, reason: bad);
        }
        final badNewlineUuid = await shell.run(claudeLaunchScript, [
          fakeClaudePath(),
          '${claudeUuid()}\nx',
          claudeUuid(),
          'session-id',
          'default',
          '',
          '',
          '',
          harness.project.path,
        ]);
        expect(badNewlineUuid.exitCode, 64);
      });

      test('custom model ids and agent names launch', () async {
        harness = make();
        final run = await harness.launch(
          model: 'claude-custom-9',
          agent: 'custom-agent_2',
        );
        final state = await run.state();
        expect(state.alive, isTrue);
        final cmdline = File(
          '/proc/${state.meta!.pid}/cmdline',
        ).readAsStringSync();
        expect(cmdline, contains('claude-custom-9'));
        expect(cmdline, contains('custom-agent_2'));
        await run.stop();
      });

      test('write and follow accept wrong args with a refusal', () async {
        harness = make();
        final run = await harness.launch();
        final shell = harness.runs().shell;
        final badState = await shell.run(claudeStopScript, [
          run.runDir,
          'not-a-uuid',
        ]);
        expect(badState.exitCode, 64);
        final badFollow = await shell.run(claudeFollowScript, [
          run.runDir,
          run.runId,
          'not-a-number',
        ]);
        expect(badFollow.exitCode, 64);
        for (final dir in [
          '/tmp/opencode/${claudeUuid()}/${claudeUuid()}',
          '${harness.stateRoot}/not-a-uuid/${claudeUuid()}',
          '${harness.stateRoot}/${claudeUuid()}/not-a-uuid',
          '${harness.stateRoot}/${claudeUuid()}/${claudeUuid()}/extra',
          '${harness.stateRoot}/${claudeUuid()}',
        ]) {
          expect(
            (await shell.run(claudeStateScript, [dir])).exitCode,
            64,
            reason: 'state $dir',
          );
          expect(
            (await shell.run(claudeFollowScript, [
              dir,
              run.runId,
              '0',
            ])).exitCode,
            64,
            reason: 'follow $dir',
          );
        }
        await run.stop();
      });

      test('a bounded writer reports dead and releases the lock when claude '
          'closes stdin and exits mid-write', () async {
        harness = make();
        final trigger = File('${harness.temp.path}/close-stdin');
        final run = await harness.launch(
          environment: {'FAKE_CLAUDE_CLOSE_STDIN_ON_FILE': trigger.path},
        );
        trigger.writeAsStringSync('go');
        await _waitUntil(
          () async => !File('/proc/${run.pid}/fd/0').existsSync(),
          reason: 'fake closed stdin',
        );
        await Future<void>.delayed(const Duration(milliseconds: 100));
        final shell = harness.runs().shell;
        final line = userLine(claudeUuid(), 'SCRIPT:text');
        final bytes = utf8.encode(line);
        final writer = await shell.start(claudeWriteScript, [
          run.runDir,
          '${bytes.length}',
          'line',
          '',
        ]);
        writer.stdin.add(bytes);
        await writer.stdin.close();
        final code = await writer.exitCode.timeout(const Duration(seconds: 5));
        expect(code, 4);
        expect(Directory('${run.runDir}/lock').existsSync(), isFalse);
        expect(await run.sendLine(line), ClaudeSendOutcome.dead);
        await Future<void>.delayed(const Duration(milliseconds: 100));
        expect(_processesWith(run.runDir), isEmpty);
      });

      test('a stop observes the journal size and refuses growth', () async {
        harness = make();
        final run = await harness.launch();
        final shell = harness.runs().shell;
        final state = await run.state();
        File(
          '${run.runDir}/in.jsonl',
        ).writeAsStringSync('{"type":"user"}\n', mode: FileMode.append);
        final result = await shell.run(claudeStopScript, [
          run.runDir,
          run.sessionId,
          '${state.inSize}',
        ]);
        expect(result.exitCode, 6);
        expect(result.stdoutText, contains('input-grown'));
        expect((await run.state()).alive, isTrue);
        await run.stop();
      });

      test('a follower delivers frames once a listener attaches', () async {
        harness = make();
        final run = await harness.launch();
        final attachment = await run.attach(initialize: false);
        harness.track(attachment);
        final uuid = claudeUuid();
        expect(
          await run.sendLine(userLine(uuid, 'SCRIPT:text')),
          ClaudeSendOutcome.written,
        );
        await Future<void>.delayed(const Duration(milliseconds: 300));
        final probe = AttachmentProbe(attachment);
        addTearDown(probe.cancel);
        await probe.waitFor(
          () => probe.frames.any((frame) => frame is Result),
          reason: 'buffered result after listen',
        );
        final outLength = File('${run.runDir}/out.jsonl').lengthSync();
        await _waitUntil(
          () async => attachment.cursor.offset >= outLength,
          reason: 'buffered lines delivered',
        );
        expect(probe.frames.whereType<AssistantMessage>(), isNotEmpty);
        await attachment.close();
        await run.stop();
      });

      test(
        'a launch failure copies the last err.log lines and removes the run',
        () async {
          harness = make();
          final session = claudeUuid();
          final runId = claudeUuid();
          final wrapper = File('${harness.temp.path}/failing-claude')
            ..writeAsStringSync(
              "#!/bin/sh\necho 'specific launch reason' >&2\nexit 1\n",
            );
          Process.runSync('chmod', ['755', wrapper.path]);
          final runs = harness.runs();
          Object? error;
          try {
            await runs.launch(
              claudePath: wrapper.path,
              sessionId: session,
              runId: runId,
              projectDir: harness.project.path,
              resume: true,
            );
          } on Object catch (caught) {
            error = caught;
          }
          expect(error, isA<ClaudeRunException>());
          expect(
            (error! as ClaudeRunException).stderr,
            contains('specific launch reason'),
          );
          expect(
            Directory('${harness.stateRoot}/$session/$runId').existsSync(),
            isFalse,
          );
        },
      );

      test('a post-launch metadata failure stops the verified child before '
          'removing the run directory', () async {
        final temp = claudeTestTemp('cc-shim-');
        addTearDown(() => temp.deleteSync(recursive: true));
        final shim = Directory('${temp.path}/bin')..createSync();
        final realMv =
            (Process.runSync('/bin/sh', ['-c', 'command -v mv']).stdout
                    as String)
                .trim();
        final pidFile = File('${temp.path}/claude.pid');
        final wrapper = File('${temp.path}/claude-wrapper')
          ..writeAsStringSync(
            '#!/bin/sh\nprintf "%s\\n" "\$\$" > '
            '${claudeShellQuote(pidFile.path)}\n'
            'exec python3 ${claudeShellQuote(fakeClaudePath())} "\$@"\n',
          );
        Process.runSync('chmod', ['755', wrapper.path]);
        _writeExecutable(File('${shim.path}/mv'), r'''#!/bin/sh
last=
for arg do last=$arg; done
case "$last" in
  */meta) exit 1 ;;
esac
exec "$REAL_MV" "$@"
''');
        harness = make(
          extraEnv: {
            'PATH':
                '${shim.path}:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin',
            'REAL_MV': realMv,
          },
        );
        final session = claudeUuid();
        final runId = claudeUuid();
        int? childPid;
        addTearDown(() {
          if (childPid != null) {
            try {
              Process.killPid(childPid, ProcessSignal.sigkill);
            } on Object {
              // Already gone.
            }
          }
        });
        Object? error;
        try {
          await harness.runs().launch(
            claudePath: wrapper.path,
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
          contains('cannot write meta'),
        );
        expect(pidFile.existsSync(), isTrue, reason: 'child started');
        childPid = int.parse(pidFile.readAsStringSync().trim());
        await _waitUntil(
          () async =>
              Process.runSync('kill', ['-0', '$childPid']).exitCode != 0,
          timeout: const Duration(seconds: 4),
          reason: 'launched child stopped',
        );
        expect(
          Directory('${harness.stateRoot}/$session/$runId').existsSync(),
          isFalse,
        );
      });

      test('two waiters on a stale launch lock leave one owner', () async {
        harness = make();
        final session = claudeUuid();
        final lock = Directory('${harness.stateRoot}/$session/.launch.lock')
          ..createSync(recursive: true);
        File('${lock.path}/pid').writeAsStringSync('999999\n');
        File('${lock.path}/boot').writeAsStringSync('oldboot\n');
        final shell = harness.runs().shell;
        Future<ClaudeShellResult> launchOnce() =>
            shell.run(claudeLaunchScript, [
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
        final results = await Future.wait([launchOnce(), launchOnce()]);
        final codes = [for (final result in results) result.exitCode]..sort();
        expect(codes, [0, 4]);
        expect(lock.existsSync(), isFalse);
        final winner = results.firstWhere((result) => result.exitCode == 0);
        final pid = (jsonDecode(winner.stdoutText) as Map)['pid'] as int;
        Process.killPid(pid, ProcessSignal.sigkill);
      });

      test(
        'a dead reaper does not block recovering a stale launch lock',
        () async {
          harness = make();
          final session = claudeUuid();
          final lock = Directory('${harness.stateRoot}/$session/.launch.lock')
            ..createSync(recursive: true);
          File('${lock.path}/pid').writeAsStringSync('999999\n');
          File('${lock.path}/boot').writeAsStringSync('oldboot\n');
          final reap = Directory('${lock.path}.reap')..createSync();
          File('${reap.path}/pid').writeAsStringSync('999998\n');
          File('${reap.path}/boot').writeAsStringSync('oldboot\n');
          final result = await harness.runs().shell.run(claudeLaunchScript, [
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
          expect(result.exitCode, 0, reason: result.stderrText);
          expect(lock.existsSync(), isFalse);
          expect(reap.existsSync(), isFalse);
          final pid = (jsonDecode(result.stdoutText) as Map)['pid'] as int;
          Process.killPid(pid, ProcessSignal.sigkill);
        },
      );

      test('an aged reaper is stale even while its pid lives', () async {
        harness = make();
        final sleeper = await Process.start('sleep', ['120']);
        addTearDown(() {
          Process.killPid(sleeper.pid, ProcessSignal.sigkill);
        });
        final boot = File(
          '/proc/sys/kernel/random/boot_id',
        ).readAsStringSync().trim();
        final session = claudeUuid();
        final lock = Directory('${harness.stateRoot}/$session/.launch.lock')
          ..createSync(recursive: true);
        File('${lock.path}/pid').writeAsStringSync('999999\n');
        File('${lock.path}/boot').writeAsStringSync('oldboot\n');
        final reap = Directory('${lock.path}.reap')..createSync();
        File('${reap.path}/pid').writeAsStringSync('${sleeper.pid}\n');
        File('${reap.path}/boot').writeAsStringSync('$boot\n');
        Process.runSync('touch', ['-d', '2 minutes ago', reap.path]);
        final result = await harness.runs().shell.run(claudeLaunchScript, [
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
        expect(result.exitCode, 0, reason: result.stderrText);
        expect(lock.existsSync(), isFalse);
        expect(reap.existsSync(), isFalse);
        final pid = (jsonDecode(result.stdoutText) as Map)['pid'] as int;
        Process.killPid(pid, ProcessSignal.sigkill);
      });

      test(
        'a reaper leaves a lock that changed owner after it was observed',
        () async {
          final temp = claudeTestTemp('cc-shim-');
          addTearDown(() => temp.deleteSync(recursive: true));
          final shim = Directory('${temp.path}/bin')..createSync();
          final realCat =
              (Process.runSync('/bin/sh', ['-c', 'command -v cat']).stdout
                      as String)
                  .trim();
          final sleeper = await Process.start('sleep', ['120']);
          addTearDown(() {
            Process.killPid(sleeper.pid, ProcessSignal.sigkill);
          });
          final boot = File(
            '/proc/sys/kernel/random/boot_id',
          ).readAsStringSync().trim();
          final harness = make();
          final session = claudeUuid();
          final lock = Directory('${harness.stateRoot}/$session/.launch.lock')
            ..createSync(recursive: true);
          File('${lock.path}/pid').writeAsStringSync('999999\n');
          File('${lock.path}/boot').writeAsStringSync('oldboot\n');
          _writeExecutable(File('${shim.path}/cat'), r'''#!/bin/sh
if [ -n "${STALE_LOCK_BOOT:-}" ] && [ "$1" = "$STALE_LOCK_BOOT" ] && [ ! -f "$STALE_SWAP_DONE" ]; then
  "$REAL_CAT" "$@"
  code=$?
  printf '%s\n' "$LIVE_PID" > "$STALE_LOCK_PID.tmp" && mv "$STALE_LOCK_PID.tmp" "$STALE_LOCK_PID"
  printf '%s\n' "$LIVE_BOOT" > "$STALE_LOCK_BOOT.tmp" && mv "$STALE_LOCK_BOOT.tmp" "$STALE_LOCK_BOOT"
  : > "$STALE_SWAP_DONE"
  exit "$code"
fi
exec "$REAL_CAT" "$@"''');
          harness.env.addAll({
            'PATH': '${shim.path}:${harness.env['PATH']}',
            'REAL_CAT': realCat,
            'STALE_LOCK_BOOT': '${lock.path}/boot',
            'STALE_LOCK_PID': '${lock.path}/pid',
            'STALE_SWAP_DONE': '${temp.path}/swapped',
            'LIVE_PID': '${sleeper.pid}',
            'LIVE_BOOT': boot,
          });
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
          await Future<void>.delayed(const Duration(milliseconds: 500));
          expect(
            File('${lock.path}/pid').readAsStringSync().trim(),
            '${sleeper.pid}',
          );
          expect(lock.existsSync(), isTrue);
          Process.killPid(sleeper.pid, ProcessSignal.sigkill);
          await sleeper.exitCode;
          final result = await launch.timeout(const Duration(seconds: 8));
          expect(result.exitCode, 0, reason: result.stderrText);
          expect(lock.existsSync(), isFalse);
          final pid = (jsonDecode(result.stdoutText) as Map)['pid'] as int;
          Process.killPid(pid, ProcessSignal.sigkill);
        },
      );

      test(
        'a dead reaper under the run lock does not block the writer',
        () async {
          harness = make();
          final run = await harness.launch();
          final lock = Directory('${run.runDir}/lock')..createSync();
          File('${lock.path}/pid').writeAsStringSync('999999\n');
          File('${lock.path}/boot').writeAsStringSync('oldboot\n');
          final reap = Directory('${lock.path}.reap')..createSync();
          File('${reap.path}/pid').writeAsStringSync('999998\n');
          File('${reap.path}/boot').writeAsStringSync('oldboot\n');
          final uuid = claudeUuid();
          expect(
            await run.sendLine(userLine(uuid, 'SCRIPT:text')),
            ClaudeSendOutcome.written,
          );
          expect(lock.existsSync(), isFalse);
          expect(reap.existsSync(), isFalse);
          await run.stop();
        },
      );

      test(
        'a fresh empty launch lock waits for the grace age before reaping',
        () async {
          harness = make();
          final session = claudeUuid();
          final lock = Directory('${harness.stateRoot}/$session/.launch.lock')
            ..createSync(recursive: true);
          var completed = false;
          final launch = harness
              .runs()
              .shell
              .run(claudeLaunchScript, [
                harness.claudePath,
                session,
                claudeUuid(),
                'session-id',
                'default',
                '',
                '',
                '',
                harness.project.path,
              ])
              .whenComplete(() => completed = true);
          await Future<void>.delayed(const Duration(milliseconds: 1200));
          expect(completed, isFalse);
          expect(lock.existsSync(), isTrue);
          Process.runSync('touch', ['-d', '2 minutes ago', lock.path]);
          final result = await launch.timeout(const Duration(seconds: 8));
          expect(result.exitCode, 0, reason: result.stderrText);
          expect(lock.existsSync(), isFalse);
          final pid = (jsonDecode(result.stdoutText) as Map)['pid'] as int;
          Process.killPid(pid, ProcessSignal.sigkill);
        },
      );

      test(
        'a fresh empty writer lock waits for the grace age before reaping',
        () async {
          harness = make();
          final run = await harness.launch();
          final lock = Directory('${run.runDir}/lock')..createSync();
          var completed = false;
          final sending = run
              .sendLine(userLine(claudeUuid(), 'SCRIPT:text'))
              .whenComplete(() => completed = true);
          await Future<void>.delayed(const Duration(milliseconds: 1200));
          expect(completed, isFalse);
          expect(lock.existsSync(), isTrue);
          Process.runSync('touch', ['-d', '2 minutes ago', lock.path]);
          expect(
            await sending.timeout(const Duration(seconds: 15)),
            ClaudeSendOutcome.written,
          );
          expect(lock.existsSync(), isFalse);
          await run.stop();
        },
      );

      test(
        'a paused reaper claim is not taken over while the launch lock is stale',
        () async {
          final temp = claudeTestTemp('cc-shim-');
          addTearDown(() => temp.deleteSync(recursive: true));
          final shim = Directory('${temp.path}/bin')..createSync();
          final realMkdir =
              (Process.runSync('/bin/sh', ['-c', 'command -v mkdir']).stdout
                      as String)
                  .trim();
          _writeExecutable(File('${shim.path}/mkdir'), r'''#!/bin/sh
"$REAL_MKDIR" "$@" || exit $?
case "$*" in
  *.reap)
    if [ ! -f "$REAP_PAUSED" ]; then
      : > "$REAP_PAUSED"
      sleep 1
    fi
    ;;
esac
exit 0
''');
          harness = make(
            extraEnv: {
              'PATH':
                  '${shim.path}:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin',
              'REAL_MKDIR': realMkdir,
              'REAP_PAUSED': '${temp.path}/paused',
            },
          );
          final session = claudeUuid();
          final lock = Directory('${harness.stateRoot}/$session/.launch.lock')
            ..createSync(recursive: true);
          File('${lock.path}/pid').writeAsStringSync('999999\n');
          File('${lock.path}/boot').writeAsStringSync('oldboot\n');
          final shell = harness.runs().shell;
          Future<ClaudeShellResult> launchOnce() =>
              shell.run(claudeLaunchScript, [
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
          final first = launchOnce();
          await waitFor(
            () => File('${temp.path}/paused').existsSync(),
            reason: 'reaper paused after mkdir',
          );
          final reap = Directory('${lock.path}.reap');
          final second = launchOnce();
          await Future<void>.delayed(const Duration(milliseconds: 400));
          expect(reap.existsSync(), isTrue);
          expect(File('${reap.path}/pid').existsSync(), isFalse);
          expect(File('${lock.path}/pid').readAsStringSync().trim(), '999999');
          final results = await Future.wait([
            first,
            second,
          ]).timeout(const Duration(seconds: 10));
          final codes = [for (final result in results) result.exitCode]..sort();
          expect(codes, [0, 4]);
          expect(lock.existsSync(), isFalse);
          expect(reap.existsSync(), isFalse);
          final winner = results.firstWhere((result) => result.exitCode == 0);
          final pid = (jsonDecode(winner.stdoutText) as Map)['pid'] as int;
          Process.killPid(pid, ProcessSignal.sigkill);
        },
      );

      test(
        'a paused reaper claim is not taken over while the writer lock is stale',
        () async {
          final temp = claudeTestTemp('cc-shim-');
          addTearDown(() => temp.deleteSync(recursive: true));
          final shim = Directory('${temp.path}/bin')..createSync();
          final realMkdir =
              (Process.runSync('/bin/sh', ['-c', 'command -v mkdir']).stdout
                      as String)
                  .trim();
          _writeExecutable(File('${shim.path}/mkdir'), r'''#!/bin/sh
"$REAL_MKDIR" "$@" || exit $?
case "$*" in
  *.reap)
    if [ ! -f "$REAP_PAUSED" ]; then
      : > "$REAP_PAUSED"
      sleep 1
    fi
    ;;
esac
exit 0
''');
          harness = make(
            extraEnv: {
              'PATH':
                  '${shim.path}:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin',
              'REAL_MKDIR': realMkdir,
              'REAP_PAUSED': '${temp.path}/paused',
            },
          );
          final run = await harness.launch();
          final lock = Directory('${run.runDir}/lock')..createSync();
          File('${lock.path}/pid').writeAsStringSync('999999\n');
          File('${lock.path}/boot').writeAsStringSync('oldboot\n');
          final firstLine = userLine(claudeUuid(), 'SCRIPT:text');
          final secondLine = userLine(claudeUuid(), 'SCRIPT:text');
          final first = run.sendLine(firstLine);
          await waitFor(
            () => File('${temp.path}/paused').existsSync(),
            reason: 'writer reaper paused after mkdir',
          );
          final reap = Directory('${lock.path}.reap');
          final second = run.sendLine(secondLine);
          await Future<void>.delayed(const Duration(milliseconds: 400));
          expect(reap.existsSync(), isTrue);
          expect(File('${reap.path}/pid').existsSync(), isFalse);
          expect(File('${lock.path}/pid').readAsStringSync().trim(), '999999');
          final outcomes = await Future.wait([
            first,
            second,
          ]).timeout(const Duration(seconds: 15));
          expect(outcomes, [
            ClaudeSendOutcome.written,
            ClaudeSendOutcome.written,
          ]);
          final journal = File('${run.runDir}/in.jsonl').readAsStringSync();
          expect(journal, contains(firstLine.trim()));
          expect(journal, contains(secondLine.trim()));
          expect(lock.existsSync(), isFalse);
          expect(reap.existsSync(), isFalse);
          await run.stop();
        },
      );
    });
  }

  test(
    'send returns uncertain when the channel drops before an exit code',
    () async {
      final runs = ClaudeRuns(shell: _DroppingShell(), stateRoot: '/tmp/state');
      final run = await runs.open(sessionId: claudeUuid(), runId: claudeUuid());
      expect(await run.sendLine('{}\n'), ClaudeSendOutcome.uncertain);
    },
  );

  test('send maps only explicit write refusals to rejected', () async {
    for (final (code, outcome) in [
      (null, ClaudeSendOutcome.uncertain),
      (0, ClaudeSendOutcome.written),
      (2, ClaudeSendOutcome.rejected),
      (64, ClaudeSendOutcome.rejected),
      (3, ClaudeSendOutcome.alreadyAnswered),
      (4, ClaudeSendOutcome.dead),
      (1, ClaudeSendOutcome.uncertain),
      (6, ClaudeSendOutcome.uncertain),
      (7, ClaudeSendOutcome.uncertain),
    ]) {
      final runs = ClaudeRuns(shell: _ExitShell(code), stateRoot: '/tmp/state');
      final run = await runs.open(sessionId: claudeUuid(), runId: claudeUuid());
      expect(await run.sendLine('{}\n'), outcome, reason: 'exit $code');
    }
  });

  test('launch treats a null exit status as unknown', () async {
    final runs = ClaudeRuns(shell: _ExitShell(null), stateRoot: '/tmp/state');
    await expectLater(
      runs.launch(
        claudePath: '/bin/true',
        sessionId: claudeUuid(),
        runId: claudeUuid(),
        projectDir: '/tmp',
      ),
      throwsA(
        isA<ClaudeRunException>().having(
          (error) => error.exitCode,
          'exitCode',
          isNull,
        ),
      ),
    );
  });
}

/// The processes running now. One that ends during the listing makes `listSync`
/// throw for its entry, so the whole listing is read again.
List<int> _pids() {
  for (var attempt = 1; ; attempt++) {
    try {
      return [
        for (final entry in Directory('/proc').listSync(followLinks: false))
          ?int.tryParse(entry.path.split('/').last),
      ];
    } on PathNotFoundException {
      if (attempt == 20) rethrow;
    }
  }
}

List<String> _processesWith(String needle) {
  if (!Directory('/proc').existsSync()) return const [];
  final hits = <String>[];
  final bytes = utf8.encode(needle);
  for (final pid in _pids()) {
    try {
      final cmdline = File('/proc/$pid/cmdline').readAsBytesSync();
      if (!cmdline.containsAny(bytes)) continue;
      var start = 0;
      final parts = <String>[];
      for (var i = 0; i < cmdline.length; i++) {
        if (cmdline[i] != 0) continue;
        parts.add(utf8.decode(cmdline.sublist(start, i), allowMalformed: true));
        start = i + 1;
      }
      if (parts.any((part) => part.contains(needle))) hits.add(parts.join(' '));
    } on FileSystemException {
      // Process ended or is unreadable.
    }
  }
  return hits;
}

extension on List<int> {
  bool containsAny(List<int> pattern) {
    if (pattern.isEmpty || pattern.length > length) return false;
    for (var i = 0; i <= length - pattern.length; i++) {
      var found = true;
      for (var j = 0; j < pattern.length; j++) {
        if (this[i + j] != pattern[j]) {
          found = false;
          break;
        }
      }
      if (found) return true;
    }
    return false;
  }
}

final class _ExitShell implements ClaudeShell {
  _ExitShell(this.code);

  final int? code;

  @override
  Future<ClaudeProcess> start(String script, List<String> args) =>
      throw StateError('disconnected');

  @override
  Future<ClaudeShellResult> run(
    String script,
    List<String> args, {
    List<int>? stdin,
    Duration? timeout,
  }) async =>
      ClaudeShellResult(exitCode: code, stdout: const [], stderr: const []);
}

final class _DroppingShell implements ClaudeShell {
  @override
  Future<ClaudeProcess> start(String script, List<String> args) =>
      throw StateError('disconnected');

  @override
  Future<ClaudeShellResult> run(
    String script,
    List<String> args, {
    List<int>? stdin,
    Duration? timeout,
  }) => throw StateError('disconnected');
}
