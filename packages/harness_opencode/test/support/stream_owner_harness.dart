import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_net/codewalk_net.dart';
import 'package:harness_opencode/harness_opencode.dart';
import 'package:test/test.dart';

import '../execution_replay_test.dart' show refOf;
import '../history_test_data.dart';
import '../session_reader_test.dart' show TestTransport, response;
import 'fixture_replay.dart';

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

  /// What the goal plugin answers, and the answers held until completed.
  Object? goal = const {'output': null};
  int goalStatus = 200;
  Completer<void>? goalGate;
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
    final uri = Uri.parse(request.path);
    if (uri.pathSegments.contains('rpc')) {
      final (body, status) = (goal, goalStatus);
      await goalGate?.future;
      return response(body, status: status);
    }
    if (gate != null) await gate!.future;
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
    bool observeGoals = false,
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
      observeGoals: observeGoals,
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
