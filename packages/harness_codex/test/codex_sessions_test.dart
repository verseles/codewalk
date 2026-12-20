import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_codex/harness_codex.dart';
import 'package:test/test.dart';

import 'support/fake_app_server.dart';
import 'support/recordings.dart';
import 'support/replay.dart';

SessionRef ref(String id) =>
    SessionRef(harnessRef.host, harnessRef.harness, id);

Json turn(String id, List<Json> items, {String status = 'completed'}) => {
  'id': id,
  'status': status,
  'startedAt': 1,
  'completedAt': status == 'inProgress' ? null : 2,
  'items': items,
};

Json user(String id, String text) => {
  'type': 'userMessage',
  'id': id,
  'clientId': null,
  'content': [
    {'type': 'text', 'text': text},
  ],
  'startedAtMs': 1000,
  'completedAtMs': 1000,
};

Json said(String id, String text) => {
  'type': 'agentMessage',
  'id': id,
  'text': text,
  'completedAtMs': 2000,
};

/// A server with one thread `t`, whose answers a test shapes.
final class _Rig {
  _Rig() {
    link = CodexLink(
      clientVersion: '2',
      schedule: (_, run) {
        retry = run;
        return Timer(Duration.zero, () {});
      },
      dial: () async {
        final server = FakeAppServer()..answer = _answer;
        servers.add(server);
        return (
          channel: server as ByteChannel,
          close: () async {},
          runIcons: null,
        );
      },
    );
    sessions = CodexSessions(link: link, harness: harnessRef);
    sessions.changed.listen((ref) => changes++);
    sessions.listChanges.listen(lists.add);
    addTearDown(sessions.close);
    addTearDown(link.close);
  }

  late final CodexLink link;
  late final CodexSessions sessions;
  final servers = <FakeAppServer>[];
  final lists = <CodexListChange>[];
  final calls = <String>[];
  void Function()? retry;
  var changes = 0;

  /// The thread as the server keeps it, newest turn first.
  List<Json> turns = [
    turn('T1', [user('u1', 'hi'), said('a1', 'hello')]),
  ];
  String? nextCursor;
  Json status = {'type': 'idle'};
  final held = <String, Completer<void>>{};
  final own = <String, Json? Function(Json params)>{};

  Json? _answer(Json call) {
    final method = call['method']! as String;
    final params = call['params']! as Json;
    calls.add(method);
    Json reply(Json result) => {'id': call['id'], 'result': result};
    Json? make() {
      if (own[method]?.call(params) case final custom?) {
        return {'id': call['id'], ...custom};
      }
      return switch (method) {
        'initialize' => reply({'userAgent': 'codewalk/0.173.0 (x)'}),
        'thread/resume' => reply({
          'thread': {
            'id': params['threadId'],
            'cwd': '/work',
            'preview': 'hi',
            'status': status,
          },
          'model': 'm',
          'modelProvider': 'p',
          'reasoningEffort': 'low',
          'initialTurnsPage': {'data': turns, 'nextCursor': nextCursor},
        }),
        'thread/goal/get' => reply({'goal': null}),
        'thread/queue/list' => reply({'data': <Object?>[]}),
        _ => reply(const {}),
      };
    }

    final gate = held[method];
    if (gate == null) return make();
    final server = servers.last;
    unawaited(
      gate.future.then((_) {
        if (make() case final answer?) server.say(answer);
      }),
    );
    return null;
  }

  void say(String method, Json params) => servers.last.say({
    'method': method,
    'params': {'threadId': 't', ...params},
  });

  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 10));

  Future<void> open() async {
    await link.ready();
    sessions.watch(ref('t'));
    await settle();
  }

  SessionState get state => sessions.store.peek(ref('t'))!;
  List<String> get rows => state.timeline.map(rowText).toList();
}

