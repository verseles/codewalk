import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_claude/harness_claude.dart';
import 'package:test/test.dart';

import 'support/claude_harness.dart';
import 'support/claude_sessions_support.dart';

var _events = 0;

Map<String, Object?> _limits(Map<String, Object?> info) => {
  'type': 'rate_limit_event',
  'rate_limit_info': info,
  'uuid': 'u${_events++}',
  'session_id': 'session',
  'written_at': '2026-12-25T18:20:10.613Z',
};

void main() {
  RateLimitEvent parse(Map<String, Object?> info) =>
      ClaudeFrame.parse(jsonEncode(_limits(info))) as RateLimitEvent;

  test('the event tells the five hours and the week (#726)', () {
    // As Claude Code 2.1.358 wrote it.
    final event = parse({
      'status': 'allowed',
      'resetsAt': 1798239600,
      'rateLimitType': 'five_hour',
      'unifiedWindows': {
        'five_hour': {'utilization': 0.12, 'resetsAt': 1798239600},
        'seven_day': {'utilization': 0.28, 'resetsAt': 1798426800},
      },
    });
    expect(event.rejected, isFalse);
    expect(event.writtenAt, DateTime.utc(2026, 12, 25, 18, 20, 10, 613));
    expect(event.limits.session, (
      usedPercent: 12.0,
      resetsAt: DateTime.fromMillisecondsSinceEpoch(1798239600000, isUtc: true),
    ));
    expect(event.limits.week!.usedPercent, 28);
  });

  test('what it does not tell, or tells wrong, is left out', () {
    for (final info in <Map<String, Object?>>[
      {'status': 'allowed'},
      {
        'unifiedWindows': {
          'five_hour': {'utilization': '12%'},
          'seven_day': null,
        },
      },
      {
        'unifiedWindows': {
          'five_hour': {'utilization': -1},
          'seven_day': {'utilization': 1e308},
        },
      },
    ]) {
      expect(parse(info).limits, (session: null, week: null));
      expect(parse(info).resetsAt, isNull);
    }
  });

  group('a turn', () {
    late List<SessionEvent> Function(Object) project;
    late DateTime received;
    setUp(() {
      received = DateTime.utc(2026);
      final events = ClaudeEvents(
        session: const SessionRef(
          HostId('host'),
          HarnessInstanceId('harness'),
          'session',
        ),
      );
      var seq = BigInt.zero;
      project = (line) => events.project(
        ClaudeFrame.parse(jsonEncode(line)),
        next: () =>
            StreamPosition(id: 'id', epoch: 'epoch', seq: seq += BigInt.one),
        receivedAt: received,
      );
    });

    ErrorInfo failed() =>
        project({
              'type': 'result',
              'subtype': 'success',
              'is_error': true,
              'result': 'You have hit your limit',
              'uuid': 'r${_events++}',
              'session_id': 'session',
              'terminal_reason': 'completed',
            })
            .whereType<ItemUpserted>()
            .map((e) => e.item)
            .whereType<TurnOutcome>()
            .single
            .error!;

    test('stopped by a limit tells when it renews', () {
      expect(
        project(_limits({'status': 'rejected', 'resetsAt': 1798239600})),
        isEmpty,
      );
      final error = failed();
      expect(error.kind.known, ErrorKind.quota);
      expect(error.rawMessage, 'You have hit your limit');
      expect(error.retryAt!.millisecondsSinceEpoch, 1798239600000);
      expect(failed().kind.known, ErrorKind.quota, reason: 'told only once');
    });

    test('that failed after the limit renewed failed by itself', () {
      project(_limits({'status': 'rejected', 'resetsAt': 1798239600}));
      received = DateTime.utc(2027);
      expect(failed().kind.known, ErrorKind.provider);
    });

    test('that failed under an allowed limit failed by itself', () {
      project(_limits({'status': 'rejected'}));
      project(_limits({'status': 'allowed_warning'}));
      expect(failed().kind.known, ErrorKind.provider);
    });
  });

  for (final shell in availableShells()) {
    test('[${shell.name}] is heard live, never from the log of a run '
        'followed again', () async {
      final harness = makeSessionsHarness(shell);
      harness.env['FAKE_CLAUDE_LIMITS'] = jsonEncode({
        'unifiedWindows': {
          'five_hour': {'utilization': 0.4},
        },
      });
      addTearDown(harness.dispose);
      addTearDown(() => killAllRuns(harness));
      Future<void> answered(ClaudeSessions sessions, SessionRef ref) =>
          waitForStore(
            sessions,
            ref,
            (s) =>
                s.execution?.kind.known == ExecutionKind.idle &&
                s.timeline.whereType<TurnOutcome>().isNotEmpty,
            reason: 'turn done',
          );
      final live = <num?>[];
      final sessions = makeSessions(
        harness,
        FakeClaudeHistory(),
        onLimits: (event) => live.add(event.limits.session?.usedPercent),
      );
      final ref = (await sessions.create(project: projectRef(harness))).ref;
      await sessions.send(ref, const CommandId('a'), text: 'SCRIPT:text');
      await answered(sessions, ref);
      expect(live, [40]);
      await sessions.close();

      final old = <RateLimitEvent>[];
      final again = makeSessions(
        harness,
        FakeClaudeHistory(),
        onLimits: old.add,
      );
      addTearDown(again.close);
      again.watch(ref, directory: harness.project.path);
      await answered(again, ref);
      expect(old, isEmpty);
    });
  }
}
