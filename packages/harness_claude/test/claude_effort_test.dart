import 'dart:convert';
import 'dart:io';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_claude/harness_claude.dart';
import 'package:test/test.dart';

import 'support/claude_harness.dart';
import 'support/claude_sessions_support.dart';

void main() {
  test('ultracode is offered where a model has xhigh (#727)', () {
    List<String> offered(List<String> levels) => ClaudeInitialize.fromCatalog({
      'models': [
        {'value': 'm', 'supportsEffort': true, 'supportedEffortLevels': levels},
      ],
    })!.models.single.supportedEffortLevels;
    expect(offered(['high', 'xhigh', 'max']), [
      'high',
      'xhigh',
      'max',
      'ultracode',
    ]);
    expect(offered(['xhigh', 'ultracode']), ['xhigh', 'ultracode']);
    expect(offered(['low', 'high']), ['low', 'high']);
    expect(offered([]), isEmpty);
  });

  for (final shell in availableShells()) {
    group('[${shell.name}] effort of a live run (#727)', () {
      late ClaudeSessions sessions;
      late SessionRef ref;

      Future<void> start({
        Map<String, String>? env,
        Selection? selection,
      }) async {
        final harness = makeSessionsHarness(shell);
        harness.env.addAll({...?env});
        sessions = makeSessions(harness, FakeClaudeHistory());
        addTearDown(() async {
          await sessions.close();
          await killAllRuns(harness);
          await harness.dispose();
        });
        ref = (await sessions.create(
          project: projectRef(harness),
          selection: selection,
        )).ref;
        await waitFor(() => sessions.catalog(ref) != null);
      }

      Future<void> turn(String id) async {
        await sessions.send(ref, CommandId(id), text: 'SCRIPT:text');
        await waitForStore(
          sessions,
          ref,
          (s) =>
              s.execution?.kind.known == ExecutionKind.idle &&
              s.timeline.whereType<UserInput>().any(
                (item) =>
                    item.commandId?.value == claudeMessageUuid(CommandId(id)) &&
                    item.delivery.known == DeliveryState.delivered,
              ),
          reason: 'turn $id done',
        );
      }

      /// What the run itself last said it works with.
      Object? applied() {
        final run = sessions.liveRun(ref)!;
        for (final line in File(
          '${run.runDir}/out.jsonl',
        ).readAsLinesSync().reversed) {
          if (!line.contains('"applied"')) continue;
          final body = (jsonDecode(line) as Map)['response'] as Map;
          final told = (body['response'] as Map)['applied'] as Map;
          return (told['effort'], told['ultracode']);
        }
        return null;
      }

      Future<ReceiptState?> effort(String value) async =>
          (await sessions.setEffort(ref, value, CommandId(value))).state.known;

      test('changes at once, ultracode too, and the run goes on', () async {
        await start();
        await turn('first');
        final run = sessions.liveRun(ref)!.runId;
        for (final value in ['high', 'ultracode', 'max']) {
          expect(await effort(value), ReceiptState.accepted);
          expect(sessions.selection(ref).effort, value);
          expect(sessions.relaunchPending(ref), isFalse, reason: value);
          expect(applied(), (
            value == 'ultracode' ? 'xhigh' : value,
            value == 'ultracode',
          ));
        }
        await turn('second');
        expect(sessions.liveRun(ref)!.runId, run);
      });

      test('waits for the next launch when it is not confirmed', () async {
        await start(env: {'FAKE_CLAUDE_NO_LIVE_EFFORT': '1'});
        await turn('first');
        expect(await effort('ultracode'), ReceiptState.accepted);
        expect(sessions.selection(ref).effort, 'ultracode');
        expect(sessions.relaunchPending(ref), isTrue);
      });

      test('the last of two quick choices stands', () async {
        await start();
        await turn('first');
        await Future.wait([effort('low'), effort('max')]);
        expect(sessions.selection(ref).effort, 'max');
        expect(sessions.relaunchPending(ref), isFalse);
        expect(applied(), ('max', false));
      });

      test('a change is owed until it is confirmed', () async {
        await start();
        await turn('first');
        final change = effort('max');
        expect(sessions.relaunchPending(ref), isTrue);
        await change;
        expect(sessions.relaunchPending(ref), isFalse);
      });

      test('ultracode is taken at launch', () async {
        await start(selection: const Selection(effort: 'ultracode'));
        await turn('first');
        final pid = (await sessions.liveRun(ref)!.state()).meta!.pid!;
        expect(
          File('/proc/$pid/cmdline').readAsStringSync().split('\u0000'),
          containsAllInOrder(['--effort', 'ultracode']),
        );
      });
    });
  }
}
