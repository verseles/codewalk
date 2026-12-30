import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:codewalk/platform/sessions/opencode_terminal_lane.dart';
import 'package:codewalk/platform/storage/payload_store.dart';
import 'package:codewalk/shared/sessions/session_terminal.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_net/codewalk_net.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:harness_opencode/harness_opencode.dart';

const _harness = HarnessRef(HostId('host-a'), HarnessInstanceId('native-a'));
const _session = SessionRef(
  HostId('host-a'),
  HarnessInstanceId('native-a'),
  'ses_0123456789abcdef',
);

final class _RecordedRequest {
  _RecordedRequest(this.method, this.uri, this.headers, this.body);
  final String method;
  final Uri uri;
  final Map<String, String> headers;
  final String body;
}

final class _FakeHttp implements EndpointHttpTransport {
  _FakeHttp(this.handler);

  final FutureOr<TransportResponse> Function(_RecordedRequest) handler;
  final requests = <_RecordedRequest>[];

  @override
  Uri endpoint = Uri.parse('http://127.0.0.1/');

  @override
  bool isClosed = false;

  @override
  Future<TransportResponse> send(
    TransportRequest request, {
    RequestCancellation? cancellation,
  }) async {
    final recorded = _RecordedRequest(
      request.method,
      Uri.parse(request.path),
      request.headers,
      request.body == null ? '' : utf8.decode(request.body!),
    );
    requests.add(recorded);
    return handler(recorded);
  }

  @override
  void close() => isClosed = true;
}

final class _FakeWebSocket implements EndpointWebSocket {
  final _incoming = StreamController<WebSocketMessage>();
  final sentText = <String>[];
  final sentBytes = <Uint8List>[];
  @override
  int? closeCode;
  String? closeReason;
  @override
  bool isClosed = false;

  @override
  Stream<WebSocketMessage> get messages => _incoming.stream;

  void emitText(String text) => _incoming.add(WebSocketText(text));

  void emitCursor(int cursor) {
    final jsonBytes = utf8.encode(jsonEncode({'cursor': cursor}));
    final frame = Uint8List(1 + jsonBytes.length);
    frame[0] = 0x00;
    frame.setRange(1, frame.length, jsonBytes);
    _incoming.add(WebSocketBinary(frame));
  }

  Future<void> serverClose({int? code, String? reason}) async {
    closeCode = code;
    closeReason = reason;
    isClosed = true;
    if (!_incoming.isClosed) await _incoming.close();
  }

  @override
  Future<void> sendText(String text) async => sentText.add(text);

  @override
  Future<void> sendBytes(List<int> bytes) async =>
      sentBytes.add(Uint8List.fromList(bytes));

  @override
  Future<void> close({int code = 1000, String reason = ''}) async {
    closeCode ??= code;
    closeReason ??= reason;
    isClosed = true;
    if (!_incoming.isClosed) await _incoming.close();
  }
}

final class _MemoryPayloadStore implements PayloadStore {
  final values = <String, String>{};
  @override
  Future<bool> contains(String key) async => values.containsKey(key);
  @override
  Future<String?> read(String key) async => values[key];
  @override
  Future<void> remove(String key) async => values.remove(key);
  @override
  Future<PayloadWriteResult> write(String key, String value) async {
    values[key] = value;
    return PayloadWriteResult.written;
  }
}

final class _FakeWsTransport implements EndpointWebSocketTransport {
  final connects = <Uri>[];
  final sockets = <_FakeWebSocket>[];
  FutureOr<EndpointWebSocket> Function(Uri uri)? onConnect;

  @override
  Uri endpoint = Uri.parse('http://127.0.0.1/');

  @override
  bool isClosed = false;

  @override
  Future<EndpointWebSocket> connect(
    String path, {
    Map<String, String> headers = const {},
    RequestCancellation? cancellation,
  }) async {
    final uri = Uri.parse(path);
    connects.add(uri);
    final custom = onConnect;
    if (custom != null) return custom(uri);
    final ws = _FakeWebSocket();
    sockets.add(ws);
    return ws;
  }

  @override
  void close() => isClosed = true;
}

TransportResponse _jsonResponse(Object? body, {int status = 200}) =>
    TransportResponse(
      statusCode: status,
      headers: const {
        'content-type': ['application/json'],
      },
      body: Stream.value(utf8.encode(jsonEncode(body))),
      cancel: () {},
    );

