import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_net/codewalk_net.dart';
import 'package:harness_opencode/harness_opencode.dart';
import 'package:test/test.dart';

import 'execution_replay_test.dart' show refOf;
import 'execution_test_data.dart' show executionFrame;
import 'history_test_data.dart';
import 'inbox_test_data.dart';
import 'interaction_test_data.dart' show formData, interactionFrame;
import 'session_reader_test.dart' show TestTransport, response;
import 'support/fixture_replay.dart';

/// A scripted transport generation stream: the test decides what arrives.
final class ScriptedConnection implements RecoveringSseConnection {
  final _controller = StreamController<SseRecoveryUpdate>();
  final released = <int>[];
  var wakes = 0;
  @override
  int generation = 0;
  @override
  Stream<SseRecoveryUpdate> get updates => _controller.stream;
  @override
  void releaseGeneration(int generation) => released.add(generation);
  @override
  void wake({bool resumed = false}) => wakes++;
  @override
  Future<void> close() => _controller.close();

  void connect(int next, {Object? first = const {'type': 'server.connected'}}) {
    generation = next;
    _controller.add(
      SseConnected(
        next,
        firstFrame: first == null ? null : SseFrame(data: jsonEncode(first)),
      ),
    );
  }

  void send(Iterable<Object?> frames) => _controller.add(
    SseBatch(generation, [
      for (final f in frames) SseFrame(data: f is String ? f : jsonEncode(f)),
    ]),
  );

  /// A connection attempt refused before it connected, as the transport
  /// reports it: a generation the owner never saw.
  void refuse(int attempt, int status) => _controller.add(
    SseDisconnected(
      attempt,
      TransportException(TransportFailure.unexpectedStatus, statusCode: status),
      terminal: true,
    ),
  );

  void drop({TransportFailure failure = TransportFailure.connection}) =>
      _controller.add(
        SseDisconnected(
          generation,
          TransportException(failure),
          terminal: false,
        ),
      );
}

/// Path-keyed reads; the test swaps bodies between generations.
final class Reads {
  Reads(this.session);
  final String session;
  Object? active = const {'data': <String, Object?>{}};
  Object? record;
  Object? inbox = const {'data': <Object?>[]};
  List<Object?> history = const [];
  String? nextCursor;
  Object? permissions = const {'data': <Object?>[]};
  Object? forms = const {'data': <Object?>[]};
  int? sessionStatus;
  final paths = <String>[];
  Completer<void>? gate;

  /// The direct children the listing returns.
  List<String> children = const [];
  int? childrenStatus;
  final childOutcomes = <String, String>{};
  final childRecords = <String, Map<String, Object?>>{};
  final missingChildRecords = <String>{};

  /// Holds the active-map answer already read until completed.
  Completer<void>? activeGate;

  late final transport = TestTransport((request, _) async {
    paths.add(request.path);
    if (gate != null) await gate!.future;
    final uri = Uri.parse(request.path);
    final tail = uri.pathSegments.last;
    if (uri.pathSegments.length == 3) {
      if (missingChildRecords.contains(tail)) {
        return response({'error': 'missing child'}, status: 404);
      }
      if (childRecords[tail] case final child?) {
        return response({'data': child});
      }
    }
    if (uri.queryParameters.containsKey('parentID')) {
      if (childrenStatus case final status?) {
        return response({'error': 'child listing unavailable'}, status: status);
      }
      return response({
        'data': [
          for (final child in children)
            {
              'id': child,
              'parentID': session,
              'title': 'Child',
              'projectID': 'global',
              'outcome': ?childOutcomes[child],
              'time': {'created': 1, 'updated': 1},
            },
        ],
      });
    }
    if (tail == 'active' && activeGate != null) {
      final body = active;
      await activeGate!.future;
      return response(body);
    }
    if (tail == session && sessionStatus != null) {
      return response({'error': 'x'}, status: sessionStatus!);
    }
    return response(switch (tail) {
      'active' => active,
      'inbox' => inbox,
      'message' => {
        'data': history,
        'cursor': {'previous': null, 'next': nextCursor},
      },
      'permission' => permissions,
      'form' => forms,
      _ =>
        record ??
            {
              'data': {
                'id': session,
                'title': 'Session',
                'projectID': 'global',
                'time': {'created': 1, 'updated': 1},
              },
            },
    });
  });
}

/// A timer the test fires.
final class ScheduledRun implements Timer {
  ScheduledRun(this.delay, this._run);
  final Duration delay;
  final void Function() _run;
  @override
  bool isActive = true;
  @override
  int get tick => 0;
  @override
  void cancel() => isActive = false;
  void fire() {
    if (!isActive) return;
    isActive = false;
    _run();
  }
}

final class Harness {
  Harness(
    String session, {
    bool observeChildren = false,
    int maxChildren = 64,
    int maxHeldFrames = 4096,
    int maxHeldBytes = 32 * 1024 * 1024,
    DateTime Function()? now,
  }) : ref = refOf(session),
       reads = Reads(session) {
    owner = OpenCodeStreamOwner(
      connection: connection,
      reader: OpenCodeSessionReader(reads.transport, harness: historyHarness),
      store: store,
      harness: historyHarness,
      sourceVersion: '2.0.22',
      now: now ?? () => clock,
      delay: (delay) async => delays.add(delay),
      schedule: (delay, run) {
        final timer = ScheduledRun(delay, run);
        timers.add(timer);
        return timer;
      },
      observeChildren: observeChildren,
      maxChildren: maxChildren,
      maxHeldFrames: maxHeldFrames,
      maxHeldBytes: maxHeldBytes,
    )..start();
    owner.updates.listen(updates.add);
  }

  DateTime clock = DateTime.utc(2026, 10, 14);

  /// The waits between attempts, and the reads left for later.
  final delays = <Duration>[];
  final timers = <ScheduledRun>[];
  final SessionRef ref;
  final Reads reads;
  final connection = ScriptedConnection();
  final store = SessionStore(maxSessions: 8);
  late final OpenCodeStreamOwner owner;
  final updates = <OpenCodeStreamUpdate>[];

