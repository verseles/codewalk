import 'dart:async';
import 'dart:convert';

import 'package:codewalk/platform/sessions/goal_seen_store.dart';
import 'package:codewalk/platform/sessions/opencode_goal_lane.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:codewalk/shared/sessions/session_goal.dart';
import 'package:codewalk/shared/sessions/session_live_source.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_net/codewalk_net.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:harness_opencode/harness_opencode.dart';

import '../storage/storage_fakes.dart';
import 'live_fakes.dart';

const _harness = HarnessRef(HostId('a'), HarnessInstanceId('a'));
const _ref = SessionRef(HostId('a'), HarnessInstanceId('a'), 'ses_goal');

final class _Http implements EndpointHttpTransport {
  final sent = <String>[];
  int status = 204;
  Completer<void>? gate;
  @override
  Uri get endpoint => Uri.parse('http://127.0.0.1/');
  @override
  bool get isClosed => false;
  @override
  void close() {}
  @override
  Future<TransportResponse> send(
    TransportRequest request, {
    RequestCancellation? cancellation,
  }) async {
    final body = jsonDecode(utf8.decode(request.body!)) as Map;
    expect(request.path, 'api/session/ses_goal/command');
    expect(body['name'], 'goal');
    sent.add(body['text'] as String);
    await gate?.future;
    if (status == 0) {
      throw const TransportException(TransportFailure.connection);
    }
    return TransportResponse(
      statusCode: status,
      headers: const {},
      body: const Stream.empty(),
      cancel: () {},
    );
  }
}

SessionGoal _goal(String id, GoalStatus status) =>
    SessionGoal(id: id, objective: 'x', status: OpenValue.known(status));

SessionState _with(GoalObservation? observation) => reduce(
  liveState(_ref),
  GoalChanged(
    meta: EventMeta(
      owner: const SessionOwner(_ref),
      position: StreamPosition(
        id: 'stream',
        epoch: 'e',
        seq: BigInt.from(1000),
      ),
      receivedAt: DateTime.utc(2026),
      source: SourceProvenance(
        harness: _harness,
        version: '1',
        nativeType: 'goal',
      ),
    ),
    observation: observation,
  ),
).state;

void main() {
  group('goal actions on OpenCode (#641)', () {
    late _Http http;
    late GoalObservation? shown;
    late GoalObservation? next;
    late int reads;
    late bool binding;
    late SessionLivePhase phase;
    late SessionGoalPort port;
    late SessionGoalPort twin;

    setUp(() {
      http = _Http();
      shown = next = const GoalObservation(null);
      reads = 0;
      binding = true;
      phase = SessionLivePhase.live;
      final lane = OpenCodeGoalLane(
        client: OpenCodeSessionCommandClient(
          http,
          harness: _harness,
          connectedVersion: '2.5.1',
        ),
        view: (ref) =>
            SessionLiveView(session: ref, phase: phase, state: _with(shown)),
        refresh: (_) async {
          reads++;
          shown = next;
        },
        currentBinding: () => binding,
      );
      port = lane.port(_ref, () => true);
      twin = lane.port(_ref, () => true);
    });

    test('each is one command, then one read', () async {
      next = GoalObservation(_goal('a', GoalStatus.active));
      expect(
        await port.act(SessionGoalAction.start, objective: ' Ship it '),
        SessionGoalOutcome.done,
      );
      await port.act(SessionGoalAction.pause);
      await port.act(SessionGoalAction.resume);
      await port.act(SessionGoalAction.clear);
      expect(http.sent, ['Ship it', 'pause', 'resume', 'clear']);
      expect(reads, 4);
    });

    test('a lost answer is never repeated; the goal tells', () async {
      http.status = 0;
      shown = GoalObservation(_goal('a', GoalStatus.active));
      next = GoalObservation(_goal('a', GoalStatus.paused));
      expect(await port.act(SessionGoalAction.pause), SessionGoalOutcome.done);
      next = shown;
      expect(
        await port.act(SessionGoalAction.resume),
        SessionGoalOutcome.uncertain,
      );
      expect(http.sent, ['pause', 'resume']);
    });

    test(
      'a 500 for a goal changed meanwhile is settled the same way',
      () async {
        http.status = 500;
        shown = GoalObservation(_goal('a', GoalStatus.active));
        next = const GoalObservation(null);
        expect(
          await port.act(SessionGoalAction.clear),
          SessionGoalOutcome.done,
        );
        next = GoalObservation(_goal('b', GoalStatus.active));
        expect(
          await port.act(SessionGoalAction.start, objective: 'again'),
          SessionGoalOutcome.done,
        );
      },
    );

    test('its own words and a long text are no objective', () async {
      for (final text in [
        '',
        '  ',
        'pause',
        ' Clear ',
        'RESUME',
        '"pause"',
        '“ clear ”',
        '""',
        'x' * 4001,
      ]) {
        expect(port.accepts(text), isFalse, reason: text);
        expect(
          await port.act(SessionGoalAction.start, objective: text),
          SessionGoalOutcome.rejected,
        );
      }
      expect(port.accepts('clear the cache'), isTrue);
      expect(port.accepts('"clear\''), isTrue);
      expect(http.sent, isEmpty);
    });

    test('one at a time per session, also from another lease', () async {
      http.gate = Completer();
      final first = port.act(SessionGoalAction.clear);
      expect(twin.canAct, isFalse);
      expect(
        await twin.act(SessionGoalAction.clear),
        SessionGoalOutcome.unavailable,
      );
      http.gate!.complete();
      expect(await first, SessionGoalOutcome.done);
      expect(twin.canAct, isTrue);
    });

    test('nothing is sent unless the conversation is live', () async {
      phase = SessionLivePhase.reconnecting;
      expect(port.canAct, isFalse);
      phase = SessionLivePhase.live;
      shown = null;
      expect(port.canAct, isFalse);
      expect(port.capabilities[GoalCapabilities.start]!.isAvailable, isFalse);
      shown = const GoalObservation(null);
      binding = false;
      expect(
        await port.act(SessionGoalAction.clear),
        SessionGoalOutcome.unavailable,
      );
      expect(http.sent, isEmpty);
    });
  });

  group('the met goals seen on this device', () {
    test('are kept, one per conversation and the newest', () async {
      final backend = FakeMetadataBackend();
      final store = GoalSeenStore(store: V2MetadataStore(backend: backend));
      addTearDown(store.dispose);
      expect(store.loaded, isFalse);
      await store.initialize();
      for (var i = 0; i <= GoalSeenStore.maxMarks; i++) {
        await store.mark('s$i', 'a');
      }
      await store.mark('s5', 'b');
      final again = GoalSeenStore(store: V2MetadataStore(backend: backend));
      addTearDown(again.dispose);
      await again.initialize();
      expect(again.seen('s0', 'a'), isFalse);
      expect(again.seen('s1', 'a'), isTrue);
      expect(again.seen('s5', 'a'), isFalse);
      expect(again.seen('s5', 'b'), isTrue);
    });

    test('a broken record or a failed write costs only a check', () async {
      for (final broken in ['{', '[]', '{"version":1,"marks":[1,["a"]]}']) {
        final backend = FakeMetadataBackend()
          ..values[GoalSeenStore.key] = broken
          ..failWrite = GoalSeenStore.key;
        final store = GoalSeenStore(store: V2MetadataStore(backend: backend));
        addTearDown(store.dispose);
        await store.initialize();
        expect(store.loaded, isTrue);
        await store.mark('s', 'a');
        expect(store.seen('s', 'a'), isTrue);
      }
    });
  });
}
