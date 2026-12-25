import 'dart:async';
import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_net/codewalk_net.dart';
import 'package:harness_opencode/harness_opencode.dart';
import 'package:test/test.dart';

const _harness = HarnessRef(HostId('host'), HarnessInstanceId('instance'));
const _session = SessionRef(
  HostId('host'),
  HarnessInstanceId('instance'),
  'ses_one',
);

final class _Transport implements EndpointHttpTransport {
  _Transport(this.handle);
  final FutureOr<(int, Object?)> Function(TransportRequest) handle;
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
    final (status, body) = await handle(request);
    return TransportResponse(
      statusCode: status,
      headers: const {
        'content-type': ['application/json'],
      },
      body: body == null
          ? const Stream.empty()
          : Stream.value(utf8.encode(jsonEncode(body))),
      cancel: () {},
    );
  }

  @override
  void close() => isClosed = true;
}

void main() {
  group('move', () {
    Future<(CommandReceipt, _Transport)> move(
      FutureOr<(int, Object?)> Function(TransportRequest) handle, {
      String directory = '/work/new',
    }) async {
      final transport = _Transport(handle);
      final attempt = await OpenCodeSessionLifecycleClient(
        transport,
        harness: _harness,
        connectedVersion: '2.6.7',
        deadline: const Duration(milliseconds: 200),
      ).move(session: _session, id: const CommandId('c'), directory: directory);
      return (attempt.receipt, transport);
    }

    test('asks for the folder after the current turn, once', () async {
      final (receipt, transport) = await move((_) => (204, null));
      final request = transport.requests.single;
      expect(request.method, 'POST');
      expect(request.path, 'api/session/ses_one/move');
      expect(jsonDecode(utf8.decode(request.body!)), {
        'directory': '/work/new',
        'delivery': 'queue',
      });
      expect(receipt.state.known, ReceiptState.accepted);
    });

    test('tells a refused folder from a gone conversation', () async {
      final (refused, _) = await move((_) => (400, const {}));
      expect(refused.state.known, ReceiptState.rejected);
      expect(refused.error?.rawType, 'InvalidRequestError');
      final (gone, _) = await move((_) => (404, const {}));
      expect(gone.state.known, ReceiptState.rejected);
      expect(gone.error?.rawType, 'SessionNotFoundError');
    });

    test('a lost answer is uncertain and never repeated', () async {
      final (receipt, transport) = await move(
        (_) => Completer<(int, Object?)>().future,
      );
      expect(receipt.state.known, ReceiptState.uncertain);
      expect(transport.requests, hasLength(1));
    });

    test('refuses a relative folder before any send', () async {
      final transport = _Transport((_) => (204, null));
      await expectLater(
        OpenCodeSessionLifecycleClient(
          transport,
          harness: _harness,
          connectedVersion: '2.6.7',
        ).move(session: _session, id: const CommandId('c'), directory: 'new'),
        throwsArgumentError,
      );
      expect(transport.requests, isEmpty);
    });
  });

  group('readiness', () {
    Future<OpenCodeMoveReadiness> read({
      List<String> active = const [],
      List<String> children = const [],
      List<Object?> inbox = const [],
      int inboxStatus = 200,
    }) async {
      final transport = _Transport((request) {
        final path = request.path;
        if (path == 'api/session/active') {
          return (
            200,
            {
              'data': {
                for (final id in active) id: {'type': 'running'},
              },
            },
          );
        }
        if (path.endsWith('/inbox')) return (inboxStatus, {'data': inbox});
        expect(path, startsWith('api/session?parentID=ses_one'));
        return (
          200,
          {
            'data': [
              for (final id in children)
                {
                  'id': id,
                  'parentID': 'ses_one',
                  'time': {'created': 1791087839951, 'updated': 1791087839951},
                },
            ],
          },
        );
      });
      final reader = OpenCodeSessionReader(transport, harness: _harness);
      addTearDown(reader.dispose);
      return readOpenCodeMoveReadiness(reader, _session);
    }

    test('is ready only when nothing runs and nothing waits', () async {
      expect(
        await read(active: ['ses_other'], children: ['ses_kid']),
        OpenCodeMoveReadiness.ready,
      );
    });

    test('its own turn or a sub-agent keeps it busy', () async {
      expect(await read(active: ['ses_one']), OpenCodeMoveReadiness.busy);
      expect(
        await read(active: ['ses_kid'], children: ['ses_kid']),
        OpenCodeMoveReadiness.busy,
      );
    });

    test('a waiting message and a waiting move are told apart', () async {
      const message = {'type': 'user'};
      const move = {'type': 'move'};
      expect(await read(inbox: [message]), OpenCodeMoveReadiness.queued);
      expect(
        await read(active: ['ses_one'], inbox: [message, move]),
        OpenCodeMoveReadiness.moving,
      );
    });

    test('a failed or malformed read proves nothing', () async {
      expect(await read(inboxStatus: 500), OpenCodeMoveReadiness.unknown);
      expect(await read(inbox: [1]), OpenCodeMoveReadiness.unknown);
    });
  });
}