  SessionState get state => store.read(ref)!;

  Future<void> settle() async {
    for (var i = 0; i < 40; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  Future<void> connect(int generation) async {
    connection.connect(generation);
    await settle();
  }

  Future<void> send(Iterable<Object?> frames) async {
    connection.send(frames);
    await settle();
  }

  List<String> get ids => [for (final i in state.timeline) i.id.value];

  void expectConsistent() {
    expect(ids.toSet(), hasLength(ids.length), reason: 'duplicate identity');
    expect(state.execution?.kind.known, isNot(ExecutionKind.running));
  }
}

Map<String, Object?> capture(String path) =>
    jsonDecode(File('${OpenCodeFixtures().root.path}/$path').readAsStringSync())
        as Map<String, Object?>;

List<Map<String, Object?>> events(Map<String, Object?> node, String key) =>
    ((node[key]! as Map)['events'] as List).cast<Map<String, Object?>>();

/// Watched sessions whose record reads wait on their own gate.
final class GatedSessions {
  GatedSessions(List<String> ids, {int workers = 2, bool children = false})
    : gates = {for (final id in ids) id: Completer<void>()} {
    final transport = TestTransport((request, _) async {
      final segments = Uri.parse(request.path).pathSegments;
      final tail = segments.last;
      if (segments.length == 3 && tail != 'active') {
        started.add(tail);
        reading++;
        if (reading > peak) peak = reading;
        await gates[tail]!.future;
        reading--;
        return response({
          'data': {
            'id': tail,
            'title': 'Session',
            'projectID': 'global',
            'time': {'created': 1, 'updated': 1},
          },
        });
      }
      return response(switch (tail) {
        'active' => {'data': <String, Object?>{}},
        'message' => {
          'data': <Object?>[],
          'cursor': {'previous': null, 'next': null},
        },
        _ => {'data': <Object?>[]},
      });
    });
    owner = OpenCodeStreamOwner(
      connection: connection,
      reader: OpenCodeSessionReader(transport, harness: historyHarness),
      store: store,
      harness: historyHarness,
      sourceVersion: '2.0.22',
      delay: (_) async {},
      hydrationWorkers: workers,
      observeChildren: children,
    )..start();
  }

  final Map<String, Completer<void>> gates;
  final started = <String>[];
  var reading = 0;
  var peak = 0;
  final connection = ScriptedConnection();
  final store = SessionStore(maxSessions: 8);
  late final OpenCodeStreamOwner owner;

  Future<void> settle() async {
    for (var i = 0; i < 40; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }
}

void main() {
  group('generation gate', () {
    test('hydrates a session, then applies frames in order', () async {
      final h = Harness('ses_a');
      h.owner.watch(h.ref);
      await h.connect(1);
      expect(h.reads.paths.map((p) => p.split('?').first), [
        'api/session/active',
        'api/session/ses_a',
        'api/session/ses_a/inbox',
        'api/session/ses_a/message',
        'api/session/ses_a/permission',
        'api/session/ses_a/form',
      ]);
      expect(h.connection.released, [1]);
      expect(h.state.connection.kind.known, ConnectionKind.live);
      await h.send([
        {
          'id': 'evt_s',
          'created': 1,
          'type': 'session.execution.started',
          'data': {'sessionID': 'ses_a'},
          'durable': {'aggregateID': 'ses_a', 'seq': 1, 'version': 1},
        },
      ]);
      expect(h.state.execution!.kind.known, ExecutionKind.running);
      final updated = h.updates.whereType<OpenCodeConnectionUpdated>();
      expect(updated.map((u) => u.kind), [ConnectionKind.live]);
    });

    test('catches up two sessions at once, the shown one first, without '
        'holding the stream (#562, #567)', () async {
      final g = GatedSessions(['ses_a', 'ses_b', 'ses_c']);
      final gates = g.gates;
      final started = g.started;
      final connection = g.connection;
      final store = g.store;
      final owner = g.owner;
      Future<void> settle() => g.settle();

      for (final id in ['ses_a', 'ses_b', 'ses_c']) {
        owner.watch(refOf(id));
      }
      owner.prioritize(refOf('ses_c'));
      connection.connect(1);
      await settle();
      // Two at a time, the shown session first.
      expect(started, ['ses_c', 'ses_a']);
      expect(g.peak, 2);
      expect(connection.released, [1]);
      gates['ses_c']!.complete();
      await settle();
      // The shown one is live while the others still read.
      expect(
        store.read(refOf('ses_c'))!.connection.kind.known,
        ConnectionKind.live,
      );
      expect(
        store.read(refOf('ses_a'))!.connection.kind.known,
        isNot(ConnectionKind.live),
      );
      // A free worker takes the next one while the other still reads.
      expect(started, ['ses_c', 'ses_a', 'ses_b']);
      // A session watched meanwhile waits for its turn.
      owner.watch(refOf('ses_d'));
      gates['ses_d'] = Completer<void>()..complete();
      gates['ses_a']!.complete();
      gates['ses_b']!.complete();
      await settle();
      expect(started, containsAllInOrder(['ses_c', 'ses_a', 'ses_b', 'ses_d']));
      expect(g.peak, 2);
      expect(connection.released, [1]);
      for (final id in ['ses_a', 'ses_b', 'ses_c', 'ses_d']) {
        expect(
          store.read(refOf(id))!.connection.kind.known,
          ConnectionKind.live,
        );
      }
      await owner.close();
    });

    test('a session no longer shown loses its place (#562)', () async {
      final g = GatedSessions(['ses_a', 'ses_b', 'ses_c'], workers: 1);
      for (final id in ['ses_a', 'ses_b', 'ses_c']) {
        g.owner.watch(refOf(id));
      }
      g.owner
        ..prioritize(refOf('ses_c'))
        // Withdrawing another session keeps the shown one first.
        ..deprioritize(refOf('ses_b'));
      g.connection.connect(1);
      await g.settle();
      expect(g.started, ['ses_c']);
      g.owner.deprioritize(refOf('ses_c'));
      g.connection.connect(2);
      await g.settle();
      expect(g.started, ['ses_c', 'ses_a']);
      for (final gate in g.gates.values) {
        gate.complete();
      }
      await g.settle();
      expect(g.connection.released, [1, 2]);
      await g.owner.close();
    });

    test('a connection frame other than server.connected is refused', () async {
      final h = Harness('ses_a');
      h.owner.watch(h.ref);
      h.connection.connect(1, first: {'type': 'session.renamed'});
      await h.settle();
      expect(h.connection.released, isEmpty);
      expect(h.reads.paths, isEmpty);
      final update = h.updates.whereType<OpenCodeConnectionUpdated>().single;
      expect(update.failure, OpenCodeStreamFailure.malformedControl);
    });

    test('a newer generation discards the older hydration', () async {
      final h = Harness('ses_a');
      h.owner.watch(h.ref);
      h.reads.gate = Completer();
      h.connection.connect(1);
      await h.settle();
      h.connection.connect(2);
      await h.settle();
      h.reads.gate!.complete();
      h.reads.gate = null;
      await h.settle();
      expect(h.connection.released, [1, 2]);
      expect(h.state.hydrationGeneration, '2');
    });

    test(
      'a missing session is evicted; frames for others are ignored',
      () async {
        final h = Harness('ses_a');
        h.owner.watch(h.ref);
        h.reads.sessionStatus = 404;
        await h.connect(1);
        expect(h.updates.whereType<OpenCodeSessionEvicted>().single.ref, h.ref);
        expect(h.store.read(h.ref), isNull);
        expect(h.connection.released, [1]);
        await h.send([
          'not json',
          {
            'type': 'session.text.started',
            'data': {'sessionID': 'ses_b'},
          },
        ]);
        expect(h.store.length, 0);
      },
    );

    test(
      'a rejected frame triggers one bounded re-read, never a guess',
      () async {
        final h = Harness('ses_a');
        h.owner.watch(h.ref);
        await h.connect(1);
        final before = h.reads.paths.length;
        await h.send([
          {
            'type': 'session.text.started',
            'data': {'sessionID': 'ses_a'},
          },
        ]);
        expect(h.reads.paths.length - before, 6);
        for (var i = 0; i < 5; i++) {
          await h.send([
            {
              'type': 'session.text.started',
              'data': {'sessionID': 'ses_a'},
            },
          ]);
        }
        // Three repairs per generation, then the session is set aside.
        expect(h.reads.paths.length - before, 18);
        final aside = h.updates.whereType<OpenCodeConnectionUpdated>().last;
        expect(aside.failure, OpenCodeStreamFailure.hydrationExhausted);
        expect(aside.session, h.ref);
      },
    );

    test(
      'a session watched after release keeps its frames until hydrated',
      () async {
        final h = Harness('ses_a');
        await h.connect(1);
        h.reads.gate = Completer();
        h.owner.watch(h.ref);
        await h.settle();
        final enqueued = {
          'id': 'evt_q',
          'created': 1,
          'type': 'session.inbox.enqueued',
          'data': {
            'sessionID': 'ses_a',
            'inboxID': 'msg_q',
            'item': {
              'type': 'user',
              'payload': {'text': 'hello'},
              'delivery': 'steer',
            },
          },
          'durable': {'aggregateID': 'ses_a', 'seq': 1, 'version': 1},
        };
        await h.send([enqueued]);
        expect(h.state.timeline, isEmpty);
        h.reads.gate!.complete();
        h.reads.gate = null;
        await h.settle();
        expect(h.state.timeline.whereType<UserInput>(), hasLength(1));
        expect(h.state.pending, hasLength(1));
      },
    );
  });

  group('waiting prompt reconciliation (#597)', () {
    test(
      'settlement re-reads a prompt whose delivered frame was lost',
      () async {
        final h = Harness('ses_a');
        h.owner.watch(h.ref);
        await h.connect(1);
        h.reads.history = [
          message('in', 'user', {'text': 'hello'}),
        ];
        await h.send([
          inboxFrame('enqueued', seq: 1.0),
          executionFrame('succeeded', seq: 2.0),
        ]);
        expect(
          h.reads.paths.where((path) => path.contains('/message')).length,
          greaterThanOrEqualTo(2),
        );
        final row = h.state.timeline.whereType<UserInput>().single;
        expect(row.confirmed, isTrue);
        expect(row.delivery.known, isNot(DeliveryState.accepted));
        expect(h.state.pending, isEmpty);
        await h.owner.close();
      },
    );

    test('a queue still listed by the server remains waiting', () async {
      final h = Harness('ses_a');
      h.owner.watch(h.ref);
      await h.connect(1);
      h.reads.inbox = {
        'data': [
          {
            'id': 'msg_in',
            'sessionID': 'ses_a',
            'type': 'user',
            'payload': {'text': 'hello'},
            'delivery': 'queue',
            'time': {'created': 1000},
          },
        ],
      };
      await h.send([
        inboxFrame(
          'enqueued',
          item: userItem('hello', delivery: 'queue'),
          seq: 1.0,
        ),
        executionFrame('succeeded', seq: 2.0),
      ]);
      expect(
        h.state.pending.any(
          (item) => openCodeMessageIdOf(item.id, h.ref) == 'msg_in',
        ),
        isTrue,
      );
      // The re-read ran and the server's own listing kept the queue open.
      expect(
        h.reads.paths.where((path) => path.endsWith('/inbox')).length,
        greaterThanOrEqualTo(2),
      );
      expect(h.state.connection.kind.known, ConnectionKind.live);
      await h.owner.close();
    });
  });

  group('races', () {
    test('a drop while hydrating never claims the session live', () async {
      final h = Harness('ses_a');
      h.owner.watch(h.ref);
      h.reads.gate = Completer();
      h.connection.connect(1);
      await h.settle();
      h.connection.drop();
      await h.settle();
      h.reads.gate!.complete();
      h.reads.gate = null;
      await h.settle();
      expect(h.state.connection.kind.known, isNot(ConnectionKind.live));
      final kinds = [
        for (final u in h.updates.whereType<OpenCodeConnectionUpdated>())
          u.kind,
      ];
      expect(kinds, [ConnectionKind.live, ConnectionKind.reconnecting]);
      expect(
        h.updates.whereType<OpenCodeConnectionUpdated>().where(
          (u) => u.failure != null,
        ),
        isEmpty,
      );
      await h.connect(2);
      expect(h.connection.released, [1, 2]);
      expect(h.state.connection.kind.known, ConnectionKind.live);
    });

    test(
      'a session set aside for held-frame overflow is read again later',
      () async {
        final h = Harness('ses_a', maxHeldFrames: 256);
        await h.connect(1);
        h.reads.gate = Completer();
        // One frame more than the cap while hydrating.
        h.owner.watch(h.ref);
        await h.settle();
        await h.send([
          for (var i = 0; i < 257; i++)
            {
              'type': 'session.future.fact',
              'data': {'sessionID': 'ses_a'},
            },
        ]);
        final aside = h.updates.whereType<OpenCodeConnectionUpdated>().last;
        expect(aside.failure, OpenCodeStreamFailure.hydrationExhausted);
        h.reads.gate!.complete();
        h.reads.gate = null;
        await h.settle();
        expect(h.state.connection.kind.known, isNot(ConnectionKind.live));
        expect(h.state.diagnostics, isEmpty);
        h.timers.single.fire();
        await h.settle();
        expect(h.state.connection.kind.known, ConnectionKind.live);
      },
    );

    test('watching beyond the store capacity is refused', () async {
      final h = Harness('ses_a');
      for (var i = 0; i < 8; i++) {
        expect(h.owner.watch(refOf('ses_$i')), isTrue);
      }
      expect(h.owner.watch(refOf('ses_overflow')), isFalse);
      expect(h.owner.watch(refOf('ses_0')), isTrue);
      expect(h.store.length, 8);
      await h.connect(1);
      expect(h.connection.released, [1]);
    });

    test(
      'a session evicted from a shared store is re-read, not dropped',
      () async {
        final h = Harness('ses_a');
        h.owner.watch(h.ref);
        await h.connect(1);
        for (var i = 0; i < 8; i++) {
          h.store.open(refOf('ses_other_$i'));
        }
        expect(h.store.peek(h.ref), isNull);
        final before = h.reads.paths.length;
        await h.send([
          {
            'type': 'session.future.fact',
            'data': {'sessionID': 'ses_a'},
          },
        ]);
        expect(h.reads.paths.length - before, 6);
        expect(h.store.peek(h.ref), isNotNull);
        expect(h.state.connection.kind.known, ConnectionKind.live);
      },
    );

    test('a frame with an empty session is skipped', () async {
      final h = Harness('ses_a');
      h.owner.watch(h.ref);
      await h.connect(1);
      await h.send([
        {
          'type': 'session.future.fact',
          'data': {'sessionID': ''},
        },
        {
          'type': 'session.future.fact',
          'data': {'sessionID': 'ses_a'},
        },
      ]);
      expect(h.state.diagnostics, hasLength(1));
    });
  });

  group('done-when fixtures', () {
    test(
      'drop mid-text (capture B) recovers the completed turn once',
      () async {
        final b = capture('b/disconnect-reconnect.json');
        final calls = (b['calls']! as List).cast<Map<String, Object?>>();
        Object? body(int i) => calls[i]['response'];
        final session = ((body(0)! as Map)['data'] as Map)['id'] as String;
        final h = Harness(session);
        h.reads.record = body(2);
        h.owner.watch(h.ref);
        await h.connect(1);
        final partial = events(b, 'partialStream').skip(1).toList();
        expect(partial.last['type'], 'session.text.delta');
        await h.send(partial);
        expect(h.state.execution!.kind.known, ExecutionKind.running);
        expect(h.state.timeline.whereType<AssistantText>(), hasLength(1));

        h.connection.drop();
        await h.settle();
        expect(h.state.connection.kind.known, ConnectionKind.reconnecting);
        // Reads after completion: session, inbox and history (served newest
        // first, as hydration asks), plus an active map without the session.
        h.reads
          ..record = body(5)
          ..inbox = body(6)
          ..history = (((body(7)! as Map)['data'] as List).reversed.toList())
          ..active = body(12);
        await h.connect(2);
        await h.send(events(b, 'reconnectedStream').skip(1));

        h.expectConsistent();
        expect(h.state.execution!.kind.known, ExecutionKind.idle);
        expect(
          h.state.execution!.lastOutcome!.kind.known,
          ExecutionOutcomeKind.succeeded,
        );
        final text = h.state.timeline.whereType<AssistantText>().single;
        expect(text.text, isNotEmpty);
        expect(
          h.state.info!.title,
          (events(b, 'reconnectedStream').last['data']! as Map)['title'],
        );
        expect(h.connection.released, [1, 2]);
      },
    );

    test('drop mid-tool (capture B) leaves one tool and no running', () async {
      final b = capture('b/disconnect-reconnect.json');
      final calls = (b['calls']! as List).cast<Map<String, Object?>>();
      Object? body(int i) => calls[i]['response'];
      final session = ((body(0)! as Map)['data'] as Map)['id'] as String;
      final h = Harness(session);
      h.reads.record = body(2);
      h.owner.watch(h.ref);
      await h.connect(1);
      final partial = events(b, 'partialStream').skip(1).toList();
      final called = partial.indexWhere(
        (e) => e['type'] == 'session.tool.called',
      );
      await h.send(partial.take(called + 1));
      expect(h.state.timeline.whereType<ToolCall>(), hasLength(1));
      h.connection.drop();
      await h.settle();
      h.reads
        ..record = body(5)
        ..history = (((body(7)! as Map)['data'] as List).reversed.toList())
        ..active = body(12);
      await h.connect(2);
      h.expectConsistent();
      expect(h.state.timeline.whereType<ToolCall>(), hasLength(1));
    });

    test(
      'a reconnection or first attempt refused terminally stops the stream',
      () async {
        final h = Harness('ses_a');
        h.owner.watch(h.ref);
        await h.connect(1);
        h.connection.drop();
        await h.settle();
        h.connection.refuse(2, 401);
        await h.settle();
        final kinds = [
          for (final u in h.updates.whereType<OpenCodeConnectionUpdated>())
            u.kind,
        ];
        expect(kinds.last, ConnectionKind.authRequired);
        final fresh = Harness('ses_a');
        fresh.owner.watch(fresh.ref);
        fresh.connection.refuse(1, 404);
        await fresh.settle();
        expect(
          fresh.updates.whereType<OpenCodeConnectionUpdated>().single.kind,
          ConnectionKind.incompatible,
        );
        // A stale non-terminal end of an unseen attempt is still ignored.
        h.connection.generation = 7;
        h.connection.drop();
        await h.settle();
        expect(
          h.updates.whereType<OpenCodeConnectionUpdated>().last.kind,
          ConnectionKind.authRequired,
        );
      },
    );

    test('drop during a pending approval keeps or settles it once', () async {
      final c = capture('c/native-interactions.json');
      final frames = (c['events'] as List).cast<Map<String, Object?>>();
      final asked = frames.firstWhere((e) => e['type'] == 'permission.asked');
      final data = asked['data']! as Map<String, Object?>;
      final session = data['sessionID']! as String;
      final h = Harness(session);
      h.owner.watch(h.ref);
      await h.connect(1);
      await h.send([asked]);
      expect(h.state.interactions, hasLength(1));
      h.connection.drop();
      await h.settle();
      // Still pending on the server: one request, same identity.
      h.reads.permissions = {
        'data': [data],
      };
      await h.connect(2);
      expect(h.state.interactions.single.id.value, data['id']);
      h.connection.drop();
      await h.settle();
      // Answered while disconnected: the authoritative list is empty.
      h.reads.permissions = const {'data': <Object?>[]};
      await h.connect(3);
      expect(h.state.interactions, isEmpty);
      h.expectConsistent();
    });

    test('drop during revert (capture D) converges on the server', () async {
      final d = capture('d/revert-file-effects.json');
      final frames = (d['events'] as List).cast<Map<String, Object?>>();
      final calls = (d['calls']! as List).cast<Map<String, Object?>>();
      final session = (d['summary']! as Map)['rootSessionID'] as String;
      Object? last(String suffix) => calls.lastWhere(
        (c) =>
            c['method'] == 'GET' &&
            (c['path']! as String).split('?').first.endsWith(suffix),
      )['response'];
      final h = Harness(session);
      h.owner.watch(h.ref);
      await h.connect(1);
      final staged = frames.indexWhere(
        (e) => e['type'] == 'session.revert.staged',
      );
      await h.send(frames.skip(1).take(staged));
      expect(h.state.revert!.kind.known, RevertKind.staged);
      final before = h.ids.length;
      expect(before, greaterThan(0));
      h.connection.drop();
      await h.settle();
      // Committed while disconnected: the final reads have no revert,
      // no history and no inbox.
      h.reads
        ..record = last(session)
        ..inbox = last('/inbox')
        ..history = ((last('/message')! as Map)['data'] as List).reversed
            .toList();
      await h.connect(2);
      h.expectConsistent();
      expect(h.state.revert!.kind.known, RevertKind.none);
      expect(h.state.timeline, isEmpty);
      expect(h.state.pending, isEmpty);
    });

    test('an overflow disconnect reconnects without stale running', () async {
      final h = Harness('ses_a');
      h.reads.active = {
        'data': {
          'ses_a': {'type': 'running'},
        },
      };
      h.owner.watch(h.ref);
      await h.connect(1);
      expect(h.state.execution!.kind.known, ExecutionKind.running);
      h.connection.drop(failure: TransportFailure.bufferOverflow);
      await h.settle();
      expect(
        h.updates.whereType<OpenCodeConnectionUpdated>().last.kind,
        ConnectionKind.reconnecting,
      );
      h.reads.active = const {'data': <String, Object?>{}};
      await h.connect(2);
      h.expectConsistent();
      expect(h.connection.released, [1, 2]);
      expect(h.state.connection.kind.known, ConnectionKind.live);
    });

    test('a restart with shutdown resumes idle, not running', () async {
      final c = capture('c/provider-form-dismiss.json');
      final frames = (c['events'] as List).cast<Map<String, Object?>>();
      final shutdown = frames.firstWhere(
        (e) =>
            e['type'] == 'session.execution.interrupted' &&
            (e['data']! as Map)['reason'] == 'shutdown',
      );
      final session = (shutdown['data']! as Map)['sessionID'] as String;
      final started = frames.lastWhere(
        (e) =>
            e['type'] == 'session.execution.started' &&
            (e['data']! as Map)['sessionID'] == session,
      );
      final h = Harness(session);
      h.owner.watch(h.ref);
      await h.connect(1);
      await h.send([started, shutdown]);
      expect(
        h.state.execution!.kind.known,
        ExecutionKind.interruptedPendingResume,
      );
      h.connection.drop();
      await h.settle();
      await h.connect(2);
      h.expectConsistent();
      expect(h.state.execution!.kind.known, ExecutionKind.idle);
    });

    test(
      'session.permissions emits OpenCodeSessionRulesUpdated when ready',
      () async {
        final h = Harness('ses_a');
        h.owner.watch(h.ref);
        await h.connect(1);
        final frame = {
          'id': 'evt_perm',
          'type': 'session.permissions',
          'data': {
            'sessionID': 'ses_a',
            'permissions': [
              {'action': '*', 'resource': '*', 'effect': 'allow'},
            ],
          },
        };
        await h.send([frame]);
        final updates = h.updates
            .whereType<OpenCodeSessionRulesUpdated>()
            .toList();
        expect(updates, hasLength(1));
        expect(updates.first.ref, h.ref);
        expect(updates.first.rules.endsWithWildcardAllow, isTrue);
      },
    );

    test('malformed session.permissions triggers repair', () async {
      final h = Harness('ses_a');
      h.owner.watch(h.ref);
      await h.connect(1);
      final initialPathCount = h.reads.paths.length;
      final badFrame = {
        'id': 'evt_bad',
        'type': 'session.permissions',
        'data': {
          'sessionID': 'ses_a',
          'permissions': 'not_a_list', // structurally malformed
        },
      };
      await h.send([badFrame]);
      await h.settle();
      // Repair causes re-hydration
      expect(h.reads.paths.length, greaterThan(initialPathCount));
    });

    test(
      'unrecognized session.permissions emits rules updated without repair',
      () async {
        final h = Harness('ses_a');
        h.owner.watch(h.ref);
        await h.connect(1);
        final initialPathCount = h.reads.paths.length;
        final frame = {
          'id': 'evt_unrec',
          'type': 'session.permissions',
          'data': {
            'sessionID': 'ses_a',
            'permissions': [
              {'action': 'read'}, // valid list with unmodeled rule shape
            ],
          },
        };
        await h.send([frame]);
        await h.settle();
        final updates = h.updates
            .whereType<OpenCodeSessionRulesUpdated>()
            .toList();
        expect(updates, hasLength(1));
        expect(updates.first.rules.recognized, isFalse);
        expect(h.reads.paths.length, equals(initialPathCount));
      },
    );
  });

  group('running children', () {
    const running = {'type': 'running'};
    const repairFrame = {
      'id': 'evt_bad',
      'type': 'session.permissions',
      'data': {'sessionID': 'ses_a', 'permissions': 'not_a_list'},
    };
    Map<String, Object?> childRecord(String id, {String? outcome}) => {
      'id': id,
      'parentID': 'ses_a',
      'title': 'Verified $id',
      'projectID': 'global',
      'outcome': ?outcome,
      'time': {'created': 1, 'updated': 2},
    };
    List<SessionRef?> children(Harness h) => [
      for (final w in h.state.work)
        if (w.status.known == WorkStatus.running) w.child,
    ];

    for (final keepRunning in [false, true]) {
      test(
        'new children displace terminal residents, ongoing=$keepRunning',
        () async {
          final h = Harness('ses_a', observeChildren: true, maxChildren: 2);
          h.reads.children = ['ses_old', 'ses_done'];
          h.reads.childOutcomes.addAll({
            'ses_old': 'succeeded',
            'ses_done': 'succeeded',
          });
          if (keepRunning) {
            h.reads.active = {
              'data': {
                'ses_old': {'type': 'running'},
              },
            };
          }
          h.owner.watch(h.ref);
          await h.connect(1);
          expect(h.state.work, hasLength(2));
          h.reads.children = ['ses_new', 'ses_done'];
          h.reads.active = {
            'data': {
              if (keepRunning) 'ses_old': {'type': 'running'},
              'ses_new': {'type': 'running'},
            },
          };
          await h.send([
            {
              'type': 'session.created',
              'data': {'sessionID': 'ses_new', 'parentID': 'ses_a'},
            },
          ]);
          expect(h.state.work, hasLength(2));
          expect(children(h), contains(refOf('ses_new')));
          if (keepRunning) expect(children(h), contains(refOf('ses_old')));
          await h.send([
            interactionFrame('form.created', formData(session: 'ses_new')),
          ]);
          expect(
            h.state.interactions.single.owner,
            SessionOwner(refOf('ses_new'), origin: h.ref),
          );
        },
      );
    }

    test('a failed child listing never degrades a readable parent', () async {
      final h = Harness('ses_a', observeChildren: true);
      h.reads.childrenStatus = 500;
      h.owner.watch(h.ref);
      await h.connect(1);
      expect(h.connection.released, [1]);
      expect(h.state.execution!.kind.known, ExecutionKind.idle);
      expect(
        h.reads.paths.map((path) => Uri.parse(path).path),
        contains('api/session/ses_a/message'),
      );
      expect(
        h.updates.whereType<OpenCodeConnectionUpdated>().map((u) => u.kind),
        isNot(contains(ConnectionKind.degraded)),
      );
    });

    test('offline child deletions free the follow budget', () async {
      final h = Harness('ses_a', observeChildren: true, maxChildren: 2);
      h.reads.children = ['ses_old', 'ses_done'];
      h.reads.childOutcomes.addAll({
        'ses_old': 'succeeded',
        'ses_done': 'succeeded',
      });
      h.owner.watch(h.ref);
      await h.connect(1);
      expect(h.state.work, hasLength(2));
      h.connection.drop();
      await h.settle();
      h.reads.children = [];
      h.reads.missingChildRecords.addAll(['ses_old', 'ses_done']);
      await h.connect(2);
      expect(h.state.work, isEmpty);

      h.connection.drop();
      await h.settle();
      h.reads.paths.clear();
      h.reads.children = ['ses_new'];
      h.reads.active = const {
        'data': {'ses_new': running},
      };
      await h.connect(3);
      expect(children(h), [refOf('ses_new')]);
      expect(
        h.reads.paths.map((path) => Uri.parse(path).path),
        isNot(contains('api/session/ses_old')),
      );
      await h.send([
        interactionFrame('form.created', formData(session: 'ses_new')),
      ]);
      expect(
        h.state.interactions.single.owner,
        SessionOwner(refOf('ses_new'), origin: h.ref),
      );
    });

    test('a failed listing refreshes each followed child record', () async {
      final h = Harness('ses_a', observeChildren: true);
      h.reads.children = ['ses_done'];
      h.reads.childOutcomes['ses_done'] = 'succeeded';
      h.reads.childRecords['ses_done'] = childRecord(
        'ses_done',
        outcome: 'succeeded',
      );
      h.owner.watch(h.ref);
      await h.connect(1);
      expect(h.state.work.single.status.known, WorkStatus.completed);

      h.connection.drop();
      await h.settle();
      h.reads.childrenStatus = 500;
      await h.connect(2);
      expect(h.state.work.single.status.known, WorkStatus.completed);
      expect(h.state.work.single.title, 'Verified ses_done');
      expect(h.connection.released, [1, 2]);
      expect(
        h.updates.whereType<OpenCodeConnectionUpdated>().map((u) => u.kind),
        isNot(contains(ConnectionKind.degraded)),
      );
    });

    test(
      'an adoption during hydration survives the earlier snapshot',
      () async {
        final h = Harness('ses_a', observeChildren: true, maxChildren: 2);
        h.reads.children = ['ses_old'];
        h.reads.childRecords['ses_new'] = childRecord('ses_new');
        h.owner.watch(h.ref);
        await h.connect(1);
        // The transport releases frames only after its initial hydration gate.
        h.reads.paths.clear();
        final gate = h.reads.activeGate = Completer<void>();
        await h.send([repairFrame]);
        expect(h.reads.paths, contains('api/session/active'));
        h.reads.active = const {
          'data': {'ses_new': running},
        };
        await h.send([
          {
            'type': 'session.created',
            'data': {'sessionID': 'ses_new', 'parentID': 'ses_a'},
          },
        ]);
        h.reads.activeGate = null;
        gate.complete();
        await h.settle();
        await h.settle();
        expect(children(h), contains(refOf('ses_new')));
        await h.send([
          interactionFrame('form.created', formData(session: 'ses_new')),
        ]);
        expect(
          h.state.interactions.single.owner,
          SessionOwner(refOf('ses_new'), origin: h.ref),
        );
      },
    );

    test('a newer child request survives a missing record snapshot', () async {
      final h = Harness('ses_a', observeChildren: true);
      h.reads.children = ['ses_c'];
      h.owner.watch(h.ref);
      await h.connect(1);
      h.reads.children = [];
      h.reads.missingChildRecords.add('ses_c');
      final gate = h.reads.activeGate = Completer<void>();
      await h.send([repairFrame]);
      await h.send([
        interactionFrame('form.created', formData(session: 'ses_c')),
      ]);
      expect(h.state.interactions, hasLength(1));
      h.reads.activeGate = null;
      gate.complete();
      await h.settle();
      expect(h.state.interactions, hasLength(1));
      await h.send([
        interactionFrame('form.cancelled', {
          'sessionID': 'ses_c',
          'id': 'frm_a',
        }, id: 'evt_cancel'),
      ]);
      expect(h.state.interactions, isEmpty);
    });

    const deleted = {
      'id': 'evt_del',
      'type': 'session.deleted',
      'created': 1000,
      'data': {'sessionID': 'ses_c'},
      'durable': {'aggregateID': 'ses_c', 'seq': 1, 'version': 2},
    };

    test('a deleted running child leaves its live parent', () async {
      final h = Harness('ses_a', observeChildren: true);
      h.reads
        ..children = ['ses_c']
        ..active = const {
          'data': {'ses_c': running},
        };
      h.owner.watch(h.ref);
      await h.connect(1);
      expect(children(h), [refOf('ses_c')]);
      // No end frame precedes the deletion.
      h.reads
        ..children = const []
        ..active = const {'data': <String, Object?>{}};
      await h.send([deleted]);
      expect(h.state.connection.kind.known, ConnectionKind.live);
      expect(children(h), isEmpty);
      expect(h.state.work, isEmpty, reason: 'deleted rows are not history');
    });

    test('a child deleted mid-hydration is not left running', () async {
      final h = Harness('ses_a', observeChildren: true);
      await h.connect(1);
      // Watched once live, so its frames arrive while it hydrates.
      h.reads
        ..children = ['ses_c']
        ..active = const {
          'data': {'ses_c': running},
        }
        ..activeGate = Completer();
      h.owner.watch(h.ref);
      await h.settle();
      // The listing followed the child and the active map, already read,
      // still shows it running when the server deletes it.
      h.reads
        ..children = const []
        ..active = const {'data': <String, Object?>{}};
      await h.send([deleted]);
      final gate = h.reads.activeGate!;
      h.reads.activeGate = null;
      gate.complete();
      await h.settle();
      expect(h.state.connection.kind.known, ConnectionKind.live);
      expect(children(h), isEmpty);
      expect(
        h.state.work,
        isEmpty,
        reason: 'an older snapshot cannot resurrect it',
      );
    });

    test('a child deleted during a repair is not left running', () async {
      final h = Harness('ses_a', observeChildren: true);
      h.owner.watch(h.ref);
      await h.connect(1);
      // A rejected frame starts a repair whose listing now reaches the child.
      h.reads
        ..children = ['ses_c']
        ..active = const {
          'data': {'ses_c': running},
        }
        ..activeGate = Completer();
      await h.send([
        {
          'id': 'evt_bad',
          'type': 'session.permissions',
          'data': {'sessionID': 'ses_a', 'permissions': 'not_a_list'},
        },
      ]);
      h.reads
        ..children = const []
        ..active = const {'data': <String, Object?>{}};
      await h.send([deleted]);
      final gate = h.reads.activeGate!;
      h.reads.activeGate = null;
      gate.complete();
      await h.settle();
      expect(h.state.connection.kind.known, ConnectionKind.live);
      expect(children(h), isEmpty);
      expect(
        h.state.work,
        isEmpty,
        reason: 'repair preserves the deletion barrier',
      );
    });

    test('a followed running child outlives a listing that omits it', () async {
      final h = Harness('ses_a', observeChildren: true);
      h.reads
        ..children = ['ses_c']
        ..active = const {
          'data': {'ses_c': running},
        };
      h.owner.watch(h.ref);
      await h.connect(1);
      expect(children(h), [refOf('ses_c')]);
      // Newer children push it past the listed page; it still runs.
      h.reads.children = const [];
      h.connection.drop();
      await h.settle();
      await h.connect(2);
      expect(children(h), [refOf('ses_c')]);
      // Still followed: its end reaches the parent.
      await h.send([executionFrame('succeeded', session: 'ses_c')]);
      expect(children(h), isEmpty);
      expect(h.state.work.single.child, refOf('ses_c'));
      expect(h.state.work.single.status.known, WorkStatus.completed);
    });

    test(
      'child question forms are surfaced and settled in the parent',
      () async {
        final h = Harness('ses_a', observeChildren: true);
        h.reads.children = ['ses_c'];
        h.owner.watch(h.ref);
        await h.connect(1);
        await h.send([
          interactionFrame('form.created', formData(session: 'ses_c')),
        ]);
        final request = h.state.interactions.single;
        expect(request.owner, SessionOwner(refOf('ses_c'), origin: h.ref));
        expect(request.requiresInput, isTrue);
        expect(request.autoApprovable, isFalse);
        await h.send([
          interactionFrame('form.cancelled', {
            'sessionID': 'ses_c',
            'id': 'frm_a',
          }, id: 'evt_cancel'),
        ]);
        expect(h.state.interactions, isEmpty);
      },
    );

    test(
      'routine child session creations and explicit refreshes do not exhaust error repair budget (#424)',
      () async {
        final h = Harness('ses_a', observeChildren: true);
        h.owner.watch(h.ref);
        await h.connect(1);
        for (var i = 0; i < 10; i++) {
          final childId = 'ses_child_$i';
          h.reads.children = [for (var j = 0; j <= i; j++) 'ses_child_$j'];
          h.reads.active = {
            'data': {for (var j = 0; j <= i; j++) 'ses_child_$j': running},
          };
          await h.send([
            {
              'type': 'session.created',
              'data': {'sessionID': childId, 'parentID': 'ses_a'},
            },
          ]);
        }
        for (var i = 0; i < 5; i++) {
          h.owner.refresh(h.ref);
          await h.settle();
        }
        expect(
          h.updates.whereType<OpenCodeConnectionUpdated>().map((u) => u.kind),
          isNot(contains(ConnectionKind.degraded)),
        );
        expect(children(h), hasLength(10));
      },
    );

    test(
      'repair budget recovers after 30s healthy cooldown even across periodic child refreshes and after clean settled turns (#424)',
      () async {
        final h = Harness('ses_a', observeChildren: true);
        h.owner.watch(h.ref);
        await h.connect(1);
        final bad = {
          'type': 'session.text.started',
          'data': {'sessionID': 'ses_a'},
        };
        // Five isolated malformed frames separated by 36s total, with child
        // refreshes every 12s in between, must still satisfy the 30s cooldown.
        for (var i = 0; i < 5; i++) {
          await h.send([bad]);
          for (var step = 0; step < 3; step++) {
            h.clock = h.clock.add(const Duration(seconds: 12));
            final cid = 'ses_tick_${i}_$step';
            h.reads.children = [...h.reads.children, cid];
            await h.send([
              {
                'type': 'session.created',
                'data': {'sessionID': cid, 'parentID': 'ses_a'},
              },
            ]);
          }
        }
        expect(
          h.updates.whereType<OpenCodeConnectionUpdated>().map((u) => u.kind),
          isNot(contains(ConnectionKind.degraded)),
        );
        // Two rapid repairs followed by a clean turn settle reset repairs to 0,
        // so two more rapid repairs still stay live.
        await h.send([bad]);
        await h.send([bad]);
        await h.send([executionFrame('succeeded', session: 'ses_a')]);
        await h.send([bad]);
        await h.send([bad]);
        expect(
          h.updates.whereType<OpenCodeConnectionUpdated>().map((u) => u.kind),
          isNot(contains(ConnectionKind.degraded)),
        );
        // Three rapid malformed frames without cooldown or clean turn still set aside.
        for (var i = 0; i < 4; i++) {
          await h.send([bad]);
        }
        final aside = h.updates.whereType<OpenCodeConnectionUpdated>().last;
        expect(aside.kind, ConnectionKind.degraded);
        expect(aside.failure, OpenCodeStreamFailure.hydrationExhausted);
      },
    );

    test(
      'bursts of valid no-op tool input deltas during hydration do not overflow maxHeldFrames, while malformed deltas still trigger repair',
      () async {
        final h = Harness('ses_a');
        await h.connect(1);
        h.reads.gate = Completer();
        h.owner.watch(h.ref);
        await h.settle();
        await h.send([
          for (var i = 0; i < 300; i++)
            {
              'type': 'session.tool.input.delta',
              'id': 'evt_d_$i',
              'created': 100 + i,
              'data': {
                'sessionID': 'ses_a',
                'assistantMessageID': 'msg_a',
                'id': 'call_1',
                'delta': 'chunk-$i',
              },
            },
        ]);
        h.reads.gate!.complete();
        h.reads.gate = null;
        await h.settle();
        expect(
          h.updates.whereType<OpenCodeConnectionUpdated>().map((u) => u.kind),
          isNot(contains(ConnectionKind.degraded)),
        );
        expect(h.state.connection.kind.known, ConnectionKind.live);

        // A malformed input.delta with a lone surrogate while hydrating is NOT
        // silently dropped: it replays after hydration and triggers a repair.
        final h2 = Harness('ses_b');
        await h2.connect(1);
        h2.reads.gate = Completer();
        h2.owner.watch(h2.ref);
        await h2.settle();
        final beforeReads = h2.reads.paths.length;
        await h2.send([
          {
            'type': 'session.tool.input.delta',
            'id': 'evt_bad_surrogate',
            'created': 500,
            'data': {
              'sessionID': 'ses_b',
              'assistantMessageID': 'msg_a',
              'id': 'call_1',
              'delta': 'bad${String.fromCharCode(0xd800)}',
            },
          },
        ]);
        h2.reads.gate!.complete();
        h2.reads.gate = null;
        await h2.settle();
        // Initial hydration (6 reads) + 1 repair re-hydration (6 reads) = 12.
        expect(h2.reads.paths.length - beforeReads, 11);
      },
    );
  });
}
