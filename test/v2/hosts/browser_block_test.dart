import 'dart:io';

import 'package:codewalk/platform/endpoints/pairing_factory_connected.dart';
import 'package:codewalk/platform/endpoints/probe_factory_connected.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // A secure page cannot reach plain HTTP that is not loopback or private;
  // the check stands in for that page here.
  bool blocked(Uri endpoint) => true;

  late HttpServer server;
  var hits = 0;
  final redeemHeaders = <String?>[];
  setUp(() async {
    hits = 0;
    redeemHeaders.clear();
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) {
      hits++;
      if (request.uri.path.contains('/auth/connect/')) {
        redeemHeaders.add(request.headers.value('x-codewalk-pairing'));
      }
      request.response.close();
    });
  });
  tearDown(() => server.close(force: true));

  Uri endpoint() => Uri.parse('http://127.0.0.1:${server.port}/');

  test('a blocked endpoint is never probed', () async {
    final task = createEndpointProber(
      blockedByBrowser: blocked,
    ).start(endpoint(), 'secret');
    expect((await task.result).status, EndpointStatus.unsupportedPlatform);
    expect(hits, 0);
  });

  test('a blocked pairing link keeps its code unspent', () async {
    final pairing = createEndpointPairing(blockedByBrowser: blocked);
    final candidate = pairing.parse('${endpoint()}auth/connect/code_1')!;
    final result = await pairing.redeem(candidate).result;
    expect(result.status, PairingStatus.unsupportedPlatform);
    expect(result.assessment?.status, EndpointStatus.unsupportedPlatform);
    final renewal = await pairing
        .renew(
          endpoint(),
          EndpointCredential(kind: EndpointAuthKind.paired, secret: 'token'),
        )
        .result;
    expect(renewal.status, PairingStatus.unsupportedPlatform);
    expect(hits, 0);
  });

  test(
    'a browser that cannot reach the server keeps the code unspent',
    () async {
      final pairing = createEndpointPairing(
        blockedByBrowser: (_) => false,
        reachProbe: _Reach(EndpointStatus.unreachable),
      );
      final candidate = pairing.parse('${endpoint()}auth/connect/code_2')!;
      final result = await pairing.redeem(candidate).result;
      expect(result.status, PairingStatus.unreachable);
      expect(result.assessment?.status, EndpointStatus.unreachable);
      expect(hits, 0);
    },
  );

  test('a server that answers the browser is paired as usual', () async {
    final pairing = createEndpointPairing(
      blockedByBrowser: (_) => false,
      reachProbe: _Reach(EndpointStatus.authenticationRequired),
    );
    final candidate = pairing.parse('${endpoint()}auth/connect/code_3')!;
    await pairing.redeem(candidate).result;
    expect(hits, greaterThan(0));
  });

  test('the real reach check proceeds when the server answers', () async {
    final pairing = createEndpointPairing(
      blockedByBrowser: (_) => false,
      reachProbe: createEndpointProber(),
    );
    final candidate = pairing.parse('${endpoint()}auth/connect/code_4')!;
    await pairing.redeem(candidate).result;
    // The check itself and then the redeem reached the server.
    expect(hits, greaterThan(1));
  });

  test(
    'a browser redeem needs a CORS preflight; a native one does not',
    () async {
      for (final browser in [true, false]) {
        final pairing = createEndpointPairing(
          browser: browser,
          blockedByBrowser: (_) => false,
          reachProbe: _Reach(EndpointStatus.authenticationRequired),
        );
        final candidate = pairing.parse('${endpoint()}auth/connect/code_6')!;
        await pairing.redeem(candidate).result;
      }
      expect(redeemHeaders, ['1', null]);
    },
  );

  test('the real reach check stops at a closed port', () async {
    final closed = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final port = closed.port;
    await closed.close(force: true);
    final pairing = createEndpointPairing(
      blockedByBrowser: (_) => false,
      reachProbe: createEndpointProber(),
    );
    final candidate = pairing.parse(
      'http://127.0.0.1:$port/auth/connect/code_5',
    )!;
    final result = await pairing.redeem(candidate).result;
    expect(result.status, PairingStatus.unreachable);
    expect(result.assessment?.status, EndpointStatus.unreachable);
  });
}

final class _Reach implements EndpointProber {
  _Reach(this.status);
  final EndpointStatus status;
  @override
  EndpointProbeTask start(
    Uri endpoint,
    String secret, {
    Duration? connectionTimeout,
    String? harnessKind,
  }) => _Settled(EndpointAssessment(status));
}

final class _Settled implements EndpointProbeTask {
  _Settled(this.assessment);
  final EndpointAssessment assessment;
  @override
  Future<EndpointAssessment> get result => Future.value(assessment);
  @override
  void cancel() {}
}
