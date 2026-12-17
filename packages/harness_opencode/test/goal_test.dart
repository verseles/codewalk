import 'dart:async';
import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_net/codewalk_net.dart';
import 'package:harness_opencode/harness_opencode.dart';
import 'package:harness_opencode/src/history_projection.dart';
import 'package:test/test.dart';

import 'history_test_data.dart';
import 'inbox_test_data.dart';
import 'session_reader_test.dart' show TestTransport, response;
import 'support/stream_owner_harness.dart' show Harness;
import 'text_reasoning_test_data.dart' show observedPosition;

/// `Goal.State` as OpenCode 2.5.1 answered and published it on 2026-12-17.
Map<String, Object?> goalState({
  String id = '94fdd64e-9f92-41a9-8e2a-9aec70b574d9',
  String status = 'active',
  int rounds = 1,
  Object? updatedAt = 1797518271531,
  Map<String, Object?> fields = const {},
}) => {
  'id': id,
  'objective': 'Create one.txt, then two.txt.',
  'status': status,
  'reason': 'Only one.txt was created.',
  'rounds': rounds,
  'maxRounds': 50,
  'stalls': 0,
  'boot': '72aa6d12-5820-40a4-82ef-c4ce8bf48ce6',
  'updatedAt': updatedAt,
  ...fields,
};

Map<String, Object?> goalFrame(
  Object? goal, {
  String session = 'ses_a',
  String id = 'evt_goal',
}) => {
  'id': id,
  'created': 1797518271532,
  'type': 'rpc.opencode.goal.changed',
  'location': {'directory': '/work'},
  'data': {'sessionID': session, 'goal': goal},
};

const _instructions =
    'Continue working toward the active goal.\n\n<untrusted_objective>x';
const _goalMetadata = {
  'metadata': {'source': 'goal', 'goalID': 'g'},
};

