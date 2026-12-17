import 'dart:async';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_net/codewalk_net.dart';
import 'package:harness_opencode/harness_opencode.dart';
import 'package:test/test.dart';

const _harness = HarnessRef(HostId('host'), HarnessInstanceId('instance'));
const _session = SessionRef(
  HostId('host'),
  HarnessInstanceId('instance'),
  'ses_x',
);

final class _Transport implements EndpointHttpTransport {
  _Transport(this.handle);
  final FutureOr<TransportResponse> Function(
    TransportRequest,
    RequestCancellation?,
  )
  handle;
  final requests = <TransportRequest>[];
  @override
  Uri endpoint = Uri.parse('http://127.0.0.1/proxy/');
  @override
  bool isClosed = false;
  @override
  Future<TransportResponse> send(
    TransportRequest request, {
    RequestCancellation? cancellation,
  }) async {
    requests.add(request);
    return handle(request, cancellation);
  }

  @override
  void close() => isClosed = true;
}

TransportResponse _response({int status = 204, Stream<List<int>>? body}) =>
    TransportResponse(
      statusCode: status,
      headers: const {},
      body: body ?? const Stream.empty(),
      cancel: () {},
    );

OpenCodeSessionBackgroundClient _client(
  EndpointHttpTransport transport, {
  String version = '2.0.22',
  Duration deadline = const Duration(seconds: 10),
}) => OpenCodeSessionBackgroundClient(
  transport,
  harness: _harness,
  connectedVersion: version,
  deadline: deadline,
);

int _toolSeq = 0;
StreamPosition _pos(int seq) =>
    StreamPosition(id: 's', epoch: 'e', seq: BigInt.from(seq));

ToolCall _tool({
  ToolKind kind = ToolKind.shell,
  ItemStatus status = ItemStatus.streaming,
  bool? background,
}) => ToolCall(
  meta: ItemMeta(
    id: ItemId('tool_${++_toolSeq}'),
    generation: 'g1',
    status: OpenValue.known(status),
    source: SourceProvenance(
      harness: _harness,
      version: '2.0.22',
      nativeType: 'test',
    ),
  ),
  kind: OpenValue.known(kind),
  rawName: kind == ToolKind.shell ? 'bash' : 'task',
  runFacts: background == null ? null : ToolRunFacts(background: background),
);

SessionState _state({
  ExecutionKind execution = ExecutionKind.running,
  List<TimelineItem> items = const [],
}) {
  final start = _pos(1);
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

void main() {
  test('POSTs the background route with no body and accepts 204', () async {
    final transport = _Transport((_, _) => _response());
    final moved = await _client(transport).move(session: _session);
    expect(moved, isTrue);
    final sent = transport.requests.single;
    expect(sent.method, 'POST');
    expect(sent.path, 'api/session/ses_x/background');
    expect(sent.body, isNull);
    expect(sent.headers, {'Accept': 'application/json'});
    expect(Uri.parse(sent.path).hasQuery, isFalse);
  });

  for (final status in [404, 500, 204]) {
    test('status $status maps only 204 to true without throwing', () async {
      final transport = _Transport((_, _) => _response(status: status));
      final moved = await _client(transport).move(session: _session);
      expect(moved, status == 204);
      expect(transport.requests, hasLength(1));
    });
  }

  test(
    'transport and unexpected errors return false without throwing',
    () async {
      for (final error in [
        const TransportException(TransportFailure.connection),
        StateError('unexpected'),
      ]) {
        final transport = _Transport((_, _) => throw error);
        expect(
          await _client(transport).move(session: _session),
          isFalse,
          reason: error.toString(),
        );
      }
    },
  );

  test('the deadline returns false and disposes a late response', () async {
    final pending = Completer<TransportResponse>();
    var cancelled = false;
    final transport = _Transport((_, _) => pending.future);
    final moved = await _client(
      transport,
      deadline: const Duration(milliseconds: 20),
    ).move(session: _session);
    expect(moved, isFalse);
    pending.complete(
      TransportResponse(
        statusCode: 200,
        headers: const {},
        body: const Stream.empty(),
        cancel: () => cancelled = true,
      ),
    );
    await pumpEventQueue();
    expect(cancelled, isTrue);
  });

  test('cancellation after send returns false', () async {
    final transport = _Transport((_, cancellation) {
      final pending = Completer<TransportResponse>();
      cancellation!.onCancel.listen((_) {
        if (!pending.isCompleted) {
          pending.completeError(
            const TransportException(TransportFailure.cancelled),
          );
        }
      });
      return pending.future;
    });
    final token = RequestCancellation();
    final moving = _client(
      transport,
      deadline: const Duration(seconds: 1),
    ).move(session: _session, cancellation: token);
    await pumpEventQueue();
    token.cancel();
    expect(await moving, isFalse);
  });

  test('an unsupported version or bad session sends no request', () async {
    for (final (version, session) in [
      ('1.9.0', _session),
      (
        '2.0.22',
        const SessionRef(
          HostId('host'),
          HarnessInstanceId('instance'),
          'invalid',
        ),
      ),
    ]) {
      final transport = _Transport((_, _) => _response());
      final moved = await _client(
        transport,
        version: version,
      ).move(session: session);
      expect(moved, isFalse);
      expect(transport.requests, isEmpty);
    }
  });

  test('openCodeWorkCapabilities is native on every supported v2 version', () {
    final supported = openCodeWorkCapabilities('2.0.20');
    expect(supported[WorkCapabilities.moveToBackground]?.isAvailable, isTrue);
    expect(
      supported[WorkCapabilities.moveToBackground]?.support.known,
      Support.native,
    );
    for (final version in ['1.9.0', null]) {
      final caps = openCodeWorkCapabilities(version);
      expect(caps[WorkCapabilities.moveToBackground]?.isAvailable, isFalse);
      expect(
        caps[WorkCapabilities.moveToBackground]?.reason,
        'unverifiedVersion',
      );
    }
  });

  test(
    'openCodeHasBlockingShell only counts running unbackgrounded shells',
    () {
      expect(openCodeHasBlockingShell(_state(items: [_tool()])), isTrue);
      expect(
        openCodeHasBlockingShell(_state(items: [_tool(background: false)])),
        isTrue,
      );
      expect(
        openCodeHasBlockingShell(_state(items: [_tool(background: true)])),
        isFalse,
      );
      expect(
        openCodeHasBlockingShell(
          _state(items: [_tool(status: ItemStatus.completed)]),
        ),
        isFalse,
      );
      expect(
        openCodeHasBlockingShell(
          _state(items: [_tool(kind: ToolKind.subagent)]),
        ),
        isFalse,
      );
      expect(
        openCodeHasBlockingShell(
          _state(execution: ExecutionKind.idle, items: [_tool()]),
        ),
        isFalse,
      );
    },
  );
}
