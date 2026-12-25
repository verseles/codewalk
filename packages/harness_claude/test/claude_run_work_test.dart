import 'dart:io';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_claude/harness_claude.dart';
import 'package:test/test.dart';

import 'support/claude_harness.dart';

const _session = '00000000-0000-4000-8000-0000000000aa';
const _run = '00000000-0000-4000-8000-0000000000bb';
const _end = '00000000-0000-4000-8000-0000000000cc';

void main() {
  for (final shell in availableShells()) {
    group('[${shell.name}] what a live run does (#729)', () {
      late TestHarness harness;
      late Directory dir;
      setUp(() async {
        harness = TestHarness.create(shell, installClaude: false);
        addTearDown(harness.dispose);
        dir = Directory('${harness.stateRoot}/$_session/$_run')
          ..createSync(recursive: true);
        final boot = await Process.run('sh', [
          '-c',
          r"tr -cd 'A-Za-z0-9_.:-' < /proc/sys/kernel/random/boot_id",
        ]);
        File(
          '${dir.path}/meta',
        ).writeAsStringSync('pid=$pid\nboot=${boot.stdout}\n');
        File('${dir.path}/in.jsonl').writeAsStringSync('');
      });

      Future<ClaudeRunWork> after(
        List<String> out, [
        List<String>? sent,
      ]) async {
        File('${dir.path}/out.jsonl').writeAsStringSync('${out.join('\n')}\n');
        if (sent != null) {
          File('${dir.path}/in.jsonl').writeAsStringSync(sent.join('\n'));
        }
        return (await readClaudeRunWork(harness.runs())).single;
      }

      const user = '{"type":"user","message":{"content":"hi"}}';
      // As Claude Code 2.1.358 writes it: the type is not the first key, and
      // what the answer quotes is escaped.
      const result =
          '{"duration_api_ms":1,"is_error":false,"result":"a '
          r'\"type\":\"control_request\"","type":"result",'
          '"subtype":"success","terminal_reason":"completed","uuid":"$_end"}';
      String ask(String id, String tool) =>
          '{"type":"control_request","request_id":"$id","request":'
          '{"subtype":"can_use_tool","tool_name":"$tool","input":{}}}';

      test('works, then ends', () async {
        var work = await after([user]);
        expect((work.sessionId, work.runId), (_session, _run));
        expect((work.busy, work.end), (true, null));
        work = await after([user, result, '{"type":"system","subtype":"x"}']);
        expect(work.busy, isFalse);
        expect(work.end, (id: _end, outcome: SessionOutcome.succeeded));
        work = await after([user, result, user]);
        expect(work.busy, isTrue);
      });

      test('ends badly or stopped', () async {
        var work = await after([
          user,
          result.replaceFirst('"is_error":false', '"is_error":true'),
        ]);
        expect(work.end!.outcome, SessionOutcome.failed);
        work = await after([
          user,
          result.replaceFirst('completed', 'aborted_tools'),
        ]);
        expect(work.end!.outcome, SessionOutcome.interrupted);
      });

      test('waits until the request is answered or cancelled', () async {
        var work = await after([
          user,
          ask('r1', 'Bash'),
          ask('r2', 'AskUserQuestion'),
          ask('r3', 'ExitPlanMode'),
          '{"type":"control_request","request_id":"r4","request":'
              '{"subtype":"elicitation","message":"m"}}',
          '{"type":"control_request","request_id":"r5","request":'
              '{"subtype":"hook_callback"}}',
        ]);
        expect(work.busy, isTrue);
        expect(work.asks, {
          'r1': InteractionKind.permission,
          'r2': InteractionKind.question,
          'r3': InteractionKind.planApproval,
          'r4': InteractionKind.form,
        });
        work = await after(
          [
            user,
            ask('r1', 'Bash'),
            ask('r2', 'Edit'),
            '{"type":"control_cancel_request","request_id":"r2"}',
          ],
          [
            '{"type":"control_response","response":'
                '{"subtype":"success","request_id":"r1"}}',
          ],
        );
        expect(work.asks, isEmpty);
        expect(work.busy, isTrue);
      });

      test('is told whole when its lines are longer than what is read of the '
          'end', () async {
        final big = 'x' * (300 * 1024);
        final write = ask(
          'r1',
          'Write',
        ).replaceFirst('"input":{}', '"input":{"content":"$big"}');
        var work = await after([user, write]);
        expect(work.busy, isTrue);
        expect(work.asks.keys, ['r1']);
        // Noise after the request, and a large prompt after its answer.
        final noise = '{"type":"assistant","message":{"content":"$big"}}';
        work = await after([user, ask('r1', 'Bash'), noise]);
        expect(work.asks.keys, ['r1']);
        expect(work.busy, isTrue);
        work = await after(
          [user, ask('r1', 'Bash')],
          [
            '{"type":"control_response","response":'
                '{"subtype":"success","request_id":"r1"}}',
            '{"type":"user","message":{"content":"$big"}}',
          ],
        );
        expect(work.asks, isEmpty);
        work = await after([user, result, user, noise]);
        expect(work.end!.id, _end);
      });

      test(
        'is idle after a repeated prompt, and busy with a queued one',
        () async {
          String command(String id, String state) =>
              '{"type":"command_lifecycle","command_uuid":"$id",'
              '"state":"$state"}';
          var work = await after([user, command('c1', 'completed')]);
          expect(work.busy, isFalse);
          work = await after([user, command('c2', 'queued'), result]);
          expect(work.busy, isTrue);
          work = await after([
            user,
            command('c2', 'queued'),
            result,
            command('c2', 'cancelled'),
          ]);
          expect(work.busy, isFalse);
        },
      );

      test('stays idle however often it was opened since', () async {
        final opened =
            '{"type":"control_response","response":{"commands":"${'x' * 20000}"}}';
        var work = await after([user, result, ...List.filled(20, opened)]);
        expect((work.busy, work.end?.id), (false, _end));
        work = await after(List.filled(20, opened));
        expect(work.busy, isFalse);
      });

      test('that ended waits only for its sub-agents', () async {
        final work = await after([
          user,
          ask('r1', 'Bash'),
          ask('r2', 'Bash').replaceFirst('"input"', '"agent_id":"a1","input"'),
          result,
        ]);
        expect(work.asks.keys, ['r2']);
      });

      test('that was interrupted with no reason did not fail', () async {
        final work = await after([
          user,
          '{"type":"result","subtype":"error_during_execution",'
              '"is_error":true,"uuid":"$_end"}',
        ]);
        expect(work.end!.outcome, SessionOutcome.interrupted);
      });

      test('has no request left once its turn was stopped', () async {
        final work = await after([
          user,
          ask('r1', 'Bash'),
          result.replaceFirst('completed', 'aborted_tools'),
        ]);
        expect((work.busy, work.asks.length), (false, 0));
      });

      test('that is gone is not told', () async {
        await after([user]);
        File('${dir.path}/meta').writeAsStringSync('pid=$pid\nboot=other\n');
        expect(await readClaudeRunWork(harness.runs()), isEmpty);
      });
    });
  }
}
