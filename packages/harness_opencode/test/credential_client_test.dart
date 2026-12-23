import 'dart:async';
import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_net/codewalk_net_io.dart';
import 'package:harness_opencode/harness_opencode.dart';
import 'package:test/test.dart';

const sentinel = 'SENTINELtokenDoNotPrint123';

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

Map<String, Object?> entry(
  String integration,
  Map<String, Object?> value, {
  bool active = true,
}) => {
  'id': 'cred_$integration',
  'integrationID': integration,
  'label': 'someone@example.com',
  'active': active,
  'value': value,
};

Future<ProviderLogins> read(
  List<Map<String, Object?>> data, {
  Set<QuotaProvider> wanted = const {...QuotaProvider.values},
}) {
  final transport = TestTransport((_) => response({'data': data}));
  return OpenCodeCredentialClient(transport).read(wanted);
}

void main() {
  test('reads the documented route once, accepting JSON', () async {
    final transport = TestTransport((request) {
      expect(request.method, 'GET');
      expect(request.path, 'api/credential');
      expect(request.headers['Accept'], 'application/json');
      return response({'data': <Object>[]});
    });
    final logins = await OpenCodeCredentialClient(
      transport,
    ).read({QuotaProvider.deepSeek});
    expect(transport.requests, hasLength(1));
    expect(logins.availability, ProviderLoginAvailability.available);
    expect(logins.skipped, {
      QuotaProvider.deepSeek: ProviderQuotaStatus.notConnected,
    });
  });

  test('asking for nothing sends nothing', () async {
    final transport = TestTransport((_) => fail('no request expected'));
    final logins = await OpenCodeCredentialClient(transport).read({});
    expect(transport.requests, isEmpty);
    expect(logins.logins, isEmpty);
  });

  test('maps each service and keeps only what the reader needs', () async {
    final expires = DateTime.utc(2030).millisecondsSinceEpoch;
    final logins = await read([
      entry('openai', {
        'type': 'oauth',
        'methodID': 'chatgpt-browser',
        'access': 'chatgpt$sentinel',
        'refresh': 'r',
        'expires': expires,
        'metadata': {'accountID': 'acc-1'},
      }),
      entry('github-copilot', {
        'type': 'oauth',
        'methodID': 'device',
        'access': 'gho_new',
        'refresh': 'gho_new',
        'expires': 0,
      }),
      entry('openrouter', {'type': 'key', 'key': 'sk-or-$sentinel'}),
      entry('deepseek', {'type': 'key', 'key': 'sk-ds'}),
      entry('anthropic', {
        'type': 'oauth',
        'methodID': 'oauth',
        'access': 'sk-ant-oat',
        'refresh': 'sk-ant-ort',
        'expires': expires,
      }),
      entry('opencode-go', {'type': 'key', 'key': 'sk-go'}),
      entry('opencode', {
        'type': 'oauth',
        'methodID': 'console',
        'access': 'console-token',
        'refresh': 'r',
        'expires': expires,
        'metadata': {'orgID': 'org_1', 'server': 'https://elsewhere.example'},
      }),
      entry('xai', {'type': 'key', 'key': 'unrelated'}),
    ]);
    final byProvider = {for (final l in logins.logins) l.provider: l};
    expect(
      byProvider.keys.toSet(),
      QuotaProvider.values.toSet()..remove(QuotaProvider.gemini),
    );
    final chat = byProvider[QuotaProvider.chatGpt]!;
    expect(chat.secret.reveal(), 'chatgpt$sentinel');
    expect(chat.accountId, 'acc-1');
    expect(chat.expiresAt, DateTime.utc(2030));
    expect(chat.modelProviderIds, {'openai'});
    expect(byProvider[QuotaProvider.githubCopilot]!.secret.reveal(), 'gho_new');
    expect(byProvider[QuotaProvider.githubCopilot]!.expiresAt, isNull);
    expect(byProvider[QuotaProvider.anthropic]!.secret.reveal(), 'sk-ant-oat');
    final go = byProvider[QuotaProvider.openCodeGo]!;
    expect(go.secret.reveal(), 'sk-go');
    expect(go.modelProviderIds, {'opencode-go'});
    final zen = byProvider[QuotaProvider.openCodeZen]!;
    expect(zen.secret.reveal(), 'console-token');
    expect(zen.accountId, 'org_1');
    expect(zen.modelProviderIds, {'opencode'});
    // Read through the Antigravity CLI, whatever is stored for Google.
    expect(logins.skipped.keys, [QuotaProvider.gemini]);
    expect('${logins.logins}', isNot(contains(sentinel)));
  });

  test('a Copilot login imported from v1 uses its GitHub token', () async {
    final logins = await read(
      [
        entry('github-copilot', {
          'type': 'oauth',
          'methodID': 'device',
          'access': 'tid=short-copilot-token',
          'refresh': 'gho_github',
          'expires': 1,
        }),
      ],
      wanted: {QuotaProvider.githubCopilot},
    );
    expect(logins.logins.single.secret.reveal(), 'gho_github');
  });

  test('unsupported kinds of login are named, never guessed', () async {
    final logins = await read([
      entry('openai', {
        'type': 'oauth',
        'methodID': 'chatgpt-token-sharing',
        'access': 'a',
        'refresh': 'r',
        'expires': 1,
      }),
      entry('github-copilot', {
        'type': 'oauth',
        'methodID': 'device',
        'access': 'a',
        'refresh': 'r',
        'expires': 0,
        'metadata': {'enterpriseUrl': 'ghe.example.com'},
      }),
      entry('anthropic', {'type': 'external', 'methodID': 'claude-agent'}),
      entry('openrouter', {
        'type': 'oauth',
        'methodID': 'x',
        'access': 'a',
        'refresh': 'r',
        'expires': 1,
      }),
      entry('deepseek', {'type': 'key', 'key': 'has space'}),
      entry('opencode-go', {
        'type': 'oauth',
        'methodID': 'x',
        'access': 'a',
        'refresh': 'r',
        'expires': 1,
      }),
      // A Zen API key, or a Console login without its organization, cannot
      // read the balance.
      entry('opencode', {'type': 'key', 'key': 'sk-zen'}),
      entry('opencode', {
        'type': 'oauth',
        'methodID': 'console',
        'access': 'a',
        'refresh': 'r',
        'expires': 1,
      }),
    ]);
    expect(logins.logins, isEmpty);
    expect(logins.onServer, {QuotaProvider.chatGpt});
    expect(logins.skipped, {
      for (final provider in QuotaProvider.values)
        if (provider != QuotaProvider.chatGpt)
          provider: provider == QuotaProvider.gemini
              ? ProviderQuotaStatus.notConnected
              : ProviderQuotaStatus.unsupportedLogin,
    });
  });

  test('two logins kept on the server are ambiguous too (#637)', () async {
    Map<String, Object?> sharing({bool active = true}) => entry('openai', {
      'type': 'oauth',
      'methodID': 'chatgpt-token-sharing',
      'access': 'a',
      'refresh': 'r',
      'expires': 1,
    }, active: active);
    final two = await read(
      [sharing(), sharing()],
      wanted: {QuotaProvider.chatGpt},
    );
    expect(two.onServer, isEmpty);
    expect(two.skipped, {
      QuotaProvider.chatGpt: ProviderQuotaStatus.ambiguousLogin,
    });
    final one = await read(
      [sharing(), sharing(active: false)],
      wanted: {QuotaProvider.chatGpt},
    );
    expect(one.onServer, {QuotaProvider.chatGpt});
  });

  test('only an active login counts; two active ones are ambiguous', () async {
    final logins = await read(
      [
        entry('openrouter', {'type': 'key', 'key': 'old'}, active: false),
        entry('deepseek', {'type': 'key', 'key': 'a'}),
        entry('deepseek', {'type': 'key', 'key': 'b'}),
      ],
      wanted: {QuotaProvider.openRouter, QuotaProvider.deepSeek},
    );
    expect(logins.logins, isEmpty);
    expect(logins.skipped, {
      QuotaProvider.openRouter: ProviderQuotaStatus.notConnected,
      QuotaProvider.deepSeek: ProviderQuotaStatus.ambiguousLogin,
    });
  });

  test('an unusable login beside a usable one is not ambiguous', () async {
    final logins = await read(
      [
        entry('anthropic', {'type': 'external', 'methodID': 'claude-agent'}),
        entry('anthropic', {
          'type': 'oauth',
          'methodID': 'oauth',
          'access': 'sk-ant',
          'refresh': 'r',
          'expires': 0,
        }),
      ],
      wanted: {QuotaProvider.anthropic},
    );
    expect(logins.logins.single.secret.reveal(), 'sk-ant');
  });

  test('every service maps back to its integration', () {
    expect(
      openCodeQuotaIntegrations.keys.toSet(),
      QuotaProvider.values.toSet(),
    );
  });

  test(
    'a service not asked for is dropped even when its entry is odd',
    () async {
      final logins = await read(
        [
          entry('openai', {'type': 'oauth'}),
          entry('deepseek', {'type': 'key', 'key': 'k'}),
        ],
        wanted: {QuotaProvider.deepSeek},
      );
      expect(logins.logins.single.provider, QuotaProvider.deepSeek);
    },
  );

  test('server failures become availabilities without secrets', () async {
    Future<ProviderLoginAvailability> status(TransportResponse r) async =>
        (await OpenCodeCredentialClient(
          TestTransport((_) => r),
        ).read({QuotaProvider.deepSeek})).availability;

    expect(
      await status(response('', status: 401)),
      ProviderLoginAvailability.unauthorized,
    );
    expect(
      await status(response('', status: 404)),
      ProviderLoginAvailability.notOffered,
    );
    expect(
      await status(response('<html></html>', type: 'text/html')),
      ProviderLoginAvailability.invalidAnswer,
    );
    expect(
      await status(response({'data': 'nope'})),
      ProviderLoginAvailability.invalidAnswer,
    );
    expect(
      await status(response('', status: 503)),
      ProviderLoginAvailability.unreachable,
    );
    expect(
      await status(
        response({
          'data': [
            for (var i = 0; i < 129; i++)
              entry('deepseek', {'type': 'key', 'key': 'k'}, active: false),
          ],
        }),
      ),
      ProviderLoginAvailability.invalidAnswer,
    );
  });

  test('a cancelled read throws instead of reporting a state', () async {
    final cancellation = RequestCancellation()..cancel();
    final client = OpenCodeCredentialClient(
      TestTransport((_) => response({'data': <Object>[]})),
    );
    await expectLater(
      client.read({QuotaProvider.deepSeek}, cancellation: cancellation),
      throwsA(isA<OpenCodeSessionReadException>()),
    );
  });

  group('detect', () {
    Future<(ProviderDetection, TestTransport)> detect(Object? body) async {
      final transport = TestTransport((request) {
        expect(request.method, 'GET');
        expect(request.path, 'api/integration');
        return response(body);
      });
      return (await OpenCodeCredentialClient(transport).detect(), transport);
    }

    Map<String, Object?> integration(String id, List<Object?> connections) => {
      'id': id,
      'name': id,
      'methods': const [],
      'connections': connections,
    };

    const stored = {
      'type': 'credential',
      'id': 'cred_1',
      'label': 'someone',
      'method': 'key',
    };

    test('counts stored logins only, without reading a secret', () async {
      final (detection, transport) = await detect({
        'location': {'directory': '/'},
        'data': [
          integration('deepseek', [stored]),
          integration('opencode-go', [stored]),
          integration('anthropic', [
            {'type': 'env', 'name': 'ANTHROPIC_API_KEY'},
          ]),
          integration('openai', const []),
          integration('xai', [stored]),
          // A kind of login its usage endpoint does not take.
          integration('openrouter', [
            {...stored, 'method': 'oauth'},
          ]),
        ],
      });
      expect(transport.requests, hasLength(1));
      expect(detection.availability, ProviderLoginAvailability.available);
      expect(detection.connected, {
        QuotaProvider.deepSeek,
        QuotaProvider.openCodeGo,
      });
    });

    test('an unexpected answer is an availability, never a guess', () async {
      final (detection, _) = await detect({'data': 'nope'});
      expect(detection.availability, ProviderLoginAvailability.invalidAnswer);
      expect(detection.connected, isEmpty);
      final (refused, _) = await detect({});
      expect(refused.connected, isEmpty);
    });

    test('a server without the route is not offered', () async {
      final transport = TestTransport((_) => response({}, status: 404));
      final detection = await OpenCodeCredentialClient(transport).detect();
      expect(detection.availability, ProviderLoginAvailability.notOffered);
    });

    group('OpenCode Go of an OpenCode account (#681)', () {
      const account = {
        'type': 'credential',
        'id': 'cred_2',
        'label': 'someone',
        'method': 'oauth',
      };
      Future<(ProviderDetection, List<String>)> ask(
        FutureOr<TransportResponse> Function() provider, {
        List<Object?>? data,
      }) async {
        final transport = TestTransport(
          (request) => request.path == 'api/integration'
              ? response({
                  'data':
                      data ??
                      [
                        integration('opencode', [account]),
                        integration('opencode-go', const []),
                        integration('deepseek', [stored]),
                      ],
                })
              : provider(),
        );
        final detection = await OpenCodeCredentialClient(
          transport,
          accountDeadline: const Duration(milliseconds: 50),
        ).detect();
        return (detection, [for (final r in transport.requests) r.path]);
      }

      TransportResponse bound(Object? to) => response({
        'location': {'directory': '/'},
        'data': {
          'id': 'opencode-go',
          'integrationID': ?to,
          'settings': {'apiKey': sentinel},
        },
      });
      const others = {QuotaProvider.openCodeZen, QuotaProvider.deepSeek};

      test('its models running on the account turn Go on', () async {
        final (detection, paths) = await ask(() => bound('opencode'));
        expect(paths, ['api/integration', 'api/provider/opencode-go']);
        expect(detection.connected, {...others, QuotaProvider.openCodeGo});
        expect(detection.undetermined, isEmpty);
      });

      test('a provider bound to its own key, or none, leaves Go off', () async {
        for (final answer in [
          bound('opencode-go'),
          bound(null),
          response({'_tag': 'ProviderNotFoundError'}, status: 404),
          response('<html>', type: 'text/html'),
        ]) {
          final (detection, _) = await ask(() => answer);
          expect(detection.availability, ProviderLoginAvailability.available);
          expect(detection.connected, others);
          expect(detection.undetermined, isEmpty);
        }
      });

      test(
        'a check that fails is undetermined and costs only itself',
        () async {
          for (final answer in <FutureOr<TransportResponse> Function()>[
            for (final status in [302, 401, 403, 429, 500, 503, 520])
              () => response('', status: status),
            () => response('not json'),
            () => response({'data': 'x'}),
            () => throw const TransportException(TransportFailure.connection),
            // Never answers.
            () => Completer<TransportResponse>().future,
          ]) {
            final (detection, _) = await ask(answer);
            expect(detection.availability, ProviderLoginAvailability.available);
            expect(detection.connected, others);
            expect(detection.undetermined, {QuotaProvider.openCodeGo});
          }
        },
      );

      test('nothing more is asked without an account, or with a Go '
          'key', () async {
        for (final data in [
          [
            integration('deepseek', [stored]),
            // An API key of the account is no sign-in.
            integration('opencode', [stored]),
          ],
          [
            integration('opencode', [account]),
            integration('opencode-go', [stored]),
          ],
        ]) {
          final (detection, paths) = await ask(
            () => fail('not to be asked'),
            data: data,
          );
          expect(paths, ['api/integration']);
          expect(detection.undetermined, isEmpty);
        }
      });
    });
  });
}
