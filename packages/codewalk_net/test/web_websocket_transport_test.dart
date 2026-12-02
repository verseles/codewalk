@TestOn('browser')
library;

import 'dart:async';
import 'dart:convert';

import 'package:codewalk_net/codewalk_net_web.dart';
import 'package:stream_channel/stream_channel.dart';
import 'package:test/test.dart';

late StreamChannel<Object?> fixture;
late Uri server;

TypeMatcher<TransportException> failure(TransportFailure kind) =>
    isA<TransportException>().having((e) => e.failure, 'failure', kind);

void main() {
  setUpAll(() async {
    fixture = spawnHybridUri('support/browser_ws_fixture_server.dart');
    final ready = await fixture.stream.first as Map;
    server = Uri.parse('http://127.0.0.1:${ready['port']}/');
  });

  tearDownAll(() async {
    await fixture.sink.close();
  });

  test(
    'streams replay text, 0x00 binary cursor frame, and bidirectional echo',
    () async {
      final transport = WebEndpointWebSocketTransport(endpoint: server);
      addTearDown(transport.close);

      final socket = await transport.connect(
        'api/pty/pty_1/connect?location%5Bdirectory%5D=%2Frepo&ticket=secret-t1',
      );
      final received = <WebSocketMessage>[];
      final sub = socket.messages.listen(received.add);
      addTearDown(sub.cancel);

      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(received.length, greaterThanOrEqualTo(2));
      expect((received[0] as WebSocketText).text, 'replay:secret-t1');
      final meta = (received[1] as WebSocketBinary).bytes;
      expect(meta.first, 0);
      expect(jsonDecode(utf8.decode(meta.sublist(1))), {'cursor': 42});

      await socket.sendText('ls\n');
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(
        received.whereType<WebSocketText>().map((m) => m.text),
        contains('echo:ls\n'),
      );

      await socket.close();
      expect(socket.isClosed, isTrue);
    },
  );

  test('blocked mixed-content reach refuses before opening a socket', () async {
    final transport = WebEndpointWebSocketTransport(
      endpoint: Uri.parse('http://192.168.1.10:4096/'),
      page: Uri.parse('https://codewalk.verseles.com/'),
      localNetworkAccess: false,
    );
    addTearDown(transport.close);

    expect(transport.reach, BrowserReach.blocked);
    await expectLater(
      transport.connect('api/pty/pty_1/connect?ticket=secret-t2'),
      throwsA(failure(TransportFailure.invalidTarget)),
    );
  });

  test(
    'refused upgrade fails without leaking ticket in exception text',
    () async {
      final transport = WebEndpointWebSocketTransport(endpoint: server);
      addTearDown(transport.close);

      try {
        await transport.connect('refuse?ticket=super-secret-ticket');
        fail('expected refused handshake to throw');
      } on TransportException catch (error) {
        expect(error.failure, TransportFailure.connection);
        expect(error.toString(), isNot(contains('super-secret-ticket')));
        expect(error.toString(), isNot(contains('ticket=')));
      }
    },
  );

  test(
    'non-empty headers are rejected on browser WebSocket transport',
    () async {
      final transport = WebEndpointWebSocketTransport(endpoint: server);
      addTearDown(transport.close);

      await expectLater(
        transport.connect(
          'api/pty/pty_1/connect?ticket=t3',
          headers: const {'authorization': 'Basic abc'},
        ),
        throwsA(failure(TransportFailure.invalidTarget)),
      );
    },
  );
}
