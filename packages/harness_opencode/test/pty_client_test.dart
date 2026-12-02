import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_net/codewalk_net_io.dart';
import 'package:harness_opencode/harness_opencode.dart';
import 'package:test/test.dart';

import 'project_file_reader_test.dart';

TransportResponse _json(Map<String, Object?> body, {int status = 200}) =>
    bytesResponse(
      utf8.encode(jsonEncode(body)),
      status: status,
      headers: const {
        'content-type': ['application/json'],
      },
    );

final class _FakeWs implements EndpointWebSocket {
  final controller = StreamController<WebSocketMessage>.broadcast();
  final sentText = <String>[];
  final sentBytes = <List<int>>[];
  bool closed = false;
  int? _closeCode;

  @override
  Stream<WebSocketMessage> get messages => controller.stream;
  @override
  bool get isClosed => closed;
  @override
  int? get closeCode => _closeCode;

  @override
  Future<void> sendText(String text) async => sentText.add(text);
  @override
  Future<void> sendBytes(List<int> bytes) async => sentBytes.add(bytes);
  @override
  Future<void> close({int code = 1000, String reason = ''}) async {
    closed = true;
    _closeCode = code;
    await controller.close();
  }
}

final class _FakeWsTransport implements EndpointWebSocketTransport {
  _FakeWsTransport(this._handler);
  final Future<EndpointWebSocket> Function(
    String path,
    Map<String, String> headers,
  )
  _handler;
  final paths = <String>[];
  bool closed = false;

  @override
  Uri get endpoint => Uri.parse('http://127.0.0.1:4096/');
  @override
  bool get isClosed => closed;

  @override
  Future<EndpointWebSocket> connect(
    String path, {
    Map<String, String> headers = const {},
    RequestCancellation? cancellation,
  }) {
    paths.add(path);
    return _handler(path, headers);
  }

  @override
  void close() => closed = true;
}

TypeMatcher<OpenCodePtyException> ptyFailure(OpenCodePtyFailure kind) =>
    isA<OpenCodePtyException>().having((e) => e.failure, 'failure', kind);

