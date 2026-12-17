import 'dart:async';

import 'package:codewalk/platform/sessions/opencode_steer_background.dart';
import 'package:codewalk/shared/sessions/session_live_source.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_net/codewalk_net.dart';
import 'package:flutter_test/flutter_test.dart';

const _harness = HarnessRef(HostId('h'), HarnessInstanceId('inst'));
const _session = SessionRef(HostId('h'), HarnessInstanceId('inst'), 'ses_1');

final class _FakeTransport implements EndpointHttpTransport {
  _FakeTransport([this.status = 204]);
  final int status;
  final requests = <TransportRequest>[];
  @override
  Uri endpoint = Uri.parse('http://127.0.0.1:4096/');
  @override
  bool isClosed = false;
  @override
  Future<TransportResponse> send(
    TransportRequest request, {
    RequestCancellation? cancellation,
  }) async {
    requests.add(request);
    return TransportResponse(
      statusCode: status,
      headers: const {},
      body: const Stream.empty(),
      cancel: () {},
    );
  }

  @override
  void close() => isClosed = true;
}

int _seq = 0;
SessionState _state({
  ExecutionKind execution = ExecutionKind.running,
  List<TimelineItem> items = const [],
}) {
  final start = StreamPosition(id: 's', epoch: 'e', seq: BigInt.one);
  final boundary = SnapshotBoundary(
    owner: const SessionOwner(_session),
    hydrationGeneration: 'g1',
    readStart: start,
    readStartedAt: DateTime.utc(2026, 12, 17),
    authority: const OpenValue.known(SnapshotAuthority.authoritative),
  );
  return hydrate(
    beginHydration(SessionState(_session), generation: 'g1', readStart: start),
    SessionSnapshot(
      ref: _session,
      hydrationGeneration: 'g1',
      execution: SnapshotValue(
        value: ExecutionState(kind: OpenValue.known(execution)),
        boundary: boundary,
      ),
      timeline: SnapshotCollection(values: items, boundary: boundary),
    ),
  ).state;
}

ToolCall _shell({ItemStatus status = ItemStatus.streaming, bool? background}) =>
    ToolCall(
      meta: ItemMeta(
        id: ItemId('tool_${++_seq}'),
        generation: 'g1',
        status: OpenValue.known(status),
        source: SourceProvenance(
          harness: _harness,
          version: '2.0.22',
          nativeType: 'test',
        ),
      ),
      kind: const OpenValue.known(ToolKind.shell),
      rawName: 'bash',
      runFacts: background == null
          ? null
          : ToolRunFacts(background: background),
    );

SessionLiveView _view({SessionState? state}) => SessionLiveView(
  session: _session,
  phase: SessionLivePhase.live,
  state: state,
);

OpenCodeSteerBackground _lane(
  EndpointHttpTransport transport, {
  required SessionState? state,
  String version = '2.0.22',
  bool Function()? currentBinding,
}) => OpenCodeSteerBackground(
  transport: transport,
  harness: _harness,
  connectedVersion: version,
  view: (_) => _view(state: state),
  currentBinding: currentBinding ?? () => true,
);

void main() {
  test('a blocking shell sends one background POST', () async {
    final transport = _FakeTransport();
    final lane = _lane(transport, state: _state(items: [_shell()]));
    lane.afterSteer(_session);
    await pumpEventQueue();
    final sent = transport.requests.single;
    expect(sent.method, 'POST');
    expect(sent.path, 'api/session/ses_1/background');
    expect(sent.body, isNull);
    lane.close();
  });

  test('nothing is sent without a blocking shell or capability', () async {
    for (final (version, state, current) in [
      ('2.0.22', _state(items: [_shell(status: ItemStatus.completed)]), true),
      ('2.0.22', _state(items: [_shell(background: true)]), true),
      (
        '2.0.22',
        _state(execution: ExecutionKind.idle, items: [_shell()]),
        true,
      ),
      ('2.0.22', _state(items: [_shell()]), false),
      ('2.0.22', null, true),
      ('1.9.0', _state(items: [_shell()]), true),
    ]) {
      final transport = _FakeTransport();
      final lane = _lane(
        transport,
        state: state,
        version: version,
        currentBinding: () => current,
      );
      lane.afterSteer(_session);
      await pumpEventQueue();
      expect(transport.requests, isEmpty, reason: '$version $state $current');
      lane.close();
    }
  });

  test('a failed move is swallowed', () async {
    final transport = _FakeTransport(500);
    final lane = _lane(transport, state: _state(items: [_shell()]));
    lane.afterSteer(_session);
    await pumpEventQueue();
    expect(transport.requests, hasLength(1));
    lane.close();
  });
}
