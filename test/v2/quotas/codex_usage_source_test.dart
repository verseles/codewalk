import 'dart:convert';
import 'dart:io';

import 'package:codewalk/platform/quotas/provider_quota_factory.dart';
import 'package:codewalk/platform/quotas/provider_quota_readers.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_net/codewalk_net.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:harness_opencode/harness_opencode.dart';

import 'provider_quota_source_test.dart' show FakeTransport, json;

const _secret = 'codex-test-secret-do-not-print';
const _tokenSharing = {
  'id': 'c_openai',
  'integrationID': 'openai',
  'label': 'Sign in with ChatGPT',
  'active': true,
  'value': {
    'type': 'oauth',
    'methodID': 'chatgpt-token-sharing',
    'access': _secret,
    'refresh': 'refresh-not-read',
    'expires': 1,
    'metadata': {'clientID': 'client synthetic'},
  },
};

String _lines(List<Object?> events) => events.map(jsonEncode).join('\n');

final _usage = _lines([
  {
    'id': 1,
    'result': {
      'rateLimits': {
        'limitId': 'codex',
        'primary': {
          'usedPercent': 42,
          'windowDurationMins': 300,
          'resetsAt': 1900000000,
        },
        'secondary': {
          'usedPercent': 7.5,
          'windowDurationMins': 10080,
          'resetsAt': 1900500000,
        },
        'individualLimit': {
          'unit': 'usd',
          'used': '12.00',
          'limit': '20.00',
          'remainingPercent': 40,
          'resetsAt': 1900600000,
        },
        'credits': {'balance': '3.5', 'unlimited': false},
      },
      'rateLimitsByLimitId': null,
      'accountId': 'account-not-surfaced',
    },
  },
]);

final class _Server {
  _Server({this.output = '', this.exit = 0, this.createStatus = 200}) {
    transport = FakeTransport(Uri.parse('http://127.0.0.1:4096/'), (
      request,
      _,
    ) {
      requests.add('${request.method} ${request.path}');
      final path = request.path;
      if (path == 'api/credential') {
        return json({
          'data': [_tokenSharing],
        });
      }
      if (request.method == 'POST' && path == 'api/shell') {
        created = jsonDecode(utf8.decode(request.body!)) as Map;
        if (createStatus != 200) return json('', status: createStatus);
        return json({
          'location': {},
          'data': {'id': 'sh_1', 'status': 'running'},
        });
      }
      if (request.method == 'GET' && path == 'api/shell/sh_1') {
        polls++;
        return json({
          'data': {
            'id': 'sh_1',
            'status': polls < 2 ? 'running' : 'exited',
            'exit': exit,
          },
        });
      }
      if (path.startsWith('api/shell/sh_1/output')) {
        return json({
          'data': {
            'output': output,
            'cursor': output.length,
            'size': output.length,
            'truncated': false,
          },
        });
      }
      if (request.method == 'DELETE' && path == 'api/shell/sh_1') {
        removed = true;
        return json('', status: 204);
      }
      fail('unexpected ${request.method} $path');
    });
  }

  final String output;
  final int exit;
  final int createStatus;
  late final FakeTransport transport;
  final requests = <String>[];
  Map<Object?, Object?>? created;
  var polls = 0;
  var removed = false;

  Future<ProviderQuotaReport> read() async {
    final source = OpenCodeProviderQuotaSource(
      transport,
      now: () => DateTime.utc(2026, 12, 16, 12),
      providerTransport: (origin, _) => fail('no token leaves the server'),
    );
    final fetch = await source.read({QuotaProvider.chatGpt}).result;
    await pumpEventQueue();
    return fetch.reports.single;
  }
}