TransportResponse _emptyResponse(int status) => TransportResponse(
  statusCode: status,
  headers: const {},
  body: const Stream<List<int>>.empty(),
  cancel: () {},
);

void main() {
  test(
    'single-flight open creates once, persists CodeWalk-owned PTY ID, and restores across lanes without GET /api/pty list',
    () async {
      final store = _MemoryPayloadStore();
      var creates = 0;
      var tickets = 0;
      final createGate = Completer<void>();

      final http = _FakeHttp((req) async {
        if (req.method == 'POST' && req.uri.path == 'api/pty') {
          creates++;
          await createGate.future;
          return _jsonResponse({
            'data': {'id': 'pty-1', 'title': 'bash', 'status': 'running'},
          });
        }
        if (req.method == 'GET' && req.uri.path == 'api/pty/pty-1') {
          return _jsonResponse({
            'data': {'id': 'pty-1', 'title': 'bash', 'status': 'running'},
          });
        }
        if (req.method == 'POST' &&
            req.uri.path == 'api/pty/pty-1/connect-token') {
          expect(req.headers['x-opencode-ticket'], '1');
          tickets++;
          return _jsonResponse({
            'data': {'ticket': 'tok-$tickets', 'expires_in': 60},
          });
        }
        if (req.method == 'PUT' && req.uri.path == 'api/pty/pty-1') {
          return _jsonResponse({
            'data': {'id': 'pty-1', 'title': 'bash', 'status': 'running'},
          });
        }
        fail('Unexpected HTTP call: ${req.method} ${req.uri}');
      });
      final ws = _FakeWsTransport();

      final lane1 = OpenCodeTerminalLane(
        profileId: 'prof-1',
        client: OpenCodePtyClient(http, webSocket: ws),
        currentBinding: () => true,
        ptySupported: true,
        payloads: store,
      );
      var leaseActive = true;
      final port1 = lane1.portFor(
        directory: '/work/app',
        usable: () => leaseActive,
        supportsPty: () => true,
      );

      final f1 = port1.open(cols: 90, rows: 30);
      final f2 = port1.open(cols: 90, rows: 30);
      createGate.complete();
      final s1 = await f1;
      final s2 = await f2;
      expect(identical(s1, s2), isTrue);
      expect(creates, 1);
      expect(s1.id, 'pty-1');
      expect(s1.phase, SessionTerminalPhase.live);
      expect(ws.connects.single.queryParameters['ticket'], 'tok-1');
      expect(ws.connects.single.queryParameters.containsKey('cursor'), isFalse);

      await s1.detach();
      leaseActive = false;
      final nextLease = lane1.portFor(
        directory: '/work/app',
        usable: () => true,
        supportsPty: () => true,
      );
      expect(await nextLease.open(), same(s1));
      expect(ws.sockets.length, 2);
      await expectLater(
        port1.closeTerminal(),
        throwsA(isA<SessionTerminalException>()),
      );
      expect(s1.phase, SessionTerminalPhase.live);

      // Slot close detaches socket without DELETE.
      lane1.close();
      expect(ws.sockets.every((socket) => socket.isClosed), isTrue);
      expect(s1.phase, SessionTerminalPhase.stale);
      expect(http.requests.where((r) => r.method == 'DELETE'), isEmpty);

      // A new lane restores the CodeWalk-owned PTY ID with cursor=0 replay.
      final lane2 = OpenCodeTerminalLane(
        profileId: 'prof-1',
        client: OpenCodePtyClient(http, webSocket: ws),
        currentBinding: () => true,
        ptySupported: true,
        payloads: store,
      );
      final port2 = lane2.portFor(
        directory: '/work/app',
        usable: () => true,
        supportsPty: () => true,
      );
      final restored = await port2.open();
      expect(restored.id, 'pty-1');
      expect(creates, 1);
      expect(ws.connects.last.queryParameters['cursor'], '0');
      // Never listed arbitrary server PTYs.
      expect(
        http.requests.where(
          (r) => r.method == 'GET' && r.uri.path == 'api/pty',
        ),
        isEmpty,
      );
      lane2.close();
    },
  );

  test('slot shutdown rejects an attach still waiting for a socket', () async {
    final dialed = Completer<void>();
    final socket = Completer<EndpointWebSocket>();
    final ws = _FakeWsTransport()
      ..onConnect = (_) {
        dialed.complete();
        return socket.future;
      };
    final http = _FakeHttp((req) {
      if (req.method == 'POST' && req.uri.path.endsWith('/connect-token')) {
        return _jsonResponse({
          'data': {'ticket': 'tok-web', 'expires_in': 60},
        });
      }
      if (req.method == 'POST' && req.uri.path == 'api/pty') {
        return _jsonResponse({
          'data': {'id': 'pty-1', 'title': 'bash', 'status': 'running'},
        });
      }
      fail('Unexpected HTTP call: ${req.method} ${req.uri}');
    });
    final lane = OpenCodeTerminalLane(
      profileId: 'prof-1',
      client: OpenCodePtyClient(http, webSocket: ws),
      currentBinding: () => true,
      ptySupported: true,
    );
    final port = lane.portFor(
      directory: '/work/app',
      usable: () => true,
      supportsPty: () => true,
    );
    final opening = expectLater(
      port.open(),
      throwsA(
        isA<SessionTerminalException>().having(
          (error) => error.failure,
          'failure',
          SessionTerminalFailure.stale,
        ),
      ),
    );
    await dialed.future;
    lane.close();
    final late = _FakeWebSocket();
    late.messages.listen((_) {});
    socket.complete(late);
    await opening;
    expect(late.isClosed, isTrue);
  });

  test(
    'detach keeps PTY alive, reconnect resumes UTF-16 cursor, and 4404 clears ownership',
    () async {
      final store = _MemoryPayloadStore();
      var tickets = 0;
      var deletes = 0;
      final http = _FakeHttp((req) {
        if (req.method == 'POST' && req.uri.path == 'api/pty') {
          return _jsonResponse({
            'data': {'id': 'pty-2', 'title': 'bash', 'status': 'running'},
          });
        }
        if (req.method == 'POST' &&
            req.uri.path == 'api/pty/pty-2/connect-token') {
          tickets++;
          return _jsonResponse({
            'data': {'ticket': 'tok-$tickets', 'expires_in': 60},
          });
        }
        if (req.method == 'PUT' && req.uri.path == 'api/pty/pty-2') {
          return _jsonResponse({
            'data': {'id': 'pty-2', 'title': 'bash', 'status': 'running'},
          });
        }
        if (req.method == 'DELETE' && req.uri.path == 'api/pty/pty-2') {
          deletes++;
          return _emptyResponse(204);
        }
        fail('Unexpected HTTP call: ${req.method} ${req.uri}');
      });
      final ws = _FakeWsTransport();
      final lane = OpenCodeTerminalLane(
        profileId: 'prof-1',
        client: OpenCodePtyClient(http, webSocket: ws),
        currentBinding: () => true,
        ptySupported: true,
        payloads: store,
        reconnectDelays: const [Duration(milliseconds: 10)],
      );
      final port = lane.portFor(
        directory: '/work/app',
        usable: () => true,
        supportsPty: () => true,
      );

      final session = await port.open();
      final outputs = <String>[];
      final sub = session.output.listen((o) => outputs.add(o.text));

      // Replay text does not advance cursor; 0x00 frame sets cursor=10;
      // live emoji '😀' adds 2 UTF-16 code units -> cursor=12.
      ws.sockets[0].emitText('old');
      ws.sockets[0].emitCursor(10);
      ws.sockets[0].emitText('😀');
      await Future<void>.delayed(Duration.zero);
      expect(outputs, ['old', '😀']);
      expect(session.cursor, 12);

      // Minimize (detach) does not DELETE; re-open reconnects with cursor=12.
      await session.detach();
      expect(deletes, 0);
      expect(session.phase, SessionTerminalPhase.idle);
      await port.open();
      expect(ws.connects.length, 2);
      expect(ws.connects.last.queryParameters['cursor'], '12');

      // Server location shutdown (1012) auto-reconnects preserving cursor=12.
      await ws.sockets[1].serverClose(code: 1012, reason: 'restart');
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(ws.connects.length, 3);
      expect(ws.connects.last.queryParameters['cursor'], '12');
      expect(session.phase, SessionTerminalPhase.live);

      // Server 4404 transitions to exited, clears storage, does not reconnect.
      await ws.sockets[2].serverClose(code: 4404, reason: 'exited');
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(session.phase, SessionTerminalPhase.exited);
      expect(ws.connects.length, 3);
      final endedHistory = <String>[];
      final endedSub = session.output.listen((o) => endedHistory.add(o.text));
      await Future<void>.delayed(Duration.zero);
      expect(endedHistory, isEmpty);
      await endedSub.cancel();
      expect(
        await store.read(terminalStorageKey('prof-1', '/work/app')),
        isNull,
      );

      // Closing an exited terminal needs no server mutation.
      await port.closeTerminal();
      expect(deletes, 0);

      await sub.cancel();
      lane.close();
    },
  );

  test(
    'close during create retains ownership if DELETE fails and can retry without storage',
    () async {
      final createStarted = Completer<void>();
      final createGate = Completer<void>();
      var deletedId = '';
      var deleteStatus = 503;
      final http = _FakeHttp((req) async {
        if (req.method == 'POST' && req.uri.path == 'api/pty') {
          createStarted.complete();
          await createGate.future;
          return _jsonResponse({
            'data': {'id': 'pty-race', 'title': 'bash', 'status': 'running'},
          });
        }
        if (req.method == 'DELETE' && req.uri.path == 'api/pty/pty-race') {
          deletedId = 'pty-race';
          return _emptyResponse(deleteStatus);
        }
        fail('Unexpected HTTP call: ${req.method} ${req.uri}');
      });
      final lane = OpenCodeTerminalLane(
        profileId: 'prof-1',
        client: OpenCodePtyClient(http, webSocket: _FakeWsTransport()),
        currentBinding: () => true,
        ptySupported: true,
      );
      final port = lane.portFor(
        directory: '/work/app',
        usable: () => true,
        supportsPty: () => true,
      );

      final opening = port.open();
      final expectation = expectLater(
        opening,
        throwsA(
          isA<SessionTerminalException>().having(
            (e) => e.failure,
            'failure',
            SessionTerminalFailure.cancelled,
          ),
        ),
      );
      await createStarted.future;
      final closing = expectLater(
        port.closeTerminal(),
        throwsA(isA<SessionTerminalException>()),
      );
      createGate.complete();
      await expectation;
      await closing;
      expect(deletedId, 'pty-race');
      deleteStatus = 204;
      deletedId = '';
      await port.closeTerminal();
      expect(deletedId, 'pty-race');
      lane.close();
    },
  );

  test(
    'an exiting socket preserves a replacement slot’s persisted PTY',
    () async {
      final store = _MemoryPayloadStore();
      final key = terminalStorageKey('prof-1', '/work/app');
      final http = _FakeHttp((req) {
        if (req.method == 'POST' && req.uri.path.endsWith('/connect-token')) {
          return _jsonResponse({
            'data': {'ticket': 'tok-web', 'expires_in': 60},
          });
        }
        if (req.uri.path == 'api/pty' || req.uri.path == 'api/pty/pty-old') {
          return _jsonResponse({
            'data': {'id': 'pty-old', 'title': 'bash', 'status': 'running'},
          });
        }
        fail('Unexpected HTTP call: ${req.method} ${req.uri}');
      });
      final ws = _FakeWsTransport();
      final lane = OpenCodeTerminalLane(
        profileId: 'prof-1',
        client: OpenCodePtyClient(http, webSocket: ws),
        currentBinding: () => true,
        ptySupported: true,
        payloads: store,
      );
      addTearDown(lane.close);
      final port = lane.portFor(
        directory: '/work/app',
        usable: () => true,
        supportsPty: () => true,
      );
      final session = await port.open();
      expect(await store.readJson(key), {'ptyId': 'pty-old'});

      await store.writeJson(key, {'ptyId': 'pty-new'});
      await ws.sockets.single.serverClose(code: 4404);
      await Future<void>.delayed(Duration.zero);

      expect(session.phase, SessionTerminalPhase.exited);
      expect(await store.readJson(key), {'ptyId': 'pty-new'});
    },
  );

  test(
    'OpenCodeSessionShellRunPort maps outcomes and sends message ID',
    () async {
      var status = 204;
      final http = _FakeHttp((req) {
        expect(req.method, 'POST');
        expect(req.uri.path, 'api/session/ses_0123456789abcdef/shell');
        final body = jsonDecode(req.body) as Map<String, Object?>;
        expect(body['command'], 'git status');
        expect(body['id'], 'msg_test_1');
        return _emptyResponse(status);
      });
      final port = OpenCodeSessionShellRunPort(
        client: OpenCodeSessionShellRunClient(
          http,
          harness: _harness,
          connectedVersion: '2.0.22',
        ),
        session: _session,
        usable: () => true,
        currentBinding: () => true,
        nextMessageId: () => 'msg_test_1',
      );

      expect(port.canRun, isTrue);
      expect(await port.run('git status'), SessionShellRunOutcome.accepted);
      status = 404;
      expect(await port.run('git status'), SessionShellRunOutcome.notFound);
      status = 503;
      expect(await port.run('git status'), SessionShellRunOutcome.unavailable);
    },
  );

  for (final slotClosed in [false, true]) {
    test(
      slotClosed
          ? 'slot shutdown during create sends no DELETE and writes no stored ID'
          : 'a directory keeps the created PTY when its initiating lease closes',
      () async {
        final store = _MemoryPayloadStore();
        final createStarted = Completer<void>();
        final createGate = Completer<void>();
        var leaseActive = true;
        var deletes = 0;
        final http = _FakeHttp((req) async {
          if (req.method == 'POST' && req.uri.path == 'api/pty') {
            createStarted.complete();
            await createGate.future;
            return _jsonResponse({
              'data': {
                'id': 'pty-slot-close',
                'title': 'bash',
                'status': 'running',
              },
            });
          }
          if (req.method == 'DELETE') {
            deletes++;
            return _emptyResponse(204);
          }
          fail('Unexpected HTTP call: ${req.method} ${req.uri}');
        });
        final lane = OpenCodeTerminalLane(
          profileId: 'prof-1',
          client: OpenCodePtyClient(http, webSocket: _FakeWsTransport()),
          currentBinding: () => true,
          ptySupported: true,
          payloads: store,
        );
        addTearDown(lane.close);
        final port = lane.portFor(
          directory: '/work/app',
          usable: () => leaseActive,
          supportsPty: () => true,
        );

        final opening = port.open();
        final expectation = expectLater(
          opening,
          throwsA(
            isA<SessionTerminalException>().having(
              (e) => e.failure,
              'failure',
              SessionTerminalFailure.stale,
            ),
          ),
        );
        await createStarted.future;
        leaseActive = false;
        if (slotClosed) lane.close();
        createGate.complete();
        await expectation;
        expect(deletes, 0);
        expect(
          await store.readJson(terminalStorageKey('prof-1', '/work/app')),
          slotClosed ? isNull : {'ptyId': 'pty-slot-close'},
        );
      },
    );
  }

  test(
    'closeTerminal retains stored PTY ID when DELETE fails and clears it once DELETE succeeds (F2)',
    () async {
      final store = _MemoryPayloadStore();
      var deleteStatus = 503;
      final http = _FakeHttp((req) {
        if (req.method == 'POST' && req.uri.path == 'api/pty') {
          return _jsonResponse({
            'data': {'id': 'pty-del', 'title': 'bash', 'status': 'running'},
          });
        }
        if (req.method == 'POST' &&
            req.uri.path == 'api/pty/pty-del/connect-token') {
          return _jsonResponse({
            'data': {'ticket': 'tok-1', 'expires_in': 60},
          });
        }
        if (req.method == 'PUT' && req.uri.path == 'api/pty/pty-del') {
          return _jsonResponse({
            'data': {'id': 'pty-del', 'title': 'bash', 'status': 'running'},
          });
        }
        if (req.method == 'DELETE' && req.uri.path == 'api/pty/pty-del') {
          return _emptyResponse(deleteStatus);
        }
        fail('Unexpected HTTP call: ${req.method} ${req.uri}');
      });
      final lane = OpenCodeTerminalLane(
        profileId: 'prof-1',
        client: OpenCodePtyClient(http, webSocket: _FakeWsTransport()),
        currentBinding: () => true,
        ptySupported: true,
        payloads: store,
      );
      final port = lane.portFor(
        directory: '/work/app',
        usable: () => true,
        supportsPty: () => true,
      );

      await port.open();
      await expectLater(
        port.closeTerminal(),
        throwsA(
          isA<SessionTerminalException>().having(
            (e) => e.failure,
            'failure',
            SessionTerminalFailure.unavailable,
          ),
        ),
      );
      expect(
        await store.read(terminalStorageKey('prof-1', '/work/app')),
        contains('pty-del'),
      );

      deleteStatus = 204;
      await port.closeTerminal();
      expect(
        await store.read(terminalStorageKey('prof-1', '/work/app')),
        isNull,
      );
      lane.close();
    },
  );

  test(
    'early replay before output.listen is buffered, and drop mid-replay avoids duplicate history (F4, F6)',
    () async {
      final http = _FakeHttp((req) {
        if (req.method == 'POST' && req.uri.path == 'api/pty') {
          return _jsonResponse({
            'data': {'id': 'pty-buf', 'title': 'bash', 'status': 'running'},
          });
        }
        if (req.method == 'POST' &&
            req.uri.path == 'api/pty/pty-buf/connect-token') {
          return _jsonResponse({
            'data': {'ticket': 'tok', 'expires_in': 60},
          });
        }
        if (req.method == 'PUT' && req.uri.path == 'api/pty/pty-buf') {
          return _jsonResponse({
            'data': {'id': 'pty-buf', 'title': 'bash', 'status': 'running'},
          });
        }
        fail('Unexpected HTTP call: ${req.method} ${req.uri}');
      });
      final ws = _FakeWsTransport();
      ws.onConnect = (uri) {
        final sock = _FakeWebSocket();
        ws.sockets.add(sock);
        if (ws.sockets.length == 1) {
          scheduleMicrotask(() {
            sock.emitText('fast-replay\n');
            sock.emitCursor(12);
          });
        }
        return sock;
      };
      final lane = OpenCodeTerminalLane(
        profileId: 'prof-1',
        client: OpenCodePtyClient(http, webSocket: ws),
        currentBinding: () => true,
        ptySupported: true,
        reconnectDelays: const [Duration(milliseconds: 10)],
      );
      final port = lane.portFor(
        directory: '/work/app',
        usable: () => true,
        supportsPty: () => true,
      );

      final session = await port.open();
      await Future<void>.delayed(Duration.zero);
      final outputs = <String>[];
      final sub = session.output.listen((o) => outputs.add(o.text));
      await Future<void>.delayed(Duration.zero);
      expect(outputs, ['fast-replay\n']);

      // Simulate reconnect that drops mid-replay (before 0x00), then completes cleanly.
      await ws.sockets[0].serverClose(code: 1012, reason: 'restart');
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(ws.sockets.length, 2);
      final largeReplay = 'x' * (700 * 1024);
      ws.sockets[1].emitText(largeReplay);
      await ws.sockets[1].serverClose(code: 1012, reason: 'mid-replay-drop');
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(ws.sockets.length, 3);
      expect(outputs, ['fast-replay\n']);
      ws.sockets[2].emitText(largeReplay);
      ws.sockets[2].emitText('rest');
      ws.sockets[2].emitCursor(12 + largeReplay.length + 4);
      await Future<void>.delayed(Duration.zero);
      expect(outputs, ['fast-replay\n', largeReplay, 'rest']);

      final restored = <String>[];
      final newViewSub = session.output.listen((o) => restored.add(o.text));
      ws.sockets[2].emitText('live');
      await Future<void>.delayed(Duration.zero);
      expect(restored, ['fast-replay\n', largeReplay, 'rest', 'live']);
      expect(outputs, restored);

      await newViewSub.cancel();
      await sub.cancel();
      lane.close();
    },
  );

  test(
    'only what a PTY found running repeats was seen before (#772)',
    () async {
      final store = _MemoryPayloadStore();
      await store.writeJson(terminalStorageKey('prof-1', '/work/app'), {
        'ptyId': 'pty-old',
      });
      final http = _FakeHttp(
        (req) => req.uri.path.endsWith('/connect-token')
            ? _jsonResponse({
                'data': {'ticket': 'tok', 'expires_in': 60},
              })
            : _jsonResponse({
                'data': {'id': 'pty-old', 'title': 'bash', 'status': 'running'},
              }),
      );
      final ws = _FakeWsTransport();
      final lane = OpenCodeTerminalLane(
        profileId: 'prof-1',
        client: OpenCodePtyClient(http, webSocket: ws),
        currentBinding: () => true,
        ptySupported: true,
        payloads: store,
      );
      addTearDown(lane.close);
      final port = lane.portFor(
        directory: '/work/app',
        usable: () => true,
        supportsPty: () => true,
      );
      final session = await port.open();
      final got = <(String, bool)>[];
      session.output.listen((o) => got.add((o.text, o.seen)));
      ws.sockets[0].emitText('old');
      ws.sockets[0].emitCursor(3);
      ws.sockets[0].emitText('live');
      await pumpEventQueue();

      await session.detach();
      await port.open();
      ws.sockets[1].emitText('missed');
      ws.sockets[1].emitCursor(13);
      await pumpEventQueue();
      expect(got, [('old', true), ('live', false), ('missed', false)]);
    },
  );

  test(
    'cold open replaces a stored PTY that vanishes during upgrade',
    () async {
      final store = _MemoryPayloadStore();
      await store.writeJson(terminalStorageKey('prof-1', '/work/app'), {
        'ptyId': 'pty-old',
      });
      var gets = 0;
      final http = _FakeHttp((req) {
        if (req.method == 'GET' && req.uri.path == 'api/pty/pty-old') {
          if (++gets > 1) return _emptyResponse(404);
          return _jsonResponse({
            'data': {'id': 'pty-old', 'title': 'bash', 'status': 'running'},
          });
        }
        if (req.method == 'POST' && req.uri.path.endsWith('/connect-token')) {
          return _jsonResponse({
            'data': {'ticket': 'tok-web', 'expires_in': 60},
          });
        }
        if (req.uri.path == 'api/pty' || req.uri.path == 'api/pty/pty-new') {
          return _jsonResponse({
            'data': {'id': 'pty-new', 'title': 'bash', 'status': 'running'},
          });
        }
        fail('Unexpected HTTP call: ${req.method} ${req.uri}');
      });
      final ws = _FakeWsTransport();
      ws.onConnect = (uri) {
        if (uri.path.contains('pty-old')) {
          throw const TransportException(TransportFailure.connection);
        }
        return _FakeWebSocket();
      };
      final lane = OpenCodeTerminalLane(
        profileId: 'prof-1',
        client: OpenCodePtyClient(http, webSocket: ws),
        currentBinding: () => true,
        ptySupported: true,
        payloads: store,
      );
      addTearDown(lane.close);
      final port = lane.portFor(
        directory: '/work/app',
        usable: () => true,
        supportsPty: () => true,
      );

      expect((await port.open()).id, 'pty-new');
      expect(gets, 2);
      expect(await store.readJson(terminalStorageKey('prof-1', '/work/app')), {
        'ptyId': 'pty-new',
      });
    },
  );

  test(
    'Web WS handshake failure probes GET /api/pty/:id -> 404 clears stored ID and open spawns a fresh PTY (F7)',
    () async {
      final store = _MemoryPayloadStore();
      var createCount = 0;
      var failWsForFirst = false;
      final http = _FakeHttp((req) {
        if (req.method == 'POST' && req.uri.path == 'api/pty') {
          createCount++;
          return _jsonResponse({
            'data': {
              'id': 'pty-web-$createCount',
              'title': 'bash',
              'status': 'running',
            },
          });
        }
        if (req.method == 'GET' && req.uri.path == 'api/pty/pty-web-1') {
          return _emptyResponse(404);
        }
        if (req.method == 'POST' && req.uri.path.endsWith('/connect-token')) {
          return _jsonResponse({
            'data': {'ticket': 'tok-web', 'expires_in': 60},
          });
        }
        if (req.method == 'PUT' && req.uri.path.startsWith('api/pty/')) {
          return _jsonResponse({
            'data': {
              'id': 'pty-web-$createCount',
              'title': 'bash',
              'status': 'running',
            },
          });
        }
        fail('Unexpected HTTP call: ${req.method} ${req.uri}');
      });
      final ws = _FakeWsTransport();
      ws.onConnect = (uri) async {
        if (failWsForFirst && uri.path.contains('pty-web-1')) {
          throw const TransportException(TransportFailure.connection);
        }
        final sock = _FakeWebSocket();
        ws.sockets.add(sock);
        return sock;
      };
      final lane = OpenCodeTerminalLane(
        profileId: 'prof-1',
        client: OpenCodePtyClient(http, webSocket: ws),
        currentBinding: () => true,
        ptySupported: true,
        payloads: store,
      );
      final port = lane.portFor(
        directory: '/work/app',
        usable: () => true,
        supportsPty: () => true,
      );

      final s1 = await port.open();
      expect(s1.id, 'pty-web-1');
      await s1.detach();

      failWsForFirst = true;
      final s2 = await port.open();
      expect(s2.id, 'pty-web-2');
      expect(s2.phase, SessionTerminalPhase.live);
      expect(
        await store.read(terminalStorageKey('prof-1', '/work/app')),
        contains('pty-web-2'),
      );
      lane.close();
    },
  );
}
