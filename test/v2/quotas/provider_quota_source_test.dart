import 'dart:async';
import 'dart:convert';

import 'package:codewalk/platform/quotas/provider_quota_factory.dart';
import 'package:codewalk/shared/quotas/provider_quota_source.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_net/codewalk_net.dart';
import 'package:flutter_test/flutter_test.dart';

const sentinel = 'SENTINELsecretDoNotPrint';

TransportResponse json(
  Object? body, {
  int status = 200,
  Map<String, List<String>> headers = const {},
}) => TransportResponse(
  statusCode: status,
  headers: {
    'content-type': ['application/json'],
    ...headers,
  },
  body: Stream.value(utf8.encode(body is String ? body : jsonEncode(body))),
  cancel: () {},
);

final class FakeTransport implements EndpointHttpTransport {
  FakeTransport(this.endpoint, this.handle, {this.headers});
  @override
  final Uri endpoint;
  final EndpointHeaders? headers;
  final FutureOr<TransportResponse> Function(
    TransportRequest request,
    Map<String, String> sent,
  )
  handle;
  @override
  bool isClosed = false;
  @override
  Future<TransportResponse> send(
    TransportRequest request, {
    RequestCancellation? cancellation,
  }) async {
    final target = endpoint.resolve(request.path);
    final sent = {...?await headers?.call(target), ...request.headers};
    return handle(request, sent);
  }

  @override
  void close() => isClosed = true;
}

/// One server with [credentials] and services answering through [services],
/// keyed by host; every provider request is recorded.
final class Harness {
  Harness(
    this.credentials, {
    Map<
          String,
          FutureOr<TransportResponse> Function(
            TransportRequest,
            Map<String, String>,
          )
        >
        services =
        const {},
    bool browser = false,
    DateTime? now,
    FutureOr<TransportResponse> Function()? limits,
  }) {
    server = FakeTransport(Uri.parse('http://127.0.0.1:4096/'), (request, _) {
      // A server without the shell route, where a browser asks programs.
      if (browser && request.path == 'api/shell') return json('', status: 404);
      if (request.path == 'api/experimental/usage/limits') {
        limitReads++;
        return limits?.call() ?? json('', status: 404);
      }
      credentialReads++;
      expect(request.path, 'api/credential');
      return credentials is TransportResponse
          ? credentials as TransportResponse
          : json({'data': credentials});
    });
    source = OpenCodeProviderQuotaSource(
      server,
      browser: browser,
      now: () => now ?? DateTime.utc(2026, 11, 29, 12),
      providerTransport: (origin, headers) =>
          FakeTransport(origin, (request, sent) {
            calls.add((origin.resolve(request.path), sent));
            final answer = services[origin.host];
            if (answer == null) fail('unexpected ${origin.host}');
            return answer(request, sent);
          }, headers: headers),
    );
  }

  final Object credentials;
  late final FakeTransport server;
  late final OpenCodeProviderQuotaSource source;
  final calls = <(Uri, Map<String, String>)>[];
  var credentialReads = 0;
  var limitReads = 0;

  Future<ProviderQuotaFetch> read(Set<QuotaProvider> enabled) =>
      source.read(enabled).result;
}

Map<String, Object?> key(String integration, String value) => {
  'id': 'c_$integration',
  'integrationID': integration,
  'label': 'l',
  'active': true,
  'value': {'type': 'key', 'key': value},
};

Map<String, Object?> oauth(
  String integration,
  String method, {
  String access = 'access',
  String refresh = 'refresh',
  int expires = 0,
  Map<String, Object?>? metadata,
}) => {
  'id': 'c_$integration',
  'integrationID': integration,
  'label': 'l',
  'active': true,
  'value': {
    'type': 'oauth',
    'methodID': method,
    'access': access,
    'refresh': refresh,
    'expires': expires,
    'metadata': ?metadata,
  },
};

ProviderQuotaReport only(ProviderQuotaFetch fetch) => fetch.reports.single;