void main() {
  test(
    'token-sharing reads the labelled Codex CLI account on the server',
    () async {
      final server = _Server(output: _usage);
      final report = await server.read();
      expect(report.status, ProviderQuotaStatus.ok);
      expect(report.modelProviderIds, {'openai'});
      expect(report.accountSource, ProviderQuotaAccountSource.codexCli);
      expect(
        report.windows.map((w) => (w.kind, w.length, w.scope, w.usedPercent)),
        [
          (QuotaWindowKind.rolling, const Duration(hours: 5), null, 42),
          (QuotaWindowKind.weekly, null, null, 7.5),
          (QuotaWindowKind.balance, null, 'spend', 60),
          (QuotaWindowKind.balance, null, 'credits', null),
        ],
      );
      expect(report.windows[0].resetsAt, isNotNull);
      expect(report.windows[2].remaining, 8);
      expect(report.windows[2].limit, 20);
      expect(report.windows[2].currency, 'USD');
      expect(report.windows[3].remaining, 3.5);

      expect(server.created?['command'], OpenCodeCodexUsageClient.command);
      expect(server.created?['timeout'], 30000);
      expect('${server.created}', isNot(contains(_secret)));
      expect(server.removed, isTrue);
    },
  );

  test('Codex CLI failures stay honest and are cleaned up', () async {
    Future<ProviderQuotaReport> read({
      String output = '',
      int exit = 0,
      int createStatus = 200,
    }) async {
      final server = _Server(
        output: output,
        exit: exit,
        createStatus: createStatus,
      );
      final report = await server.read();
      if (createStatus == 200) expect(server.removed, isTrue);
      return report;
    }

    expect(
      (await read(output: 'codex: command not found', exit: 127)).status,
      ProviderQuotaStatus.unsupportedLogin,
    );
    expect(
      (await read(
        output: _lines([
          {
            'id': 1,
            'error': {
              'code': -32600,
              'message':
                  'codex account authentication required to read rate limits',
            },
          },
        ]),
      )).status,
      ProviderQuotaStatus.unsupportedLogin,
    );
    expect(
      (await read(
        output: _lines([
          {
            'id': 1,
            'error': {'code': -32603, 'message': 'backend unavailable'},
          },
        ]),
      )).status,
      ProviderQuotaStatus.providerError,
    );
    expect(
      (await read(output: 'odd')).status,
      ProviderQuotaStatus.unknownAnswer,
    );
    expect(
      (await read(output: _usage, exit: 1)).status,
      ProviderQuotaStatus.providerError,
    );
    expect(
      (await read(createStatus: 404)).status,
      ProviderQuotaStatus.unsupportedLogin,
    );
    expect(
      (await read(createStatus: 500)).status,
      ProviderQuotaStatus.providerError,
    );
  });

  test('odd Codex windows never throw nor read as no limits', () async {
    Future<ProviderQuotaReport> read(Map<String, Object?> limits) => _Server(
      output: _lines([
        {
          'id': 1,
          'result': {'rateLimits': limits},
        },
      ]),
    ).read();

    for (final minutes in <Object>[0, -5, 0.001, 1e300, 'odd']) {
      final odd = await read({
        'primary': {'usedPercent': 5, 'windowDurationMins': minutes},
      });
      expect(odd.status, ProviderQuotaStatus.unknownAnswer, reason: '$minutes');
      // A readable window beside it still shows.
      final mixed = await read({
        'primary': {'usedPercent': 5, 'windowDurationMins': minutes},
        'secondary': {'usedPercent': 30, 'windowDurationMins': 15},
      });
      expect(mixed.status, ProviderQuotaStatus.ok, reason: '$minutes');
      expect(mixed.windows.single.length, const Duration(minutes: 15));
    }
    final unstated = await read({
      'primary': {'usedPercent': 5, 'windowDurationMins': null},
    });
    expect(unstated.windows.single.length, isNull);
    // Nothing used or set yet: no limits, as a direct ChatGPT read says.
    final empty = await read({
      'primary': null,
      'secondary': null,
      'credits': {'balance': '0', 'unlimited': false},
    });
    expect(empty.status, ProviderQuotaStatus.ok);
    expect(empty.windows, isEmpty);
    expect((await read({})).status, ProviderQuotaStatus.unknownAnswer);
    expect(
      (await read({'primary': null, 'credits': 'odd'})).status,
      ProviderQuotaStatus.unknownAnswer,
    );
  });

  test(
    'the fixed command runs the exchange, and 127 names a missing CLI',
    () async {
      final dir = await Directory.systemTemp.createTemp('codex_command');
      addTearDown(() => dir.delete(recursive: true));
      final python = (await Process.run('sh', [
        '-c',
        'command -v python3',
      ])).stdout.toString().trim();
      await Link('${dir.path}/python3').create(python);
      Future<ProcessResult> run() => Process.run(
        '/bin/sh',
        ['-c', OpenCodeCodexUsageClient.command],
        environment: {'PATH': dir.path},
        includeParentEnvironment: false,
      );
      expect((await run()).exitCode, 127);
      // A stand-in that answers only while its input stays open.
      final codex = File('${dir.path}/codex');
      await codex.writeAsString('''
#!$python
import json, sys
for line in sys.stdin:
    message = json.loads(line)
    if message["method"] == "initialize":
        print("a log line", flush=True)
        print(json.dumps({"id": message["id"], "result": {}}), flush=True)
    elif message["method"] == "account/rateLimits/read":
        print(json.dumps({"method": "other", "params": {}}), flush=True)
        print(json.dumps({"id": message["id"], "result": {"rateLimits": {
            "primary": {"usedPercent": 9, "windowDurationMins": 300}}}}), flush=True)
''');
      await Process.run('chmod', ['+x', codex.path]);
      final answered = await run();
      expect(answered.exitCode, 0, reason: '${answered.stderr}');
      final read = readCodexUsage('${answered.stdout}', answered.exitCode);
      expect(read.windows.single.usedPercent, 9);
    },
    testOn: 'linux || mac-os',
  );

  test('a cancelled Codex read removes its run before returning', () async {
    var removed = false;
    final cancellation = RequestCancellation();
    final transport = FakeTransport(Uri.parse('http://127.0.0.1:4096/'), (
      request,
      _,
    ) {
      if (request.method == 'DELETE') {
        removed = true;
        return json('', status: 204);
      }
      cancellation.cancel();
      return json({
        'data': {'id': 'sh_3', 'status': 'running'},
      });
    });
    final client = OpenCodeCodexUsageClient(
      transport,
      poll: const Duration(seconds: 5),
    );
    await expectLater(
      client.run(cancellation: cancellation),
      throwsA(
        isA<OpenCodeFixedShellException>().having(
          (e) => e.failure,
          'failure',
          OpenCodeFixedShellFailure.cancelled,
        ),
      ),
    );
    expect(removed, isTrue);
  });
}
