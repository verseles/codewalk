import 'dart:async';
import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_net/codewalk_net_io.dart';
import 'package:harness_opencode/harness_opencode.dart';
import 'package:test/test.dart';

final class TestTransport implements EndpointHttpTransport {
  TestTransport(this.handle);
  final FutureOr<TransportResponse> Function(TransportRequest) handle;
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
    return handle(request);
  }

  @override
  void close() => isClosed = true;
}

TransportResponse response(
  Object? body, {
  int status = 200,
  String type = 'application/json',
}) => TransportResponse(
  statusCode: status,
  headers: {
    'content-type': [type],
  },
  body: Stream.value(utf8.encode(body is String ? body : jsonEncode(body))),
  cancel: () {},
);

/// Source-shaped (`schema/src/usage-limits.ts`, 2.6.7): no capture of a real
/// account exists.
Map<String, Object?> meter(Object? percent, Object? resetsAt) => {
  'percent': percent,
  'limited': false,
  'resetsAt': resetsAt,
};

Map<String, Object?> info(Object? go, {Object? budgets = const <Object>[]}) => {
  'location': {'directory': '/'},
  'data': {
    'workspace': {
      'id': 'wrk_private',
      'name': 'Private',
      'usageURL': 'https://opencode.ai/console/wrk_private',
    },
    'go': ?go,
    'budgets': budgets,
  },
};

final reset = DateTime.utc(2026, 12, 23, 15);

void main() {
  Future<OpenCodeGoUsage> read(FutureOr<TransportResponse> answer) =>
      OpenCodeUsageLimitsClient(TestTransport((_) => answer)).readGo();

  Future<ProviderQuotaStatus> status(TransportResponse answer) async {
    final usage = await read(answer);
    if (usage.status != ProviderQuotaStatus.ok) expect(usage.windows, isEmpty);
    return usage.status;
  }

  test('reads the three Go windows and nothing else of the answer', () async {
    final transport = TestTransport(
      (_) => response(
        info({
          'rolling': meter(12.5, reset.millisecondsSinceEpoch),
          'weekly': meter(100, reset.millisecondsSinceEpoch),
          'monthly': meter(0, reset.millisecondsSinceEpoch),
          // Budgets of a shape this version does not know are not its concern.
        }, budgets: 'garbled'),
      ),
    );
    final usage = await OpenCodeUsageLimitsClient(transport).readGo();
    expect(transport.requests.single.method, 'GET');
    expect(transport.requests.single.path, 'api/experimental/usage/limits');
    expect(usage.status, ProviderQuotaStatus.ok);
    expect(
      usage.windows.map((w) => (w.kind, w.length, w.usedPercent, w.resetsAt)),
      [
        (QuotaWindowKind.rolling, const Duration(hours: 5), 12.5, reset),
        (QuotaWindowKind.weekly, null, 100, reset),
        (QuotaWindowKind.monthly, null, 0, reset),
      ],
    );
  });

  test('many budgets beside Go do not lose its numbers', () async {
    final usage = await read(
      response(
        info({
          'rolling': meter(1, reset.millisecondsSinceEpoch),
        }, budgets: List.filled(600, {'name': 'm' * 1000})),
      ),
    );
    expect(usage.status, ProviderQuotaStatus.ok);
  });

  test('an account without Go, or a server without the route, has none '
      'connected', () async {
    for (final answer in [
      response({'location': <String, Object?>{}, 'data': null}),
      response(info(null)),
      response('', status: 404),
      response('<html>', type: 'text/html'),
    ]) {
      expect(await status(answer), ProviderQuotaStatus.notConnected);
    }
  });

  test('a garbled window is left out, and a garbled answer is no "not '
      'connected"', () async {
    final usage = await read(
      response(
        info({
          'rolling': meter('12', 1),
          'weekly': meter(-1, 1),
          'monthly': meter(30, 'soon'),
        }),
      ),
    );
    expect(usage.windows.map((w) => (w.kind, w.usedPercent, w.resetsAt)), [
      (QuotaWindowKind.monthly, 30, null),
    ]);
    for (final answer in [
      response(info({'rolling': 7})),
      response(info(const <String, Object?>{})),
      response(info('go')),
      response({'data': 'nope'}),
      response(<String, Object?>{}),
      response(const <Object>[]),
      response('not json'),
      response('', status: 302),
      response('', status: 501),
      response('', status: 520),
    ]) {
      expect(await status(answer), ProviderQuotaStatus.unknownAnswer);
    }
  });

  test('a reset may be an ISO date, only with its zone', () async {
    final usage = await read(
      response(
        info({
          'rolling': meter(1, '2026-12-23T15:00:00.000Z'),
          'weekly': meter(2, '2026-12-23T12:00:00-03:00'),
          'monthly': meter(3, '2026-12-23T15:00:00.000'),
        }),
      ),
    );
    expect(usage.windows.map((w) => w.resetsAt), [reset, reset, null]);
  });

  test('a failure is named', () async {
    for (final (code, expected) in [
      (401, ProviderQuotaStatus.accessDenied),
      (429, ProviderQuotaStatus.rateLimited),
      (500, ProviderQuotaStatus.providerError),
      (503, ProviderQuotaStatus.providerError),
    ]) {
      expect(await status(response('', status: code)), expected);
    }
    final slow = OpenCodeUsageLimitsClient(
      TestTransport((_) => Completer<TransportResponse>().future),
      deadline: const Duration(milliseconds: 20),
    );
    expect((await slow.readGo()).status, ProviderQuotaStatus.network);
    final broken = OpenCodeUsageLimitsClient(
      TestTransport(
        (_) => throw const TransportException(TransportFailure.connection),
      ),
    );
    expect((await broken.readGo()).status, ProviderQuotaStatus.network);
  });

  test(
    'a cancelled or closed read throws instead of telling a state',
    () async {
      Matcher failsAs(OpenCodeSessionReadFailure failure) => throwsA(
        isA<OpenCodeSessionReadException>().having(
          (e) => e.failure,
          'failure',
          failure,
        ),
      );
      final client = OpenCodeUsageLimitsClient(
        TestTransport((_) => Completer<TransportResponse>().future),
      );
      final cancellation = RequestCancellation();
      final cancelled = client.readGo(cancellation: cancellation);
      final closed = client.readGo();
      final both = [
        expectLater(cancelled, failsAs(OpenCodeSessionReadFailure.cancelled)),
        expectLater(closed, failsAs(OpenCodeSessionReadFailure.closed)),
      ];
      cancellation.cancel();
      await Future<void>.delayed(Duration.zero);
      client.dispose();
      await Future.wait(both);
      await expectLater(
        client.readGo(),
        failsAs(OpenCodeSessionReadFailure.closed),
      );
    },
  );
}
