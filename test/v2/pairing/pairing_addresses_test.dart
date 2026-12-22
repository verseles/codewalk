import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:codewalk/platform/endpoints/pairing_factory_connected.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter_test/flutter_test.dart';

/// Like the OpenCode server: `/api/info` wants the password, and a connect
/// link hands out the token once.
Future<HttpServer> _server(List<String> requests) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  addTearDown(() => server.close(force: true));
  server.listen((request) async {
    final authorization = request.headers.value('authorization');
    requests.add(request.uri.path);
    request.response.headers.contentType = ContentType.json;
    final token = base64.encode(utf8.encode('opencode:one-time-token'));
    if (request.uri.path.startsWith('/auth/connect/')) {
      request.response.write(jsonEncode({'token': 'one-time-token'}));
    } else if (authorization == 'Basic $token') {
      request.response.write(
        jsonEncode({
          'version': '2.6.7',
          'pid': 1,
          'urls': <String>[],
          'paths': {'tmp': '/tmp'},
        }),
      );
    } else {
      request.response.statusCode = 401;
      request.response.write(
        jsonEncode({'_tag': 'UnauthorizedError', 'message': 'Refused'}),
      );
    }
    await request.response.close();
  });
  return server;
}

Uri _at(HttpServer server) => Uri.parse('http://127.0.0.1:${server.port}/');

String _qr(List<Uri> addresses) => jsonEncode({
  'code': 'fake-test-code',
  'urls': [for (final address in addresses) '$address'],
});

/// Answers each address when the test says so, or right away with a status
/// given up front.
final class _Checks implements EndpointProber {
  _Checks([this.settled = const {}]);
  final Map<Uri, EndpointStatus> settled;
  final waiting = <Uri, Completer<EndpointAssessment>>{};
  final cancelled = <Uri>{};

  @override
  EndpointProbeTask start(
    Uri endpoint,
    String secret, {
    Duration? connectionTimeout,
    String? harnessKind,
  }) {
    final reply = waiting[endpoint] = Completer<EndpointAssessment>();
    if (settled[endpoint] case final status?) {
      reply.complete(EndpointAssessment(status, fromHarness: true));
    }
    return _Check(reply.future, () => cancelled.add(endpoint));
  }
}

final class _Check implements EndpointProbeTask {
  _Check(this.result, this._cancel);
  @override
  final Future<EndpointAssessment> result;
  final void Function() _cancel;
  @override
  void cancel() => _cancel();
}

void main() {
  const refused = EndpointStatus.authenticationRequired;

  test('one address is redeemed without checking it first', () async {
    final requests = <String>[];
    final server = await _server(requests);
    final pairing = createEndpointPairing(browser: false);
    final result = await pairing
        .redeem(pairing.parse(_qr([_at(server)]))!)
        .result;
    expect(result.status, PairingStatus.ready);
    expect(result.credential!.secret, 'one-time-token');
    expect(requests, ['/auth/connect/fake-test-code', '/api/info']);
  });

  test('the first address that answers takes the code', () async {
    final awayRequests = <String>[];
    final requests = <String>[];
    // An address of another network: it takes the connection, says nothing.
    final silent = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final sockets = <Socket>[];
    addTearDown(() async {
      for (final socket in sockets) {
        socket.destroy();
      }
      await silent.close();
    });
    silent.listen((socket) {
      sockets.add(socket);
      socket.listen(
        (bytes) => awayRequests.add(utf8.decode(bytes)),
        onError: (Object _) {},
      );
    });
    final server = await _server(requests);
    final pairing = createEndpointPairing(browser: false);
    final result = await pairing
        .redeem(
          pairing.parse(
            _qr([Uri.parse('http://127.0.0.1:${silent.port}/'), _at(server)]),
          )!,
        )
        .result;
    expect(result.status, PairingStatus.ready);
    expect(result.endpoint, _at(server));
    expect(result.credential!.secret, 'one-time-token');
    expect(
      requests.where((path) => path.startsWith('/auth/connect/')),
      hasLength(1),
    );
    expect(awayRequests.join(), isNot(contains('fake-test-code')));
  });

  test('a preferred address that is a little slower still wins', () async {
    final requests = <String>[];
    final otherRequests = <String>[];
    final preferred = await _server(requests);
    final other = await _server(otherRequests);
    final checks = _Checks({_at(other): refused});
    final pairing = createEndpointPairing(browser: false, reachProbe: checks);
    final task = pairing.redeem(
      pairing.parse(_qr([_at(preferred), _at(other)]))!,
    );
    await Future<void>.delayed(const Duration(milliseconds: 50));
    checks.waiting[_at(preferred)]!.complete(
      const EndpointAssessment(refused, fromHarness: true),
    );
    final result = await task.result;
    expect(result.endpoint, _at(preferred));
    expect(otherRequests, isEmpty);
  });

  test('the code is never sent where no OpenCode server answered', () async {
    final requests = <String>[];
    final something = await _server(requests);
    final gone = Uri.parse('http://127.0.0.1:1/');
    final pairing = createEndpointPairing(
      browser: false,
      reachProbe: _Checks({
        gone: EndpointStatus.unreachable,
        _at(something): EndpointStatus.unrecognized,
      }),
    );
    final result = await pairing
        .redeem(pairing.parse(_qr([gone, _at(something)]))!)
        .result;
    expect(result.status, PairingStatus.unreachable);
    expect(result.credential, isNull);
    // The answer that says something, and the link stays good for a retry.
    expect(result.assessment!.status, EndpointStatus.unrecognized);
    expect(requests, isEmpty);
  });

  test('another service that refuses the password gets no code', () async {
    for (final status in [401, 403]) {
      final strangerRequests = <String>[];
      final stranger = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => stranger.close(force: true));
      stranger.listen((request) {
        strangerRequests.add(request.uri.path);
        request.response.statusCode = status;
        request.response.close();
      });
      final requests = <String>[];
      final server = await _server(requests);
      final pairing = createEndpointPairing(browser: false);
      final result = await pairing
          .redeem(pairing.parse(_qr([_at(stranger), _at(server)]))!)
          .result;
      expect(result.status, PairingStatus.ready, reason: '$status');
      expect(result.endpoint, _at(server));
      expect(strangerRequests, ['/api/info']);
    }
  });

  test('cancelling while the addresses are checked sends nothing', () async {
    final requests = <String>[];
    final server = await _server(requests);
    final checks = _Checks();
    final other = Uri.parse('http://127.0.0.1:1/');
    final pairing = createEndpointPairing(browser: false, reachProbe: checks);
    final task = pairing.redeem(pairing.parse(_qr([_at(server), other]))!)
      ..cancel();
    expect(checks.cancelled, {_at(server), other});
    for (final reply in checks.waiting.values) {
      reply.complete(const EndpointAssessment(EndpointStatus.cancelled));
    }
    expect((await task.result).status, PairingStatus.cancelled);
    expect(requests, isEmpty);
  });

  test('a page checks only the addresses the browser lets it open', () async {
    final requests = <String>[];
    final server = await _server(requests);
    final blocked = Uri.parse('http://box.example.invalid/');
    final checks = _Checks({_at(server): refused});
    final pairing = createEndpointPairing(
      browser: true,
      blockedByBrowser: (endpoint) => endpoint == blocked,
      reachProbe: checks,
    );
    final result = await pairing
        .redeem(pairing.parse(_qr([blocked, _at(server)]))!)
        .result;
    expect(result.endpoint, _at(server));
    expect(checks.waiting.keys, [_at(server)]);
  });
}