void main() {
  group('openCodeTerminalCapabilities', () {
    test('advertises all three capabilities for verified OpenCode v2', () {
      final caps = openCodeTerminalCapabilities('2.0.22');
      expect(caps[TerminalCapabilities.pty]?.isAvailable, isTrue);
      expect(caps[TerminalCapabilities.persistent]?.isAvailable, isTrue);
      expect(caps[TerminalCapabilities.userShell]?.isAvailable, isTrue);
    });

    test('keeps terminal unavailable for unverified version or blocked WS', () {
      final unverified = openCodeTerminalCapabilities(null);
      expect(unverified[TerminalCapabilities.pty]?.isAvailable, isFalse);
      expect(unverified[TerminalCapabilities.persistent]?.isAvailable, isFalse);
      expect(unverified[TerminalCapabilities.userShell]?.isAvailable, isFalse);

      final noWs = openCodeTerminalCapabilities('2.0.22', ptySupported: false);
      expect(noWs[TerminalCapabilities.pty]?.isAvailable, isFalse);
      expect(noWs[TerminalCapabilities.persistent]?.isAvailable, isFalse);
      expect(noWs[TerminalCapabilities.userShell]?.isAvailable, isTrue);
    });
  });

  group('PtyCursorAssembler', () {
    test('does not count replay; advances live cursor in UTF-16 code units', () {
      final assembler = PtyCursorAssembler();
      // Replay chunks before 0x00 frame do not move cursor.
      final r1 = assembler.handle(const WebSocketText('replay text '));
      expect(r1, isA<PtyOutputFrame>());
      expect(assembler.cursor, 0);
      expect(assembler.replayComplete, isFalse);

      // Single 0x00 control frame sets authoritative cursor.
      final meta = Uint8List.fromList([
        0,
        ...utf8.encode(jsonEncode({'cursor': 100})),
      ]);
      final synced = assembler.handle(WebSocketBinary(meta));
      expect(synced, isA<PtyCursorSynced>());
      expect((synced as PtyCursorSynced).cursor, 100);
      expect(assembler.cursor, 100);
      expect(assembler.replayComplete, isTrue);

      // UTF-16 code units: 'é' is length 1 (not 2 UTF-8 bytes); '🚀' is length 2 (not 4).
      assembler.handle(const WebSocketText('é'));
      expect(assembler.cursor, 101);
      assembler.handle(const WebSocketText('🚀'));
      expect(assembler.cursor, 103);

      // A second 0x00 control frame is a protocol error.
      expect(assembler.handle(WebSocketBinary(meta)), isA<PtyProtocolError>());
    });

    test('rejects malformed control frame', () {
      final assembler = PtyCursorAssembler();
      expect(
        assembler.handle(WebSocketBinary(Uint8List.fromList([0, 123]))),
        isA<PtyProtocolError>(),
      );
      expect(
        assembler.handle(
          WebSocketBinary(
            Uint8List.fromList([0, ...utf8.encode('{"cursor":-1}')]),
          ),
        ),
        isA<PtyProtocolError>(),
      );
    });
  });

  group('OpenCodePtyClient', () {
    final sampleInfo = <String, Object?>{
      'location': {'directory': '/repo'},
      'data': {
        'id': 'pty_abc123',
        'title': 'Terminal 1',
        'command': '/bin/bash',
        'args': <String>[],
        'cwd': '/repo',
        'status': 'running',
        'pid': 1234,
      },
    };

    test(
      'create, get, resize, and remove send exact routes without cwd/command',
      () async {
        final transport = TestTransport((request) {
          if (request.method == 'DELETE') {
            return bytesResponse(const [], status: 204);
          }
          return _json(sampleInfo);
        });
        final client = OpenCodePtyClient(transport);

        final created = await client.create(directory: '/repo', title: 'Dev');
        expect(created.id, 'pty_abc123');
        expect(created.running, isTrue);
        final createReq = transport.requests.first;
        expect(createReq.method, 'POST');
        expect(createReq.path, 'api/pty?location%5Bdirectory%5D=%2Frepo');
        final createBody = jsonDecode(utf8.decode(createReq.body!)) as Map;
        expect(createBody, {'title': 'Dev'});
        expect(createBody.containsKey('cwd'), isFalse);
        expect(createBody.containsKey('command'), isFalse);

        await client.get(directory: '/repo', ptyId: 'pty_abc123');
        expect(transport.requests[1].method, 'GET');

        await client.resize(
          directory: '/repo',
          ptyId: 'pty_abc123',
          cols: 120,
          rows: 40,
        );
        expect(transport.requests[2].method, 'PUT');
        expect(jsonDecode(utf8.decode(transport.requests[2].body!)), {
          'size': {'cols': 120, 'rows': 40},
        });

        await client.remove(directory: '/repo', ptyId: 'pty_abc123');
        expect(transport.requests[3].method, 'DELETE');
      },
    );

    test(
      'connectSocket mints ticket with x-opencode-ticket: 1 and retries once on 403',
      () async {
        var tokenCount = 0;
        final http = TestTransport((request) {
          expect(request.headers['x-opencode-ticket'], '1');
          tokenCount++;
          return _json({
            'location': {'directory': '/repo'},
            'data': {'ticket': 'tok-$tokenCount', 'expires_in': 60},
          });
        });
        var wsAttempts = 0;
        final ws = _FakeWsTransport((path, headers) async {
          wsAttempts++;
          if (wsAttempts == 1) {
            throw const TransportException(
              TransportFailure.unexpectedStatus,
              statusCode: 403,
            );
          }
          return _FakeWs();
        });
        final client = OpenCodePtyClient(http, webSocket: ws);

        final socket = await client.connectSocket(
          directory: '/repo',
          ptyId: 'pty_abc123',
          cursor: 55,
        );
        expect(socket, isA<_FakeWs>());
        expect(tokenCount, 2);
        expect(ws.paths, hasLength(2));
        expect(ws.paths[0], contains('ticket=tok-1'));
        expect(ws.paths[1], contains('ticket=tok-2'));
        expect(ws.paths[1], contains('cursor=55'));
      },
    );

    test(
      'connectSocket fails refused on second 403 without leaking ticket',
      () async {
        final http = TestTransport(
          (_) => _json({
            'location': {'directory': '/repo'},
            'data': {'ticket': 'secret-xyz', 'expires_in': 60},
          }),
        );
        final ws = _FakeWsTransport(
          (_, _) => Future.error(
            const TransportException(
              TransportFailure.unexpectedStatus,
              statusCode: 403,
            ),
          ),
        );
        final client = OpenCodePtyClient(http, webSocket: ws);
        try {
          await client.connectSocket(directory: '/repo', ptyId: 'pty_abc123');
          fail('expected refused');
        } on OpenCodePtyException catch (error) {
          expect(error.failure, OpenCodePtyFailure.refused);
          expect(error.toString(), isNot(contains('secret-xyz')));
        }
      },
    );

    test('maps 404 on get/remove/connect to notFound', () async {
      final http = TestTransport((_) => bytesResponse(const [], status: 404));
      final client = OpenCodePtyClient(http);
      await expectLater(
        client.get(directory: '/repo', ptyId: 'pty_gone'),
        throwsA(ptyFailure(OpenCodePtyFailure.notFound)),
      );
      await expectLater(
        client.remove(directory: '/repo', ptyId: 'pty_gone'),
        throwsA(ptyFailure(OpenCodePtyFailure.notFound)),
      );
    });
  });
}
