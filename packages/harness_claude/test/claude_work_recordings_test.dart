import 'dart:convert';
import 'dart:io';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_claude/harness_claude.dart';
import 'package:test/test.dart';

import 'support/claude_harness.dart';
import 'support/claude_sessions_support.dart';

void main() {
  final fixtures = '${repoRoot().path}/test/contract/fixtures/claude';
  for (final version in ['2.1.322', '2.1.350']) {
    final base = '$fixtures/$version/scenarios-linux-work';
    group(version, () {
      test('two turn observations keep tokens, estimated cost and context', () {
        final capture = _Capture('$base/usage.jsonl');
        final state = capture.replay('a');
        final turns = state.usage.where(
          (u) => u.scope.known == UsageScope.turn,
        );
        expect(turns.map((u) => u.tokens?.input), [1000, 1000]);
        expect(turns.map((u) => u.tokens?.output), [50, 50]);
        expect(turns.map((u) => u.cost?.amount), [0.0025, 0.0025]);
        expect(turns.every((u) => u.cost?.estimated == true), isTrue);
        final contexts = state.usage.map((u) => u.context).nonNulls;
        expect(contexts, hasLength(2));
        expect(
          contexts.every(
            (meter) => (meter.used ?? 0) > 0 && (meter.limit ?? 0) > 0,
          ),
          isTrue,
        );
      });

      test('the mock throttles requests but does not report quota', () {
        final capture = _Capture('$base/rate-limit.jsonl');
        final inbound = capture.inbound('a').toList();
        final retry = inbound.singleWhere(
          (frame) => frame['subtype'] == 'api_retry',
        );
        expect(retry['error_status'], 429);
        expect(retry['error'], 'rate_limit');
        expect(
          inbound.any((frame) => frame['type'] == 'rate_limit_event'),
          isFalse,
        );
        final retrying = capture.replay('a', until: retry).execution!;
        expect(retrying.kind.known, ExecutionKind.retrying);
        expect(retrying.error?.kind.known, ErrorKind.rateLimit);
        expect(retrying.retryAt, isNotNull);
      });

      test(
        'successful task tools produce a canonical completed plan entry',
        () {
          final state = _Capture('$base/todo-tools.jsonl').replay('a');
          final task = state.plan!.entries.single;
          expect(task.id, '1');
          expect(task.title, 'Record a task');
          expect(task.status.known, PlanStatus.completed);
        },
      );

      test('background stop resolves work and keeps its child identity', () {
        final capture = _Capture('$base/stop-task.jsonl');
        final inbound = capture.inbound('a');
        final started = inbound.singleWhere(
          (f) => f['subtype'] == 'task_started',
        );
        final taskId = started['task_id'] as String;
        final running = capture.replay('a', until: started).work.single;
        expect(running.status.known, WorkStatus.running);
        expect(running.canStop, isTrue);
        expect(running.child?.nativeId, taskId);
        // It names the call shown in the timeline that started it (#713).
        expect(running.tool, isNotNull);
        expect(
          capture
              .replay('a')
              .timeline
              .whereType<ToolCall>()
              .map((call) => call.id),
          contains(running.tool),
        );
        final stopped = capture.replay('a').work.single;
        expect(stopped.status.known, WorkStatus.cancelled);
        expect(stopped.canStop, isFalse);
        expect(stopped.child, running.child);
        expect(capture.answer('a', 'stop_task')['subtype'], 'success');
      });

      test(
        'rewind answers for the edit checkpoint, keeping both user turns',
        () {
          final capture = _Capture('$base/rewind.jsonl');
          final checkpoint = capture.request('a', 'rewind_files');
          final response = capture.answer('a', 'rewind_files');
          expect(response['subtype'], 'success');
          expect((response['response'] as ClaudeJson)['canRewind'], isTrue);
          final inputs = capture.replay('a').timeline.whereType<UserInput>();
          expect(inputs.map((input) => input.text), [
            'SCRIPT:write',
            'SCRIPT:edit',
          ]);
          expect(checkpoint['user_message_id'], inputs.last.id.value);
        },
      );
    });
  }
}

final class _Capture {
  _Capture(String path)
    : rows = File(path)
          .readAsLinesSync()
          .map((line) => jsonDecode(line) as ClaudeJson)
          .toList();

  final List<ClaudeJson> rows;

  Iterable<ClaudeJson> inbound(String connection) => rows
      .where((row) => row['d'] == '<' && row['c'] == connection)
      .map((row) => row['m'] as ClaudeJson);

  ClaudeJson _control(String connection, String subtype) => rows
      .where((row) => row['d'] == '>' && row['c'] == connection)
      .map((row) => row['m'] as ClaudeJson)
      .singleWhere(
        (frame) => (frame['request'] as ClaudeJson?)?['subtype'] == subtype,
      );

  ClaudeJson request(String connection, String subtype) =>
      _control(connection, subtype)['request'] as ClaudeJson;

  ClaudeJson answer(String connection, String subtype) {
    final id = _control(connection, subtype)['request_id'];
    return inbound(connection)
        .where((frame) => frame['type'] == 'control_response')
        .map((frame) => frame['response'] as ClaudeJson)
        .singleWhere((response) => response['request_id'] == id);
  }

  SessionState replay(String connection, {ClaudeJson? until}) {
    final ref = sessionRef(
      inbound(
        connection,
      ).map((frame) => frame['session_id']).whereType<String>().first,
    );
    final reducer = ClaudeEvents(session: ref);
    final store = SessionStore(maxSessions: 1)..open(ref);
    var sequence = BigInt.zero;
    for (final row in rows.where((row) => row['c'] == connection)) {
      final frame = ClaudeFrame.parse(jsonEncode(row['m']));
      if (row['d'] == '>') {
        if (frame is UserMessage) reducer.rememberInput(frame);
        continue;
      }
      for (final event in reducer.project(
        frame,
        next: () => StreamPosition(
          id: 'stdout',
          epoch: connection,
          seq: sequence += BigInt.one,
        ),
        receivedAt: frame.writtenAt ?? DateTime.utc(2026),
      )) {
        if ((event.meta.owner as SessionOwner).session == ref) {
          store.apply(ref, event);
        }
      }
      if (identical(row['m'], until)) break;
    }
    return store.peek(ref)!;
  }
}