void main() {
  final future = DateTime.utc(2030).millisecondsSinceEpoch;

  test(
    'ChatGPT: bearer and account header, short and weekly windows',
    () async {
      final h = Harness(
        [
          oauth(
            'openai',
            'chatgpt-browser',
            access: 'chat$sentinel',
            expires: future,
            metadata: {'accountID': 'acc_1'},
          ),
        ],
        services: {
          'chatgpt.com': (request, sent) {
            expect(request.path, 'backend-api/wham/usage');
            expect(sent['authorization'], 'Bearer chat$sentinel');
            expect(sent['ChatGPT-Account-Id'], 'acc_1');
            return json({
              'rate_limit': {
                'primary_window': {
                  'used_percent': 42,
                  'limit_window_seconds': 18000,
                  'reset_at': 1900000000,
                },
                'secondary_window': {
                  'used_percent': 7.5,
                  'limit_window_seconds': 604800,
                  'reset_at': 1900500000,
                },
              },
              'credits': {
                'has_credits': false,
                'unlimited': false,
                'balance': '0',
              },
            });
          },
        },
      );
      final report = only(await h.read({QuotaProvider.chatGpt}));
      expect(report.status, ProviderQuotaStatus.ok);
      expect(report.modelProviderIds, {'openai'});
      final [short, week] = report.windows;
      expect(short.kind, QuotaWindowKind.rolling);
      expect(short.length, const Duration(hours: 5));
      expect(short.usedPercent, 42);
      expect(
        short.resetsAt,
        DateTime.fromMillisecondsSinceEpoch(1900000000000, isUtc: true),
      );
      expect(week.kind, QuotaWindowKind.weekly);
      expect(week.usedPercent, 7.5);
      expect('$report ${report.windows}', isNot(contains(sentinel)));
    },
  );

  test(
    'Copilot: GitHub token, monthly allowances, unlimited kept apart',
    () async {
      final h = Harness(
        [oauth('github-copilot', 'device', access: 'gho_x', refresh: 'gho_x')],
        services: {
          'api.github.com': (request, sent) {
            expect(request.path, 'copilot_internal/user');
            expect(sent['authorization'], 'Bearer gho_x');
            expect(sent['X-GitHub-Api-Version'], '2025-04-01');
            return json({
              'quota_reset_date': '2026-12-01',
              'quota_snapshots': {
                'premium_interactions': {
                  'entitlement': 300,
                  'remaining': 75,
                  'percent_remaining': 25.0,
                  'unlimited': false,
                },
                'chat': {'entitlement': 0, 'remaining': 0, 'unlimited': true},
                'completions': {'entitlement': 0, 'remaining': 0},
              },
            });
          },
        },
      );
      final report = only(await h.read({QuotaProvider.githubCopilot}));
      final [premium, chat] = report.windows;
      expect(premium.scope, 'premium');
      expect(premium.usedPercent, 75);
      expect(premium.remaining, 75);
      expect(premium.limit, 300);
      expect(premium.resetsAt, DateTime.utc(2026, 12));
      expect(chat.unlimited, isTrue);
    },
  );

  test(
    'OpenRouter: account credits, else the key budget, else denied',
    () async {
      var credits = 200;
      var keyData = <String, Object?>{'limit': 10, 'limit_remaining': 4};
      final h = Harness(
        [key('openrouter', 'sk-or')],
        services: {
          'openrouter.ai': (request, _) => request.path == 'api/v1/credits'
              ? credits == 200
                    ? json({
                        'data': {'total_credits': 20, 'total_usage': 5},
                      })
                    : json({'error': 'no'}, status: credits)
              : json({'data': keyData}),
        },
      );
      var report = only(await h.read({QuotaProvider.openRouter}));
      expect(report.windows.single.remaining, 15);
      expect(report.windows.single.limit, 20);
      expect(report.windows.single.currency, 'USD');
      expect(report.windows.single.usedPercent, 25);

      credits = 403;
      report = only(await h.read({QuotaProvider.openRouter}));
      expect(report.windows.single.scope, 'key');
      expect(report.windows.single.remaining, 4);
      expect(report.windows.single.usedPercent, 60);

      keyData = {'limit': null, 'limit_remaining': null};
      report = only(await h.read({QuotaProvider.openRouter}));
      expect(report.status, ProviderQuotaStatus.accessDenied);
      expect(report.windows, isEmpty);
    },
  );

  test('DeepSeek: one balance per currency, dollars first', () async {
    final h = Harness(
      [key('deepseek', 'sk-ds')],
      services: {
        'api.deepseek.com': (request, _) {
          expect(request.path, 'user/balance');
          return json({
            'is_available': true,
            'balance_infos': [
              {'currency': 'CNY', 'total_balance': '110.00'},
              {'currency': 'USD', 'total_balance': '0.00'},
            ],
          });
        },
      },
    );
    final report = only(await h.read({QuotaProvider.deepSeek}));
    expect(report.windows.map((w) => (w.currency, w.remaining)), [
      ('USD', 0),
      ('CNY', 110),
    ]);
  });

  test('Anthropic: beta header, five-hour and weekly windows', () async {
    final h = Harness(
      [oauth('anthropic', 'oauth', access: 'sk-ant', expires: future)],
      services: {
        'api.anthropic.com': (request, sent) {
          expect(request.path, 'api/oauth/usage');
          expect(sent['anthropic-beta'], 'oauth-2025-04-20');
          return json({
            'five_hour': {
              'utilization': 12.0,
              'resets_at': '2026-11-29T15:00:00Z',
            },
            'seven_day': {'utilization': 40, 'resets_at': null},
            'seven_day_opus': null,
            'seven_day_sonnet': {'utilization': 3},
          });
        },
      },
    );
    final report = only(await h.read({QuotaProvider.anthropic}));
    expect(report.windows.map((w) => (w.kind, w.scope, w.usedPercent)), [
      (QuotaWindowKind.rolling, null, 12.0),
      (QuotaWindowKind.weekly, null, 40),
      (QuotaWindowKind.weekly, 'Sonnet', 3),
    ]);
    expect(report.windows.first.resetsAt, DateTime.utc(2026, 11, 29, 15));
  });

  test('OpenCode Go: its key, five-hour, weekly and monthly windows', () async {
    final h = Harness(
      [key('opencode-go', 'sk-go')],
      services: {
        'opencode.ai': (request, sent) {
          expect(request.path, 'inference/go/v1/usage');
          expect(sent['authorization'], 'Bearer sk-go');
          return json({
            'usage': {
              'rolling': {
                'status': 'ok',
                'percent': 12,
                'resetsAt': '2026-11-29T15:00:00Z',
              },
              'weekly': {
                'status': 'rate-limited',
                'percent': 100,
                'resetsAt': '2026-12-01T00:00:00Z',
              },
              'monthly': {
                'status': 'ok',
                'percent': 40.5,
                'resetsAt': '2026-12-29T00:00:00Z',
              },
            },
          });
        },
      },
      browser: true,
    );
    final report = only(await h.read({QuotaProvider.openCodeGo}));
    expect(report.status, ProviderQuotaStatus.ok);
    expect(report.modelProviderIds, {'opencode-go'});
    expect(report.windows.map((w) => (w.kind, w.length, w.usedPercent)), [
      (QuotaWindowKind.rolling, const Duration(hours: 5), 12),
      (QuotaWindowKind.weekly, null, 100),
      (QuotaWindowKind.monthly, null, 40.5),
    ]);
    expect(report.windows.first.resetsAt, DateTime.utc(2026, 11, 29, 15));
  });

  test('OpenCode Go: refusals and odd answers carry no number', () async {
    Future<ProviderQuotaStatus> answer(TransportResponse response) async {
      final h = Harness(
        [key('opencode-go', 'sk-go')],
        services: {'opencode.ai': (_, _) => response},
      );
      return only(await h.read({QuotaProvider.openCodeGo})).status;
    }

    expect(
      await answer(json('', status: 401)),
      ProviderQuotaStatus.loginExpired,
    );
    expect(
      await answer(json('', status: 403)),
      ProviderQuotaStatus.accessDenied,
    );
    expect(
      await answer(
        json({
          'usage': {
            'rolling': {'status': 'paused', 'percent': 1},
            'weekly': 'x',
          },
        }),
      ),
      ProviderQuotaStatus.unknownAnswer,
      reason: 'no window can be read',
    );
  });

  test('OpenCode Go: a garbled window leaves the others', () async {
    final h = Harness(
      [key('opencode-go', 'sk-go')],
      services: {
        'opencode.ai': (_, _) => json({
          'usage': {
            'rolling': {'status': 'ok', 'percent': 20, 'resetsAt': null},
            'weekly': {'status': 'ok'},
          },
        }),
      },
    );
    final report = only(await h.read({QuotaProvider.openCodeGo}));
    expect(report.status, ProviderQuotaStatus.ok);
    expect(report.windows.map((w) => (w.kind, w.usedPercent)), [
      (QuotaWindowKind.rolling, 20),
    ]);
  });

  group('OpenCode Go of an OpenCode account (#681)', () {
    TransportResponse told() => json({
      'location': {'directory': '/'},
      'data': {
        'workspace': {'id': 'wrk_1', 'usageURL': 'https://opencode.ai/x'},
        'go': {
          for (final (name, percent) in [
            ('rolling', 12),
            ('weekly', 100),
            ('monthly', 40),
          ])
            name: {
              'percent': percent,
              'limited': percent == 100,
              'resetsAt': DateTime.utc(2026, 12).millisecondsSinceEpoch,
            },
        },
        'budgets': <Object>[],
      },
    });
    TransportResponse noGo() => json({
      'data': {'budgets': <Object>[]},
    });
    TransportResponse signedOut() => json({'data': null});
    final keyAnswers = {
      'opencode.ai': (TransportRequest _, Map<String, String> _) => json({
        'usage': {
          'rolling': {'status': 'ok', 'percent': 77},
        },
      }),
    };

    test('the server tells it: no login is read, no token is sent', () async {
      for (final browser in [false, true]) {
        final h = Harness([], browser: browser, limits: told);
        final report = only(await h.read({QuotaProvider.openCodeGo}));
        expect(report.status, ProviderQuotaStatus.ok);
        expect(report.modelProviderIds, {'opencode-go'});
        expect(report.accountSource, ProviderQuotaAccountSource.connectedLogin);
        expect(report.windows.map((w) => (w.kind, w.usedPercent)), [
          (QuotaWindowKind.rolling, 12),
          (QuotaWindowKind.weekly, 100),
          (QuotaWindowKind.monthly, 40),
        ]);
        expect(report.windows.first.resetsAt, DateTime.utc(2026, 12));
        expect(h.credentialReads, 0);
        expect(h.calls, isEmpty);
      }
    });

    test('the account wins over a stored key, which is not sent', () async {
      final h = Harness(
        [key('opencode-go', 'sk-go'), key('deepseek', 'sk-ds')],
        limits: told,
        services: {
          'api.deepseek.com': (_, _) => json({'balance_infos': <Object>[]}),
        },
      );
      final fetch = await h.read({
        QuotaProvider.openCodeGo,
        QuotaProvider.deepSeek,
      });
      final go = fetch.reports.singleWhere(
        (r) => r.provider == QuotaProvider.openCodeGo,
      );
      expect(go.windows.first.usedPercent, 12);
      expect(h.calls.map((c) => c.$1.host), ['api.deepseek.com']);
    });

    test('a stored key tells it when the server does not', () async {
      for (final answer in [
        signedOut,
        noGo,
        () => json('', status: 404),
        () => json('', status: 503),
        () => json('broken'),
      ]) {
        final h = Harness(
          [key('opencode-go', 'sk-go')],
          limits: answer,
          services: keyAnswers,
        );
        final report = only(await h.read({QuotaProvider.openCodeGo}));
        expect(report.status, ProviderQuotaStatus.ok);
        expect(report.windows.single.usedPercent, 77);
        expect(h.limitReads, 1);
      }
    });

    test('without a key either, the row says why', () async {
      TransportResponse page() => json(
        '<html>',
        headers: const {
          'content-type': ['text/html'],
        },
      );
      for (final (answer, status) in [
        (signedOut, ProviderQuotaStatus.notConnected),
        (noGo, ProviderQuotaStatus.notConnected),
        (page, ProviderQuotaStatus.notConnected),
        (() => json('', status: 503), ProviderQuotaStatus.providerError),
        (() => json('broken'), ProviderQuotaStatus.unknownAnswer),
        (() => json('', status: 520), ProviderQuotaStatus.unknownAnswer),
      ]) {
        final h = Harness([], limits: answer);
        final report = only(await h.read({QuotaProvider.openCodeGo}));
        expect(report.status, status);
        expect(report.modelProviderIds, {'opencode-go'});
        expect(report.windows, isEmpty);
      }
      // A login that cannot be used says more than an account without Go.
      final h = Harness([
        key('opencode-go', 'a'),
        key('opencode-go', 'b'),
      ], limits: noGo);
      expect(
        only(await h.read({QuotaProvider.openCodeGo})).status,
        ProviderQuotaStatus.ambiguousLogin,
      );
    });

    test('a slow Console delays Go alone (#660)', () async {
      final slow = Completer<TransportResponse>();
      final h = Harness(
        [key('deepseek', 'sk-ds')],
        // Here it stands for any server program: it has no shell route.
        browser: true,
        limits: () => slow.future,
        services: {
          'api.deepseek.com': (_, _) => json({'balance_infos': <Object>[]}),
        },
      );
      for (final (other, status) in [
        (QuotaProvider.deepSeek, ProviderQuotaStatus.ok),
        // Read on the server, so Go is the only one that may need a login.
        (QuotaProvider.gemini, ProviderQuotaStatus.unavailableInBrowser),
      ]) {
        final task = h.source.read({QuotaProvider.openCodeGo, other});
        final early = <QuotaProvider, ProviderQuotaStatus>{};
        task.reports.listen((r) => early[r.provider] = r.status);
        await pumpEventQueue();
        expect(early, {other: status});
        task.cancel();
        await expectLater(task.result, throwsA(isA<ProviderQuotaCancelled>()));
      }
    });

    test('what a browser cannot ask is told before a slow Console', () async {
      for (final (answer, credentialReads) in [(told, 0), (signedOut, 1)]) {
        final slow = Completer<TransportResponse>();
        final h = Harness([], browser: true, limits: () => slow.future);
        final task = h.source.read({
          QuotaProvider.openCodeGo,
          QuotaProvider.openCodeZen,
        });
        final early = <QuotaProvider>[];
        task.reports.listen((r) => early.add(r.provider));
        await pumpEventQueue();
        expect(early, [QuotaProvider.openCodeZen]);
        expect(h.credentialReads, 0);
        slow.complete(answer());
        final fetch = await task.result;
        await pumpEventQueue();
        // Each one once.
        expect(early, [QuotaProvider.openCodeZen, QuotaProvider.openCodeGo]);
        expect(fetch.reports, hasLength(2));
        expect(h.credentialReads, credentialReads);
      }
    });

    test('turned off meanwhile, or unsure, the server is not asked', () async {
      for (final (still, statuses) in [
        (false, const <ProviderQuotaStatus>[]),
        (null, const [ProviderQuotaStatus.consentUnavailable]),
      ]) {
        final h = Harness([key('opencode-go', 'sk-go')], limits: told);
        final fetch = await h.source.read({
          QuotaProvider.openCodeGo,
        }, stillEnabled: (_) async => still).result;
        expect(fetch.reports.map((r) => r.status), statuses);
        expect(h.limitReads, 0);
        expect(h.credentialReads, 0);
        expect(h.calls, isEmpty);
      }
    });
  });

  test('OpenCode Zen: the Console balance of the organization', () async {
    final h = Harness(
      [
        oauth(
          'opencode',
          'console',
          access: 'console-token',
          expires: future,
          metadata: {'orgID': 'org_1', 'server': 'https://evil.example'},
        ),
      ],
      services: {
        'opencode.ai': (request, sent) {
          expect(request.path, 'console/api/billing/status');
          expect(sent['authorization'], 'Bearer console-token');
          expect(sent['x-org-id'], 'org_1');
          return json({
            'balanceMicroCents': 2500000000,
            'availableMicroCents': 1250000000,
          });
        },
      },
    );
    final report = only(await h.read({QuotaProvider.openCodeZen}));
    final window = report.windows.single;
    expect(window.kind, QuotaWindowKind.balance);
    expect(window.remaining, 12.5);
    expect(window.limit, 25);
    expect(window.currency, 'USD');
    expect(h.calls.single.$1.host, 'opencode.ai');
  });

  test('OpenCode Zen: a refused login is not supported, odd numbers are '
      'unknown', () async {
    Future<ProviderQuotaStatus> answer(TransportResponse response) async {
      final h = Harness(
        [
          oauth(
            'opencode',
            'console',
            expires: future,
            metadata: {'orgID': 'org_1'},
          ),
        ],
        services: {'opencode.ai': (_, _) => response},
      );
      return only(await h.read({QuotaProvider.openCodeZen})).status;
    }

    expect(
      await answer(json('', status: 403)),
      ProviderQuotaStatus.unsupportedLogin,
    );
    expect(
      await answer(json('', status: 401)),
      ProviderQuotaStatus.loginExpired,
    );
    expect(
      await answer(json({'balanceMicroCents': 1.5})),
      ProviderQuotaStatus.unknownAnswer,
    );
    expect(await answer(json({})), ProviderQuotaStatus.unknownAnswer);
  });

  test('a browser turns on by itself only services it can ask', () async {
    late TransportResponse provider;
    final server = FakeTransport(Uri.parse('http://127.0.0.1:4096/'), (
      request,
      _,
    ) {
      if (request.path == 'api/provider/opencode-go') return provider;
      expect(request.path, 'api/integration');
      Map<String, Object?> stored(String id) => {
        'id': id,
        'name': id,
        'methods': const [],
        'connections': [
          {'type': 'credential', 'id': 'c', 'label': 'l', 'method': 'oauth'},
        ],
      };
      return json({
        'data': [stored('opencode'), stored('github-copilot')],
      });
    });
    Future<ProviderDetection> detect(TransportResponse answer) {
      provider = answer;
      return OpenCodeProviderQuotaSource(server, browser: true).detect();
    }

    var detection = await detect(json('', status: 404));
    expect(detection.connected, {QuotaProvider.githubCopilot});
    expect(detection.undetermined, {QuotaProvider.openCodeGo});
    // The server itself tells the account's Go, also to a browser (#681).
    detection = await detect(
      json({
        'data': {'integrationID': 'opencode'},
      }),
    );
    expect(detection.connected, {
      QuotaProvider.githubCopilot,
      QuotaProvider.openCodeGo,
    });
    expect(detection.undetermined, isEmpty);
  });

  test('OpenCode Zen is not asked from a browser', () async {
    final h = Harness([], browser: true);
    final report = only(await h.read({QuotaProvider.openCodeZen}));
    expect(report.status, ProviderQuotaStatus.unavailableInBrowser);
    expect(report.modelProviderIds, {'opencode'});
    expect(h.credentialReads, 0);
  });

  test('each refusal becomes a state without numbers', () async {
    Future<ProviderQuotaReport> answer(TransportResponse response) async {
      final h = Harness(
        [key('deepseek', 'sk-ds')],
        services: {'api.deepseek.com': (_, _) => response},
      );
      return only(await h.read({QuotaProvider.deepSeek}));
    }

    expect(
      (await answer(json('', status: 401))).status,
      ProviderQuotaStatus.loginExpired,
    );
    expect(
      (await answer(json('', status: 403))).status,
      ProviderQuotaStatus.accessDenied,
    );
    expect(
      (await answer(json('', status: 302))).status,
      ProviderQuotaStatus.endpointChanged,
    );
    expect(
      (await answer(json('', status: 404))).status,
      ProviderQuotaStatus.endpointChanged,
    );
    expect(
      (await answer(json('', status: 502))).status,
      ProviderQuotaStatus.providerError,
    );
    expect(
      (await answer(json('not json'))).status,
      ProviderQuotaStatus.unknownAnswer,
    );
    expect(
      (await answer(json({'balance_infos': 'x'}))).status,
      ProviderQuotaStatus.unknownAnswer,
    );
    final limited = await answer(
      json(
        '',
        status: 429,
        headers: {
          'retry-after': ['120'],
        },
      ),
    );
    expect(limited.status, ProviderQuotaStatus.rateLimited);
    expect(limited.retryAfter, DateTime.utc(2026, 11, 29, 12, 2));
    for (final (wait, until) in [
      ('600', DateTime.utc(2026, 11, 29, 12, 10)),
      ('7200', DateTime.utc(2026, 11, 29, 14)),
      ('Sun, 29 Nov 2026 13:30:00 GMT', DateTime.utc(2026, 11, 29, 13, 30)),
      ('9999999', DateTime.utc(2026, 11, 30, 12)),
      ('soon', null),
    ]) {
      final down = await answer(
        json(
          '',
          status: 503,
          headers: {
            'retry-after': [wait],
          },
        ),
      );
      expect(down.status, ProviderQuotaStatus.providerError);
      expect(down.retryAfter, until, reason: wait);
    }
  });

  test(
    'a network failure is named; in a browser it stays unexplained',
    () async {
      for (final browser in [false, true]) {
        final h = Harness(
          [key('deepseek', 'sk-ds')],
          browser: browser,
          services: {
            'api.deepseek.com': (_, _) =>
                throw const TransportException(TransportFailure.connection),
          },
        );
        expect(
          only(await h.read({QuotaProvider.deepSeek})).status,
          browser
              ? ProviderQuotaStatus.failedInBrowser
              : ProviderQuotaStatus.network,
        );
      }
    },
  );

  test(
    'a browser never sends a token a service would refuse to answer',
    () async {
      final h = Harness(
        [oauth('openai', 'chatgpt-browser'), key('deepseek', 'sk-ds')],
        browser: true,
        services: {
          'api.deepseek.com': (_, _) => json({'balance_infos': <Object>[]}),
        },
      );
      var fetch = await h.read({
        QuotaProvider.chatGpt,
        QuotaProvider.anthropic,
      });
      expect(h.credentialReads, 0, reason: 'neither needs the stored secrets');
      expect(fetch.reports.map((r) => r.status).toSet(), {
        ProviderQuotaStatus.unavailableInBrowser,
      });
      fetch = await h.read({QuotaProvider.chatGpt, QuotaProvider.deepSeek});
      expect(h.credentialReads, 1);
      expect(h.calls.map((c) => c.$1.host), ['api.deepseek.com']);
      expect(
        {for (final r in fetch.reports) r.provider: r.status},
        {
          QuotaProvider.chatGpt: ProviderQuotaStatus.unavailableInBrowser,
          QuotaProvider.deepSeek: ProviderQuotaStatus.ok,
        },
      );
    },
  );

  test('a service is told while another is still asked (#660)', () async {
    final slow = Completer<TransportResponse>();
    final h = Harness(
      [key('deepseek', 'sk-ds'), key('openrouter', 'sk-or')],
      services: {
        'api.deepseek.com': (_, _) => json({
          'balance_infos': [
            {'currency': 'USD', 'total_balance': '3.50'},
          ],
        }),
        'openrouter.ai': (_, _) => slow.future,
      },
    );
    final task = h.source.read({
      QuotaProvider.deepSeek,
      QuotaProvider.openRouter,
      QuotaProvider.openCodeGo,
    });
    final told = <QuotaProvider, ProviderQuotaStatus>{};
    var closed = false;
    task.reports.listen(
      (report) => told[report.provider] = report.status,
      onDone: () => closed = true,
    );
    await pumpEventQueue();
    expect(told, {
      QuotaProvider.openCodeGo: ProviderQuotaStatus.notConnected,
      QuotaProvider.deepSeek: ProviderQuotaStatus.ok,
    });
    expect(closed, isFalse);
    slow.complete(json({'error': 'down'}, status: 500));
    final fetch = await task.result;
    await pumpEventQueue();
    expect(told[QuotaProvider.openRouter], ProviderQuotaStatus.providerError);
    expect(closed, isTrue);
    // The result repeats every one, in the usual order.
    expect({for (final r in fetch.reports) r.provider: r.status}, told);
    expect(fetch.reports.map((r) => r.provider), [
      QuotaProvider.openRouter,
      QuotaProvider.deepSeek,
      QuotaProvider.openCodeGo,
    ]);
  });

  test('an unforeseen error fails its own service only (#660)', () async {
    final h = Harness(
      [key('deepseek', 'sk-ds'), key('openrouter', 'sk-or')],
      services: {
        'api.deepseek.com': (_, _) => throw StateError('odd'),
        'openrouter.ai': (_, _) => json({
          'data': {'total_credits': 1, 'total_usage': 0},
        }),
      },
    );
    // Nobody listens to the reports: the result still completes.
    final fetch = await h.read({
      QuotaProvider.deepSeek,
      QuotaProvider.openRouter,
    });
    expect(
      {for (final r in fetch.reports) r.provider: r.status},
      {
        QuotaProvider.openRouter: ProviderQuotaStatus.ok,
        QuotaProvider.deepSeek: ProviderQuotaStatus.unknownAnswer,
      },
    );
  });

  test('nothing is told after a cancel (#660)', () async {
    final slow = Completer<TransportResponse>();
    final h = Harness(
      [key('deepseek', 'sk-ds')],
      services: {'api.deepseek.com': (_, _) => slow.future},
    );
    final task = h.source.read({QuotaProvider.deepSeek});
    final told = <ProviderQuotaReport>[];
    task.reports.listen(told.add);
    await pumpEventQueue();
    expect(h.calls, hasLength(1));
    task.cancel();
    slow.complete(json({'balance_infos': <Object>[]}));
    await expectLater(task.result, throwsA(isA<ProviderQuotaCancelled>()));
    expect(told, isEmpty);
  });

  test('an expired login is not sent', () async {
    final h = Harness([
      oauth(
        'anthropic',
        'oauth',
        expires: DateTime.utc(2026, 11, 29, 12, 0, 10).millisecondsSinceEpoch,
      ),
    ]);
    final report = only(await h.read({QuotaProvider.anthropic}));
    expect(report.status, ProviderQuotaStatus.loginExpired);
    expect(h.calls, isEmpty);
  });

  test('a server that refuses or lacks the route asks no service', () async {
    for (final (status, availability) in [
      (401, ProviderLoginAvailability.unauthorized),
      (404, ProviderLoginAvailability.notOffered),
    ]) {
      final h = Harness(json('', status: status));
      final fetch = await h.read({QuotaProvider.deepSeek});
      expect(fetch.availability, availability);
      expect(fetch.reports, isEmpty);
      expect(h.calls, isEmpty);
    }
  });

  test('logins the server does not hold are reported per service', () async {
    final h = Harness([
      {
        ...oauth('anthropic', 'claude-agent'),
        'value': {'type': 'external', 'methodID': 'claude-agent'},
      },
    ]);
    final fetch = await h.read({
      QuotaProvider.anthropic,
      QuotaProvider.openRouter,
    });
    expect(
      {for (final r in fetch.reports) r.provider: r.status},
      {
        QuotaProvider.anthropic: ProviderQuotaStatus.unsupportedLogin,
        QuotaProvider.openRouter: ProviderQuotaStatus.notConnected,
      },
    );
  });

  test('cancelling ends the read without a result', () async {
    final gate = Completer<TransportResponse>();
    final h = Harness(
      [key('deepseek', 'sk-ds')],
      services: {'api.deepseek.com': (_, _) => throw UnimplementedError()},
    );
    final server = FakeTransport(
      Uri.parse('http://127.0.0.1:4096/'),
      (_, _) => gate.future,
    );
    final source = OpenCodeProviderQuotaSource(server);
    final task = source.read({QuotaProvider.deepSeek});
    task.cancel();
    gate.complete(json({'data': <Object>[]}));
    await expectLater(task.result, throwsA(isA<ProviderQuotaCancelled>()));
    expect(h.calls, isEmpty);
  });

  test('review fixes: odd answers stay with their service', () async {
    final h = Harness(
      [
        oauth('openai', 'chatgpt-browser', access: 'chat', expires: future),
        key('openrouter', 'sk-or'),
        oauth('anthropic', 'oauth', access: 'bad token', expires: future),
      ],
      services: {
        'chatgpt.com': (_, _) => json({
          'rate_limit': {
            'primary_window': {
              'used_percent': 1,
              'limit_window_seconds': 18000,
              'reset_at': 1e308,
            },
          },
        }),
        'openrouter.ai': (request, _) => request.path == 'api/v1/credits'
            ? json('', status: 403)
            : json({
                'data': {'limit': 10, 'limit_remaining': -2},
              }),
      },
    );
    final fetch = await h.read({
      QuotaProvider.chatGpt,
      QuotaProvider.openRouter,
      QuotaProvider.anthropic,
    });
    final byProvider = {for (final r in fetch.reports) r.provider: r};
    final chat = byProvider[QuotaProvider.chatGpt]!;
    expect(chat.status, ProviderQuotaStatus.ok);
    expect(chat.windows.single.resetsAt, isNull);
    final router = byProvider[QuotaProvider.openRouter]!;
    expect(router.windows.single.remaining, 0);
    expect(router.windows.single.usedPercent, 120);
    expect(
      byProvider[QuotaProvider.anthropic]!.status,
      ProviderQuotaStatus.unsupportedLogin,
    );
    expect(h.calls.map((c) => c.$1.host), isNot(contains('api.anthropic.com')));
  });

  test('a ChatGPT answer without its known parts is unexpected', () async {
    final h = Harness(
      [oauth('openai', 'chatgpt-browser', expires: future)],
      services: {
        'chatgpt.com': (_, _) => json({'plan': 'pro'}),
      },
    );
    expect(
      only(await h.read({QuotaProvider.chatGpt})).status,
      ProviderQuotaStatus.unknownAnswer,
    );
  });

  test(
    'ChatGPT: an unreadable part is left out, the rest shows (#585)',
    () async {
      final h = Harness(
        [oauth('openai', 'chatgpt-browser', expires: future)],
        services: {
          'chatgpt.com': (_, _) => json({
            'rate_limit': {
              'primary_window': {'used_percent': null},
              'secondary_window': {
                'used_percent': 30,
                'limit_window_seconds': 604800,
              },
            },
            'spend_control': {
              'individual_limit': {'used': 15, 'limit': 60, 'unit': 'usd'},
            },
            'credits': 'odd',
          }),
        },
      );
      final report = only(await h.read({QuotaProvider.chatGpt}));
      expect(report.status, ProviderQuotaStatus.ok);
      expect(report.windows.map((w) => (w.kind, w.scope, w.usedPercent)), [
        (QuotaWindowKind.weekly, null, 30),
        (QuotaWindowKind.balance, 'spend', 25),
      ]);
      final spend = report.windows.last;
      expect((spend.remaining, spend.limit, spend.currency), (45, 60, 'USD'));
    },
  );

  test('ChatGPT: a well-formed answer with no window yet (#585)', () async {
    for (final body in [
      {
        'rate_limit': null,
        'credits': {'balance': '0'},
      },
      {
        'rate_limit': {'primary_window': null, 'secondary_window': null},
      },
    ]) {
      final h = Harness(
        [oauth('openai', 'chatgpt-browser', expires: future)],
        services: {'chatgpt.com': (_, _) => json(body)},
      );
      final report = only(await h.read({QuotaProvider.chatGpt}));
      expect(report.status, ProviderQuotaStatus.ok, reason: '$body');
      expect(report.windows, isEmpty, reason: '$body');
    }
  });

  test(
    'ChatGPT: parts there but unreadable are unknown, not no limits',
    () async {
      for (final body in [
        {
          'rate_limit': {
            // A window longer than any the app shows, or under a second.
            'primary_window': {'used_percent': 5, 'limit_window_seconds': 1e18},
            'secondary_window': {
              'used_percent': 5,
              'limit_window_seconds': 0.5,
            },
          },
        },
        {
          'spend_control': {
            'individual_limit': {'used': 1e308, 'limit': 1e-10, 'unit': 'eur'},
          },
        },
        {
          'rate_limit': {'primary_window': 'odd'},
        },
      ]) {
        final h = Harness(
          [oauth('openai', 'chatgpt-browser', expires: future)],
          services: {'chatgpt.com': (_, _) => json(body)},
        );
        final report = only(await h.read({QuotaProvider.chatGpt}));
        expect(
          report.status,
          ProviderQuotaStatus.unknownAnswer,
          reason: '$body',
        );
      }
      // One readable window beside an unreadable one still shows.
      final h = Harness(
        [oauth('openai', 'chatgpt-browser', expires: future)],
        services: {
          'chatgpt.com': (_, _) => json({
            'rate_limit': {
              'primary_window': {
                'used_percent': 5,
                'limit_window_seconds': 0.5,
              },
              'secondary_window': {
                'used_percent': 30,
                'limit_window_seconds': 604800,
              },
            },
          }),
        },
      );
      final report = only(await h.read({QuotaProvider.chatGpt}));
      expect(report.windows.single.kind, QuotaWindowKind.weekly);
    },
  );

  test('ChatGPT: a spending cap in another currency keeps its code', () async {
    final h = Harness(
      [oauth('openai', 'chatgpt-browser', expires: future)],
      services: {
        'chatgpt.com': (_, _) => json({
          'spend_control': {
            'individual_limit': {'used': 10, 'limit': 40, 'unit': 'eur'},
          },
        }),
      },
    );
    final report = only(await h.read({QuotaProvider.chatGpt}));
    expect(report.windows.single.currency, 'EUR');
  });

  test(
    'ChatGPT: a login that reads usage only on the website (#585)',
    () async {
      Future<ProviderQuotaStatus> answer(Object body) async {
        final h = Harness(
          [oauth('openai', 'chatgpt-browser', expires: future)],
          services: {'chatgpt.com': (_, _) => json(body, status: 401)},
        );
        return only(await h.read({QuotaProvider.chatGpt})).status;
      }

      expect(
        await answer({
          'error': {'type': 'rejected_by_access_enforcement'},
        }),
        ProviderQuotaStatus.unsupportedLogin,
      );
      expect(
        await answer({'error': 'expired'}),
        ProviderQuotaStatus.loginExpired,
      );
      expect(await answer('not json'), ProviderQuotaStatus.loginExpired);
    },
  );

  test('Anthropic: a window without a reading is left out (#616)', () async {
    final h = Harness(
      [oauth('anthropic', 'oauth', access: 'sk-ant', expires: future)],
      services: {
        'api.anthropic.com': (_, _) => json({
          'five_hour': {'utilization': null},
          'seven_day': {'utilization': 40},
        }),
      },
    );
    final report = only(await h.read({QuotaProvider.anthropic}));
    expect(report.status, ProviderQuotaStatus.ok);
    expect(report.windows.single.kind, QuotaWindowKind.weekly);
  });

  test('states without a login still name their model provider', () async {
    final h = Harness([oauth('openai', 'chatgpt-browser')], browser: true);
    final fetch = await h.read({QuotaProvider.chatGpt, QuotaProvider.deepSeek});
    expect(
      {for (final r in fetch.reports) r.provider: r.modelProviderIds},
      {
        QuotaProvider.chatGpt: {'openai'},
        QuotaProvider.deepSeek: {'deepseek'},
      },
    );
  });

  test(
    'Copilot and Anthropic answers without their parts are unexpected',
    () async {
      final h = Harness(
        [
          oauth('github-copilot', 'device', access: 'gho', refresh: 'gho'),
          oauth('anthropic', 'oauth', access: 'sk-ant', expires: future),
        ],
        services: {
          'api.github.com': (_, _) => json({'login': 'me'}),
          'api.anthropic.com': (_, _) => json({'other': 1}),
        },
      );
      final fetch = await h.read({
        QuotaProvider.githubCopilot,
        QuotaProvider.anthropic,
      });
      expect(fetch.reports.map((r) => r.status).toSet(), {
        ProviderQuotaStatus.unknownAnswer,
      });
    },
  );

  test(
    'a service the user no longer wants is neither asked nor reported',
    () async {
      final h = Harness(
        [key('deepseek', 'sk-ds'), key('openrouter', 'sk-or')],
        services: {
          'openrouter.ai': (_, _) => json({
            'data': {'total_credits': 1, 'total_usage': 0},
          }),
        },
      );
      final fetch = await h.source.read({
        QuotaProvider.deepSeek,
        QuotaProvider.openRouter,
      }, stillEnabled: (p) async => p != QuotaProvider.deepSeek).result;
      expect(fetch.reports.map((r) => r.provider), [QuotaProvider.openRouter]);
      expect(h.calls.map((c) => c.$1.host), ['openrouter.ai']);
    },
  );

  test('a choice that cannot be checked sends nothing and says so', () async {
    final h = Harness([key('deepseek', 'sk-ds')]);
    final fetch = await h.source.read({
      QuotaProvider.deepSeek,
    }, stillEnabled: (_) async => null).result;
    expect(only(fetch).status, ProviderQuotaStatus.consentUnavailable);
    expect(h.calls, isEmpty);
  });
}