void main() {
  group('reading a goal', () {
    test('keeps what the app shows and drops the rest', () {
      final goal = openCodeGoal(goalState());
      expect(goal.id, '94fdd64e-9f92-41a9-8e2a-9aec70b574d9');
      expect(goal.objective, 'Create one.txt, then two.txt.');
      expect(goal.status.known, GoalStatus.active);
      expect(goal.reason, 'Only one.txt was created.');
      expect((goal.rounds, goal.maxRounds), (1, 50));
      expect(
        goal.updatedAt,
        DateTime.fromMillisecondsSinceEpoch(1797518271531, isUtc: true),
      );
    });

    test('unknown states stay unknown, odd numbers are left out', () {
      final goal = openCodeGoal(
        goalState(
          status: 'waiting',
          updatedAt: 'now',
          fields: {'rounds': -1, 'maxRounds': 'many', 'reason': null},
        ),
      );
      expect(goal.status.known, isNull);
      expect(goal.status.value, 'waiting');
      expect((goal.rounds, goal.maxRounds), (null, null));
      expect((goal.reason, goal.updatedAt), (null, null));
      for (final bad in [
        null,
        'x',
        <String, Object?>{},
        goalState(fields: {'id': ''}),
        goalState(fields: {'objective': 1}),
        goalState(fields: {'reason': 2}),
      ]) {
        expect(() => openCodeGoal(bad), throwsFormatException);
      }
    });

    test('a credential across the cut is redacted before it', () {
      const secret = 'sk-ant-api03-AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA';
      final goal = openCodeGoal(
        goalState(fields: {'objective': '${'a ' * 1990}$secret tail'}),
      );
      expect(goal.objective, isNot(contains('sk-ant-api03-AAA')));
      expect(goal.objective.length, lessThanOrEqualTo(4000));
    });

    test('the plugin RPC answers, or the server has no goals', () async {
      Object? body = {'output': goalState()};
      var status = 200;
      final requests = <TransportRequest>[];
      final client = OpenCodeGoalClient(
        TestTransport((request, _) async {
          requests.add(request);
          return response(body, status: status);
        }),
      );
      final found = await client.read(historyRef, directory: '/work/a b');
      expect(found.goal?.status.known, GoalStatus.active);
      final uri = Uri.parse(requests.single.path);
      expect(uri.path, 'api/rpc/opencode.goal/get');
      expect(uri.queryParameters, {'location[directory]': '/work/a b'});
      expect(requests.single.method, 'POST');
      expect(jsonDecode(utf8.decode(requests.single.body!)), {
        'input': {'sessionID': 'ses_a'},
      });
      body = {'output': null};
      expect((await client.read(historyRef)).goal, isNull);

      Future<OpenCodeGoalReadFailure> failure() async {
        try {
          await client.read(historyRef);
        } on OpenCodeGoalReadException catch (error) {
          return error.failure;
        }
        fail('The read should have failed');
      }

      for (final (code, answer, expected) in [
        (
          400,
          {'_tag': 'RpcError', 'type': 'rpc.unavailable'},
          OpenCodeGoalReadFailure.unsupported,
        ),
        (
          400,
          {'_tag': 'RpcError', 'type': 'rpc.method_not_found'},
          OpenCodeGoalReadFailure.unsupported,
        ),
        (404, <String, Object?>{}, OpenCodeGoalReadFailure.unsupported),
        (400, {'_tag': 'InvalidRequestError'}, OpenCodeGoalReadFailure.failed),
        (401, <String, Object?>{}, OpenCodeGoalReadFailure.failed),
        (500, <String, Object?>{}, OpenCodeGoalReadFailure.failed),
        (200, <String, Object?>{}, OpenCodeGoalReadFailure.failed),
        (200, {'output': 'x'}, OpenCodeGoalReadFailure.failed),
      ]) {
        status = code;
        body = answer;
        expect(await failure(), expected, reason: '$code $answer');
      }
    });

    test('actions are offered only once the server answered', () {
      for (final key in GoalCapabilities.keys) {
        expect(
          openCodeGoalCapabilities(observed: true)[key]!.isAvailable,
          isTrue,
        );
        expect(
          openCodeGoalCapabilities(observed: false)[key]!.isAvailable,
          isFalse,
        );
      }
    });
  });

  group('following a goal', () {
    List<SessionEvent> project(Object? frame) => projectOpenCodeEvent(
      frame,
      SessionState(historyRef),
      sourceVersion: '2.5.1',
      position: observedPosition(1),
      receivedAt: DateTime.utc(2026),
    );

    test('the event replaces or clears it; other frames say nothing', () {
      final changed = project(goalFrame(goalState())).single as GoalChanged;
      expect(changed.observation?.goal?.rounds, 1);
      expect(changed.meta.source.nativeEventId, 'evt_goal');
      final cleared = project(goalFrame(null)).single as GoalChanged;
      expect(cleared.observation, const GoalObservation(null));
      expect(project(goalFrame(goalState(), session: 'ses_b')), isEmpty);
      expect(project(goalFrame({'id': 1})), isEmpty);
      expect(
        project({
          ...goalFrame(null),
          'data': {'sessionID': 'ses_a'},
        }),
        isEmpty,
      );
    });

    Future<Harness> open({Object? goal, int status = 200}) async {
      final h = Harness('ses_a', observeGoals: true);
      h.reads
        ..goal = goal
        ..goalStatus = status;
      h.owner.watch(h.ref);
      await h.connect(1);
      return h;
    }

    test('it is read beside the session and follows its events', () async {
      final h = await open(goal: {'output': goalState()});
      expect(h.state.goal?.goal?.rounds, 1);
      await h.send([goalFrame(goalState(status: 'complete'))]);
      expect(h.state.goal?.goal?.isComplete, isTrue);
      await h.send([goalFrame(null, id: 'evt_clear')]);
      expect(h.state.goal, const GoalObservation(null));
    });

    test('a server without goals has none; a failed read changes '
        'nothing', () async {
      final h = await open(
        goal: {'_tag': 'RpcError', 'type': 'rpc.unavailable'},
        status: 400,
      );
      expect(h.state.goal, isNull);
      expect(h.state.connection.kind.known, ConnectionKind.live);
      await h.send([goalFrame(goalState())]);
      h.reads.goalStatus = 500;
      await h.owner.refreshGoal(h.ref);
      expect(h.state.goal?.goal, isNotNull);
      h.reads.goalStatus = 400;
      await h.owner.refreshGoal(h.ref);
      expect(h.state.goal, isNull);
      expect(h.connection.wakes, 0);
    });

    test('a read that hangs holds nothing, and loses to an event', () async {
      final h = Harness('ses_a', observeGoals: true);
      final gate = h.reads.goalGate = Completer<void>();
      h.reads.goal = {'output': goalState(rounds: 1)};
      h.owner.watch(h.ref);
      await h.connect(1);
      expect(h.state.connection.kind.known, ConnectionKind.live);
      expect(h.state.goal, isNull);
      await h.send([goalFrame(goalState(rounds: 2))]);
      gate.complete();
      await h.settle();
      expect(h.state.goal?.goal?.rounds, 2);
    });

    test('two reads with nothing between them both count', () async {
      final h = await open(goal: {'output': goalState(rounds: 1)});
      h.reads.goal = {'output': goalState(rounds: 2)};
      await h.owner.refreshGoal(h.ref);
      h.reads.goal = {'output': goalState(rounds: 3)};
      await h.owner.refreshGoal(h.ref);
      expect(h.state.goal?.goal?.rounds, 3);
      await h.send([goalFrame(goalState(rounds: 4), id: 'evt_later')]);
      expect(h.state.goal?.goal?.rounds, 4);
    });

    test('an answer of an older connection is dropped', () async {
      final h = await open(goal: {'output': goalState(rounds: 1)});
      final gate = h.reads.goalGate = Completer<void>();
      final late = h.owner.refreshGoal(h.ref);
      h.connection.drop();
      await h.settle();
      h.reads
        ..goalGate = null
        ..goal = {'output': goalState(rounds: 9)};
      await h.connect(2);
      gate.complete();
      await late;
      expect(h.state.goal?.goal?.rounds, 9);
      expect(h.connection.wakes, 0);
    });

    test('closing the stream ends a read still in flight', () async {
      final h = await open(goal: {'output': goalState(rounds: 1)});
      h.reads
        ..goalGate = Completer<void>()
        ..goal = {'output': goalState(rounds: 2)};
      final late = h.owner.refreshGoal(h.ref);
      await h.settle();
      final read = h.reads.transport.cancellations.last!;
      expect(read.isCancelled, isFalse);
      await h.owner.close();
      expect(read.isCancelled, isTrue);
      h.reads.goalGate!.complete();
      await late;
    });

    test('nothing is read after the close, nor shown once the store let the '
        'session go', () async {
      final h = await open(goal: {'output': goalState(rounds: 1)});
      h.store.close(h.ref);
      final shown = h.updates.length;
      await h.owner.refreshGoal(h.ref);
      await h.settle();
      expect(h.updates.length, shown);
      await h.owner.close();
      final reads = h.reads.paths.length;
      await h.owner.refreshGoal(h.ref);
      expect(h.reads.paths.length, reads);
    });

    test('a malformed goal frame never repairs the session', () async {
      final h = await open(goal: {'output': goalState()});
      final reads = h.reads.paths.length;
      await h.send([
        goalFrame({'id': 1}),
      ]);
      expect(h.reads.paths.length, reads);
      expect(h.state.goal?.goal?.rounds, 1);
    });
  });

  group('the plugin\'s own messages', () {
    SessionState apply(SessionState state, int seq, Object? frame) {
      var next = state;
      for (final event in projectOpenCodeInboxEvent(
        frame,
        state,
        sourceVersion: '2.5.1',
        position: observedPosition(seq),
        receivedAt: DateTime.utc(2026),
      )) {
        next = reduce(next, event).state;
      }
      return next;
    }

    test('instructions leave no row, live or in history', () {
      var state = apply(
        SessionState(historyRef),
        1,
        inboxFrame(
          'enqueued',
          item: {
            'type': 'synthetic',
            'delivery': 'steer',
            'payload': {'text': _instructions, ..._goalMetadata},
          },
        ),
      );
      state = apply(
        state,
        2,
        inboxFrame('delivered', id: 'evt_delivered', seq: 1.0),
      );
      expect(state.timeline, isEmpty);
      expect(state.pending, isEmpty);
      final page = projectOpenCodeHistory(
        [
          message('g', 'synthetic', {'text': _instructions, ..._goalMetadata}),
          message('n', 'synthetic', {'text': 'Plan mode is on.'}),
        ],
        historyRef,
        sourceVersion: '2.5.1',
      );
      expect(page, hasLength(1));
      expect(page.single, isA<Notice>());
    });

    test('the first one keeps the files it carries, never its text', () {
      const files = [
        {
          'data': 'bm90ZQ==',
          'name': 'n.txt',
          'mime': 'text/plain',
          'source': {'type': 'inline'},
        },
      ];
      final state = apply(
        SessionState(historyRef),
        1,
        inboxFrame(
          'enqueued',
          item: {
            'type': 'user',
            'delivery': 'steer',
            'payload': {
              'text': _instructions,
              'files': files,
              ..._goalMetadata,
            },
          },
        ),
      );
      final live = state.timeline.whereType<UserInput>().single;
      expect((live.text, live.automatic), ('', true));
      expect(live.attachments, hasLength(1));
      expect(state.pending.single.text, '');
      final delivered = apply(
        state,
        2,
        inboxFrame('delivered', id: 'evt_delivered', seq: 1.0),
      ).timeline.whereType<UserInput>().single;
      expect((delivered.automatic, delivered.confirmed), (true, true));
      expect(delivered.createdAt, live.createdAt);
      final past = projectOpenCodeHistory(
        [
          message('g', 'user', {
            'text': _instructions,
            'files': files,
            ..._goalMetadata,
          }),
        ],
        historyRef,
        sourceVersion: '2.5.1',
      ).whereType<UserInput>().single;
      expect((past.text, past.automatic), ('', true));
      expect(past.attachments, hasLength(1));
    });

    test('a queued first one keeps its files and origin too', () {
      const payload = {
        'text': _instructions,
        'files': [
          {
            'data': 'bm90ZQ==',
            'name': 'n.txt',
            'mime': 'text/plain',
            'source': {'type': 'inline'},
          },
        ],
        ..._goalMetadata,
      };
      var state = apply(
        SessionState(historyRef),
        1,
        inboxFrame(
          'enqueued',
          item: {'type': 'user', 'delivery': 'queue', 'payload': payload},
        ),
      );
      final waiting = state.timeline.whereType<UserInput>().single;
      expect(waiting.delivery.known, DeliveryState.queued);
      expect((waiting.automatic, waiting.confirmed), (true, false));
      expect(waiting.attachments, hasLength(1));
      state = apply(
        state,
        2,
        inboxFrame('delivered', id: 'evt_delivered', seq: 1.0),
      );
      final row = state.timeline.whereType<UserInput>().single;
      expect((row.text, row.automatic, row.confirmed), ('', true, true));
      expect(row.attachments, hasLength(1));
      expect(state.pending, isEmpty);
    });

    test('a steer enters the conversation when it is delivered', () {
      var state = apply(SessionState(historyRef), 1, inboxFrame('enqueued'));
      final frame = {
        ...inboxFrame('delivered', id: 'evt_delivered', seq: 1.0),
        'created': 5000,
      };
      state = apply(state, 2, frame);
      expect(
        state.timeline.whereType<UserInput>().single.createdAt,
        DateTime.fromMillisecondsSinceEpoch(5000, isUtc: true),
      );
    });

    test('a message of the user keeps its text and its time', () {
      final past = projectOpenCodeHistory(
        [
          message('u', 'user', {'text': 'hi'}),
        ],
        historyRef,
        sourceVersion: '2.5.1',
      ).whereType<UserInput>().single;
      expect((past.text, past.automatic), ('hi', false));
      expect(
        past.createdAt,
        DateTime.fromMillisecondsSinceEpoch(1000, isUtc: true),
      );
      final live = apply(
        SessionState(historyRef),
        1,
        inboxFrame('enqueued'),
      ).timeline.whereType<UserInput>().single;
      expect(live.createdAt, past.createdAt);
    });
  });
}
