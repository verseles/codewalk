import 'dart:async';
import 'dart:convert';

import 'package:codewalk/platform/quotas/provider_quota_factory.dart';
import 'package:codewalk/platform/quotas/provider_quota_readers.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_net/codewalk_net.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:harness_opencode/harness_opencode.dart';

import 'provider_quota_source_test.dart' show FakeTransport, json, key;

/// What `agy usage --json` 1.5.32 wrote with the week used up (2026-12-17).
final _antigravity = jsonEncode({
  'status': 'SUCCESS',
  'num_turns': 0,
  'command': {
    'name': 'usage',
    'data': {
      'groups': [
        {
          'name': 'Gemini Models',
          'buckets': [
            {
              'id': 'gemini-weekly',
              'window': 'weekly',
              'remaining_fraction': 0,
              'reset_time': '2026-12-21T22:32:06Z',
            },
            {
              'id': 'gemini-5h',
              'window': '5h',
              'disabled': true,
              'remaining_fraction': 0.8072237968444824,
            },
          ],
        },
        {
          'name': 'Claude and GPT models',
          'buckets': [
            {'id': '3p-weekly', 'window': 'weekly', 'remaining_fraction': 1},
          ],
        },
      ],
    },
  },
});

/// A server whose shell knows some programs, by the first word of their
/// command: each answers its output and exit code, once [running] ended.
final class _Server {
  _Server(this.programs, {this.credentials, this.running}) {
    transport = FakeTransport(Uri.parse('http://127.0.0.1:4096/'), (
      request,
      _,
    ) async {
      final path = request.path;
      if (path == 'api/credential') {
        credentialReads++;
        return credentials ?? json({'data': <Object>[]});
      }
      if (request.method == 'POST' && path == 'api/shell') {
        final command =
            (jsonDecode(utf8.decode(request.body!)) as Map)['command']
                as String;
        commands.add(command);
        final id = 'sh_${commands.length}';
        await running;
        return json({
          'data': {'id': id, 'status': 'running'},
        });
      }
      final id = path.split('/')[2].split('?').first;
      final (output, exit) =
          programs[commands[int.parse(id.substring(3)) - 1]] ??
          ('command not found', 127);
      if (request.method == 'DELETE') {
        removed++;
        return json('', status: 204);
      }
      if (path.contains('/output')) {
        return json({
          'data': {
            'output': output,
            'cursor': output.length,
            'size': output.length,
            'truncated': false,
          },
        });
      }
      return json({
        'data': {'id': id, 'status': 'exited', 'exit': exit},
      });
    });
  }

  final Map<String, (String, int)> programs;
  final TransportResponse? credentials;
  final Future<void>? running;
  late final FakeTransport transport;
  final commands = <String>[];
  var credentialReads = 0;
  var removed = 0;

  Future<Map<QuotaProvider, ProviderQuotaReport>> read(
    Set<QuotaProvider> enabled, {
    bool browser = false,
  }) async {
    final fetch = await OpenCodeProviderQuotaSource(
      transport,
      browser: browser,
      now: () => DateTime.utc(2026, 12, 17),
      providerTransport: (_, _) => fail('no token leaves the server'),
    ).read(enabled).result;
    await pumpEventQueue();
    return {for (final report in fetch.reports) report.provider: report};
  }
}

