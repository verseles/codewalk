import 'dart:convert';

import 'package:codewalk/platform/quotas/provider_quota_factory.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:harness_opencode/harness_opencode.dart';

import 'provider_quota_source_test.dart' show FakeTransport, json;

/// A Claude Agent login, as OpenCode 2.5 stores it: no token at all.
const _claudeAgent = {
  'id': 'c_claude',
  'integrationID': 'claude-agent',
  'label': 'Claude Agent',
  'active': true,
  'value': {'type': 'external', 'methodID': 'claude-login'},
};

String _lines(List<Object?> events) => events.map(jsonEncode).join('\n');

/// What `/usage` prints in stream-json: an init line, then the report.
final _usage = _lines([
  {'type': 'system', 'subtype': 'init', 'cwd': '/srv/project'},
  {
    'type': 'assistant',
    'usage_report': {
      'rate_limits': {
        'limits': [
          {
            'kind': 'session',
            'group': 'session',
            'percent': 12,
            'resets_at': '2026-12-15T15:00:00+00:00',
          },
          {
            'kind': 'weekly_all',
            'group': 'weekly',
            'percent': 84,
            'resets_at': '2026-12-18T11:00:00.016871+00:00',
            'scope': null,
          },
          {
            'kind': 'weekly_scoped',
            'group': 'weekly',
            'percent': 97,
            'scope': {
              'model': {'display_name': 'Fable'},
            },
          },
        ],
      },
    },
  },
  {'type': 'result', 'subtype': 'success', 'is_error': false},
]);

/// One OpenCode server: the credential list, then the shell routes.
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
          'data': [_claudeAgent],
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
      now: () => DateTime.utc(2026, 12, 15, 12),
      providerTransport: (origin, _) => fail('no token leaves the server'),
    );
    final fetch = await source.read({QuotaProvider.anthropic}).result;
    // The run leaves the server once read.
    await pumpEventQueue();
    return fetch.reports.single;
  }
}

void main() {
  test('a Claude Agent login is read on the server (#616)', () async {
    final server = _Server(output: _usage);
    final report = await server.read();
    expect(report.status, ProviderQuotaStatus.ok);
    expect(report.modelProviderIds, {'claude-agent'});
    expect(
      report.windows.map((w) => (w.kind, w.length, w.scope, w.usedPercent)),
      [
        (QuotaWindowKind.rolling, const Duration(hours: 5), null, 12),
        (QuotaWindowKind.weekly, null, null, 84),
        (QuotaWindowKind.weekly, null, 'Fable', 97),
      ],
    );
    expect(
      report.windows[1].resetsAt,
      DateTime.utc(2026, 12, 18, 11, 0, 0, 16, 871),
    );
    // One fixed command, outside any session, never a token.
    expect(server.created?['command'], OpenCodeClaudeUsageClient.command);
    expect(server.created?.keys, containsAll(['command', 'timeout']));
    expect(server.removed, isTrue);
  });

  test('what the server reports instead of a usage (#616)', () async {
    Future<ProviderQuotaStatus> status({
      String output = '',
      int exit = 0,
      int createStatus = 200,
    }) async => (await _Server(
      output: output,
      exit: exit,
      createStatus: createStatus,
    ).read()).status;

    // Claude Code missing from the server's PATH.
    expect(
      await status(output: 'bash: claude: command not found', exit: 127),
      ProviderQuotaStatus.unsupportedLogin,
    );
    // Claude Code signed out.
    expect(
      await status(
        output: _lines([
          {'type': 'result', 'is_error': true, 'result': 'Not logged in'},
        ]),
        exit: 1,
      ),
      ProviderQuotaStatus.loginExpired,
    );
    // A login without plan limits, such as an API key's.
    expect(
      await status(
        output: _lines([
          {
            'type': 'assistant',
            'usage_report': {'session': {}},
          },
        ]),
      ),
      ProviderQuotaStatus.unsupportedLogin,
    );
    expect(await status(output: 'odd'), ProviderQuotaStatus.unknownAnswer);
    // A server without the shell route.
    expect(
      await status(createStatus: 404),
      ProviderQuotaStatus.unsupportedLogin,
    );
    expect(await status(createStatus: 500), ProviderQuotaStatus.providerError);
  });

  test('a run that never ends is stopped and removed (#616)', () async {
    var removed = false;
    final transport = FakeTransport(Uri.parse('http://127.0.0.1:4096/'), (
      request,
      _,
    ) {
      if (request.method == 'DELETE') {
        removed = true;
        return json('', status: 204);
      }
      return json({
        'data': {'id': 'sh_2', 'status': 'running'},
      });
    });
    final client = OpenCodeClaudeUsageClient(
      transport,
      deadline: const Duration(milliseconds: 200),
      poll: const Duration(milliseconds: 20),
    );
    await expectLater(
      client.run(),
      throwsA(
        isA<OpenCodeClaudeUsageException>().having(
          (e) => e.failure,
          'failure',
          OpenCodeClaudeUsageFailure.timedOut,
        ),
      ),
    );
    await pumpEventQueue();
    expect(removed, isTrue);
  });

  test(
    'Claude Agent turns the Anthropic service on by itself (#616)',
    () async {
      final client = OpenCodeCredentialClient(
        FakeTransport(Uri.parse('http://127.0.0.1:4096/'), (request, _) {
          expect(request.path, 'api/integration');
          return json({
            'data': [
              {
                'id': 'claude-agent',
                'connections': [
                  {
                    'type': 'credential',
                    'id': 'c',
                    'label': 'l',
                    'method': 'external',
                  },
                ],
              },
            ],
          });
        }),
      );
      final detection = await client.detect();
      expect(detection.connected, {QuotaProvider.anthropic});
    },
  );
}