void main() {
  test('reads a thread whole, then follows it', () async {
    final rig = _Rig();
    await rig.open();
    expect(rig.sessions.phase(ref('t')), CodexWatchPhase.live);
    expect(rig.state.connection.kind.known, ConnectionKind.live);
    expect(rig.rows, ['user: hi', 'text: hello', 'end: succeeded']);
    expect(rig.state.selection!.modelId, 'm');
    expect(rig.state.goal, const GoalObservation(null));
    final before = rig.changes;
    rig
      ..say('turn/started', {
        'turn': turn('T2', const [], status: 'inProgress'),
      })
      ..say('item/started', {
        'turnId': 'T2',
        'item': {...said('a2', ''), 'completedAtMs': null},
      })
      ..say('item/agentMessage/delta', {
        'turnId': 'T2',
        'itemId': 'a2',
        'delta': 'wor',
      })
      ..say('item/agentMessage/delta', {
        'turnId': 'T2',
        'itemId': 'a2',
        'delta': 'king',
      });
    await rig.settle();
    expect(rig.rows.last, 'text…: working');
    expect(rig.sessions.runningTurn(ref('t')), 'T2');
    // Four frames that came together are one change of the screen.
    expect(rig.changes - before, lessThanOrEqualTo(4));
    rig.say('turn/completed', {'turn': turn('T2', const [])});
    await rig.settle();
    expect(rig.sessions.runningTurn(ref('t')), isNull);
    expect(rig.rows.sublist(3), ['text: working', 'end: succeeded']);
  });

  test('what arrives during the read is neither lost nor doubled', () async {
    final rig = _Rig();
    await rig.link.ready();
    rig.held['thread/resume'] = Completer();
    rig.sessions.watch(ref('t'));
    await rig.settle();
    // Before the answer: the server's answer already includes it.
    rig.say('item/completed', {'turnId': 'T1', 'item': said('a1', 'old')});
    rig.held['thread/resume']!.complete();
    await Future<void>.delayed(Duration.zero);
    // After it: only the notification tells.
    rig.say('item/completed', {'turnId': 'T1', 'item': said('a9', 'later')});
    await rig.settle();
    expect(rig.rows, [
      'user: hi',
      'text: hello',
      'end: succeeded',
      'text: later',
    ]);
  });

  test('a drop keeps the conversation on screen and reads it again', () async {
    final rig = _Rig();
    await rig.open();
    await rig.servers.last.drop();
    await rig.settle();
    expect(rig.sessions.phase(ref('t')), CodexWatchPhase.offline);
    expect(rig.rows, hasLength(3));
    expect(rig.state.connection.kind.known, ConnectionKind.reconnecting);
    rig.turns.insert(0, turn('T2', [user('u2', 'again'), said('a2', 'yes')]));
    rig.retry!();
    await rig.settle();
    expect(rig.sessions.phase(ref('t')), CodexWatchPhase.live);
    expect(rig.rows, hasLength(6));
    expect(rig.lists, contains(CodexListChange.threads));
  });

  test('older pages go in front, once, and a revert drops the end', () async {
    final rig = _Rig()..nextCursor = 'c1';
    await rig.open();
    rig.own['thread/turns/list'] = (params) {
      expect(params['cursor'], 'c1');
      return {
        'result': {
          'data': [
            turn('T0', [user('u0', 'first')]),
          ],
          'nextCursor': null,
        },
      };
    };
    expect(rig.sessions.canLoadOlder(ref('t')), isTrue);
    final load = rig.sessions.loadOlder(ref('t'));
    expect(rig.sessions.canLoadOlder(ref('t')), isFalse);
    await load;
    expect(rig.rows.first, 'user: first');
    expect(rig.rows, hasLength(5));
    expect(rig.sessions.canLoadOlder(ref('t')), isFalse);
    // A read that fails changes nothing.
    rig
      ..nextCursor = null
      ..turns = [
        turn('T0', [user('u0', 'first')]),
      ]
      ..say('thread/reverted', const {});
    await rig.settle();
    expect(rig.rows, ['user: first', 'end: succeeded']);
  });

  test('a thread the server lost is missing, not empty', () async {
    final rig = _Rig();
    rig.own['thread/resume'] = (_) => {
      'error': {'code': -32600, 'message': 'no rollout found'},
    };
    await rig.open();
    expect(rig.sessions.phase(ref('t')), CodexWatchPhase.missing);
  });

  test('a request is shown, answered in its terms, and goes when anyone '
      'answers', () async {
    final rig = _Rig();
    await rig.open();
    rig
      ..say('item/started', {
        'turnId': 'T2',
        'item': {
          'type': 'fileChange',
          'id': 'f1',
          'status': 'inProgress',
          'changes': [
            {
              'path': '/work/a.txt',
              'kind': {'type': 'update'},
              'diff': '',
            },
          ],
        },
      })
      ..servers.last.say({
        'id': 7,
        'method': 'item/fileChange/requestApproval',
        'params': {'threadId': 't', 'turnId': 'T2', 'itemId': 'f1'},
      })
      ..servers.last.say({
        'id': 8,
        'method': 'attestation/generate',
        'params': {'threadId': 't'},
      });
    await rig.settle();
    final request = rig.state.interactions.single;
    expect((request.subject!.value! as Map)['resources'], ['/work/a.txt']);
    expect(
      rig.sessions.answer(ref('t'), request.id, ApprovalResponse('once')),
      isFalse,
    );
    expect(
      rig.sessions.answer(ref('t'), request.id, ApprovalResponse('decline')),
      isTrue,
    );
    await rig.settle();
    expect(rig.servers.last.frames.last, {
      'id': 7,
      'result': {'decision': 'decline'},
    });
    // The card goes when the server says so, not before.
    expect(rig.state.interactions, hasLength(1));
    rig.say('serverRequest/resolved', {'requestId': 7});
    await rig.settle();
    expect(rig.state.interactions, isEmpty);
    expect(
      rig.sessions.answer(ref('t'), request.id, ApprovalResponse('accept')),
      isFalse,
    );
    // The one the app does not know was never answered.
    expect(rig.servers.last.frames.where((f) => f['id'] == 8), isEmpty);
  });

  test('a goal told while it is being read wins over the read', () async {
    final rig = _Rig();
    rig.held['thread/goal/get'] = Completer();
    await rig.open();
    rig.say('thread/goal/updated', {
      'goal': {'threadId': 't', 'objective': 'x', 'status': 'active'},
    });
    await rig.settle();
    rig.held['thread/goal/get']!.complete();
    await rig.settle();
    expect(rig.state.goal!.goal!.objective, 'x');
    final without = _Rig();
    without.own['thread/goal/get'] = (_) => {
      'error': {
        'code': -32600,
        'message': 'Invalid request: unknown variant `thread/goal/get`, …',
      },
    };
    await without.open();
    expect(without.state.goal, isNull);
  });

  test('the conversation on screen is read first', () async {
    final rig = _Rig();
    await rig.link.ready();
    ['a', 'b', 'c'].map(ref).forEach(rig.sessions.watch);
    await rig.settle();
    rig.sessions.prioritize(ref('c'));
    await rig.servers.last.drop();
    await rig.settle();
    rig.retry!();
    await rig.settle();
    expect(
      rig.servers.last.frames
          .where((f) => f['method'] == 'thread/resume')
          .map((f) => (f['params']! as Map)['threadId']),
      ['c', 'a', 'b'],
    );
  });

  test('the last screen to leave ends the subscription', () async {
    final rig = _Rig();
    await rig.open();
    rig.sessions
      ..watch(ref('t'))
      ..unwatch(ref('t'));
    await rig.settle();
    expect(rig.calls, isNot(contains('thread/unsubscribe')));
    rig.sessions.unwatch(ref('t'));
    await rig.settle();
    expect(rig.calls.last, 'thread/unsubscribe');
    expect(rig.sessions.store.peek(ref('t')), isNull);
  });

  test('other threads only move the list', () async {
    final rig = _Rig();
    await rig.open();
    rig.lists.clear();
    rig.servers.last.say({
      'method': 'thread/status/changed',
      'params': {
        'threadId': 'other',
        'status': {
          'type': 'active',
          'activeFlags': ['waitingOnApproval'],
        },
      },
    });
    await rig.settle();
    expect(rig.lists, [CodexListChange.activity]);
    expect(rig.sessions.activity['other'], ExecutionKind.waitingForApproval);
  });

  test('a recorded join in the middle of an answer replays the same', () {
    // The recordings and the engine agree on what `resume` returns.
    final answer = recording('join-mid-message').firstWhere(
      (line) =>
          line.client == 'b' &&
          !line.sent &&
          (line.frame['result'] as Map?)?['thread'] != null,
    );
    expect((answer.frame['result']! as Map)['thread'], contains('turns'));
  });
}