void main() {
  const agy = OpenCodeAntigravityUsageClient.command;
  const claude = OpenCodeClaudeUsageClient.command;
  const codex = OpenCodeCodexUsageClient.command;

  test(
    'Gemini is asked through the server\'s Antigravity CLI (#566)',
    () async {
      for (final browser in [false, true]) {
        final server = _Server({agy: (_antigravity, 0)});
        final report = (await server.read({
          QuotaProvider.gemini,
        }, browser: browser))[QuotaProvider.gemini]!;
        expect(report.status, ProviderQuotaStatus.ok);
        expect(report.accountSource, ProviderQuotaAccountSource.antigravityCli);
        expect(report.modelProviderIds, {'google'});
        // Both groups, each named, without the window that does not apply
        // (ADR-066, 2026-12-21).
        final [gemini, shared] = report.windows;
        expect(gemini.kind, QuotaWindowKind.weekly);
        expect(gemini.scope, 'Gemini Models');
        expect(gemini.usedPercent, 100);
        expect(gemini.resetsAt, DateTime.utc(2026, 12, 21, 22, 32, 6));
        expect(shared.kind, QuotaWindowKind.weekly);
        expect(shared.scope, 'Claude and GPT models');
        expect(shared.usedPercent, 0);
        expect(server.commands, [agy]);
        expect(server.removed, 1);
        // It needs none of the stored logins.
        expect(server.credentialReads, 0);
      }
    },
  );

  test('the five-hour window shows while it applies', () {
    final read = readAntigravityUsage(
      _antigravity.replaceFirst('"disabled":true', '"disabled":false'),
      0,
    );
    final fiveHours = read.windows[1];
    expect(fiveHours.length, const Duration(hours: 5));
    expect(fiveHours.scope, 'Gemini Models');
    expect(fiveHours.usedPercent, closeTo(19.28, 0.01));
  });

  test('an Antigravity answer without numbers says why', () {
    ProviderQuotaStatus of(String output, int? exit) =>
        readAntigravityUsage(output, exit).status;
    const signIn =
        'Error: Please sign in to view account usage. Launch the CLI '
        'without arguments to sign in.';
    // Signed out, never an expired login.
    expect(of(signIn, 1), ProviderQuotaStatus.notConnected);
    // An API-key login has no usage and says the same in words.
    expect(
      of('$signIn\n$antigravityApiKeyMarker', 1),
      ProviderQuotaStatus.unsupportedLogin,
    );
    expect(
      OpenCodeAntigravityUsageClient.command,
      contains(antigravityApiKeyMarker),
    );
    expect(of('sh: agy: not found', 127), ProviderQuotaStatus.unsupportedLogin);
    expect(of('', 0), ProviderQuotaStatus.unknownAnswer);
    expect(of('{"command":{"data":{}}}', 0), ProviderQuotaStatus.unknownAnswer);
    expect(
      of(_antigravity.replaceAll('"window":', '"span":'), 0),
      ProviderQuotaStatus.unknownAnswer,
    );
    expect(
      of(_antigravity.replaceAll('"remaining_fraction":', '"left":'), 0),
      ProviderQuotaStatus.unknownAnswer,
    );
  });

  test('a browser reads ChatGPT and Anthropic on the server (#565)', () async {
    final server = _Server({
      codex: (
        jsonEncode({
          'id': 1,
          'result': {
            'rateLimits': {
              'primary': {'usedPercent': 42, 'windowDurationMins': 300},
            },
          },
        }),
        0,
      ),
      claude: (
        jsonEncode({
          'type': 'control_response',
          'response': {
            'subtype': 'success',
            'request_id': 'codewalk',
            'response': {
              'rate_limits_available': true,
              'rate_limits': {
                'limits': [
                  {'kind': 'weekly_all', 'group': 'weekly', 'percent': 10},
                ],
              },
            },
          },
        }),
        0,
      ),
    });
    final reports = await server.read({
      QuotaProvider.chatGpt,
      QuotaProvider.anthropic,
    }, browser: true);
    final chat = reports[QuotaProvider.chatGpt]!;
    final anthropic = reports[QuotaProvider.anthropic]!;
    expect(chat.windows.single.usedPercent, 42);
    expect(anthropic.windows.single.usedPercent, 10);
    // Each names the program, whose account may not be the connected one.
    expect(chat.accountSource, ProviderQuotaAccountSource.codexCli);
    expect(anthropic.accountSource, ProviderQuotaAccountSource.claudeCode);
    expect(anthropic.modelProviderIds, {'anthropic', 'claude-agent'});
    expect(server.credentialReads, 0);
    expect(server.removed, 2);
  });

  test('a slow program on the server delays no other service (#660)', () async {
    final running = Completer<void>();
    final server = _Server(
      {agy: (_antigravity, 0)},
      credentials: json({
        'data': [key('deepseek', 'sk-ds')],
      }),
      running: running.future,
    );
    final task = OpenCodeProviderQuotaSource(
      server.transport,
      browser: false,
      providerTransport: (origin, _) => FakeTransport(
        origin,
        (_, _) => json({
          'balance_infos': [
            {'currency': 'USD', 'total_balance': '3.50'},
          ],
        }),
      ),
    ).read({QuotaProvider.gemini, QuotaProvider.deepSeek});
    final told = <QuotaProvider>[];
    task.reports.listen((report) => told.add(report.provider));
    await pumpEventQueue();
    expect(server.commands, [agy]);
    expect(told, [QuotaProvider.deepSeek]);
    running.complete();
    expect((await task.result).reports, hasLength(2));
    await pumpEventQueue();
    expect(told, [QuotaProvider.deepSeek, QuotaProvider.gemini]);
  });

  test('a refused login list tells nothing and keeps its reports', () async {
    final server = _Server({
      agy: (_antigravity, 0),
    }, credentials: json('', status: 401));
    final task = OpenCodeProviderQuotaSource(
      server.transport,
      browser: false,
      providerTransport: (_, _) => fail('no service is asked'),
    ).read({QuotaProvider.gemini, QuotaProvider.deepSeek});
    final told = <ProviderQuotaReport>[];
    task.reports.listen(told.add);
    final fetch = await task.result;
    await pumpEventQueue();
    expect(fetch.availability, ProviderLoginAvailability.unauthorized);
    expect(fetch.reports.single.provider, QuotaProvider.gemini);
    expect(fetch.reports.single.status, ProviderQuotaStatus.ok);
    expect(told, isEmpty);
    expect(server.removed, 1);
  });

  test('a missing program is unavailable in a browser, unsupported in the '
      'app', () async {
    final services = {QuotaProvider.gemini, QuotaProvider.chatGpt};
    final inBrowser = await _Server({}).read(services, browser: true);
    expect(inBrowser.values.map((r) => r.status).toSet(), {
      ProviderQuotaStatus.unavailableInBrowser,
    });
    final inApp = await _Server({}).read({QuotaProvider.gemini});
    expect(
      inApp[QuotaProvider.gemini]!.status,
      ProviderQuotaStatus.unsupportedLogin,
    );
  });
}
