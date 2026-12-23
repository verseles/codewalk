import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_net/codewalk_net.dart';
import 'package:harness_opencode/harness_opencode.dart';
import 'package:test/test.dart';

import 'support/scripted_transport.dart';

/// Source-shaped (`schema/src/mcp.ts` and `integration.ts`, 2.6.7).
Map<String, Object?> server(
  String name,
  String status, {
  String? error,
  String? integration,
  String? title,
}) => {
  'name': name,
  'status': {'status': status, 'error': ?error},
  'title': ?title,
  'integrationID': ?integration,
};

Map<String, Object?> integration(
  String id, {
  String? name,
  bool mcp = true,
  List<Object?>? methods,
  List<Object?> connections = const [],
}) => {
  'id': id,
  'name': name ?? id,
  if (mcp) 'metadata': {'source': 'mcp'},
  'methods':
      methods ??
      [
        {'id': id, 'type': 'oauth', 'label': 'Sign in'},
      ],
  'connections': connections,
};

Map<String, Object?> credential(String id, {String? identity}) => {
  'type': 'credential',
  'id': id,
  'label': 'me',
  'method': 'oauth',
  if (identity != null) 'experimental': {'identity': identity},
};

Object located(Object? data, {String directory = '/w x'}) => {
  'location': {'directory': directory},
  'data': data,
};

const at = 'location%5Bdirectory%5D=%2Fw+x';

void main() {
  ScriptedTransport transport({
    List<Object?> servers = const [],
    List<Object?> integrations = const [],
    TransportResponse Function(TransportRequest request)? rest,
  }) => ScriptedTransport((request) {
    if (request.method == 'GET') {
      if (request.path == 'api/mcp?$at') return answer(located(servers));
      if (request.path == 'api/integration?$at') {
        return answer(located(integrations));
      }
    }
    return rest!(request);
  });

  Future<List<McpServer>> list(ScriptedTransport transport) =>
      OpenCodeMcpClient(transport).list(directory: '/w x');

  test('reads the state of each server and never a credential', () async {
    final wire = transport(
      servers: [
        server('a', 'connected', title: 'Docs'),
        server('b', 'pending'),
        server('c', 'disabled'),
        server('d', 'failed', error: 'GET https://mcp.test/x?token=abc: no'),
        server('e', 'needs_auth', error: 'login', integration: 'mcp_e'),
        server('f', 'dreaming'),
      ],
      integrations: [
        integration('mcp_e', connections: [credential('cred_1')]),
        integration('anthropic', mcp: false),
      ],
    );
    final servers = await list(wire);
    expect(
      [for (final s in servers) s.status.known],
      [
        ...[
          McpServerStatus.connected,
          McpServerStatus.starting,
          McpServerStatus.disabled,
          McpServerStatus.failed,
          McpServerStatus.needsSignIn,
        ],
        null,
      ],
    );
    expect(servers.first.title, 'Docs');
    expect(servers[3].problem, 'GET https://mcp.test/x no');
    expect(servers[4].signIn, McpSignInSupport.browser);
    expect(servers[4].accounts.single.id, 'cred_1');
    expect(servers[4].accounts.single.sharedWith, isEmpty);
    expect(servers.first.signIn, McpSignInSupport.none);
    expect(wire.asked.toSet(), {'GET api/mcp?$at', 'GET api/integration?$at'});
  });

  test('an answer of another folder is not of this project', () async {
    final wire = ScriptedTransport(
      (_) => answer(located(const <Object>[], directory: '/other')),
    );
    await expectLater(list(wire), throwsA(isA<OpenCodeSessionReadException>()));
  });

  test('only a plain browser method can be used here', () async {
    for (final (methods, support) in [
      (<Object>[], McpSignInSupport.none),
      (
        [
          {
            'id': 'm',
            'type': 'oauth',
            'form': [
              {'key': 'tenant'},
            ],
          },
        ],
        McpSignInSupport.elsewhere,
      ),
      (
        [
          {'id': 'm', 'type': 'command'},
          {'type': 'key'},
        ],
        McpSignInSupport.elsewhere,
      ),
      (
        [
          {'id': 'identity:work', 'type': 'oauth'},
        ],
        McpSignInSupport.elsewhere,
      ),
      (
        [
          {'type': 'key'},
          {'id': 'm', 'type': 'oauth', 'form': <Object>[]},
        ],
        McpSignInSupport.browser,
      ),
    ]) {
      final servers = await list(
        transport(
          servers: [server('a', 'needs_auth', integration: 'mcp_a')],
          integrations: [integration('mcp_a', methods: methods)],
        ),
      );
      expect(servers.single.signIn, support, reason: '$methods');
    }
  });

  test('an integration of a provider is not the one of a server', () async {
    final servers = await list(
      transport(
        servers: [server('a', 'needs_auth', integration: 'openai')],
        integrations: [
          integration('openai', mcp: false, connections: [credential('c')]),
        ],
      ),
    );
    expect(servers.single.signIn, McpSignInSupport.none);
    expect(servers.single.accounts, isEmpty);
  });

  test('a shared sign-in names what else uses it', () async {
    final shared = [credential('cred_s', identity: 'Work')];
    final servers = await list(
      transport(
        servers: [
          server('a', 'connected', integration: 'mcp_a'),
          server('b', 'connected', integration: 'mcp_b'),
        ],
        integrations: [
          integration('mcp_a', name: 'a', connections: shared),
          integration(
            'gateway',
            name: 'Gateway',
            mcp: false,
            connections: shared,
          ),
          integration(
            'mcp_b',
            name: 'b',
            connections: [credential('cred_t', identity: 'Home')],
          ),
        ],
      ),
    );
    expect(servers.first.accounts.single.sharedWith, ['Gateway']);
    // Nothing else is listed, so its identity is named.
    expect(servers.last.accounts.single.sharedWith, ['Home']);
  });

  test('connecting reads the state first and sends at most once', () async {
    for (final (status, connected, sent) in [
      ('disabled', true, 'connect'),
      ('failed', true, 'connect'),
      ('connected', true, null),
      ('pending', true, null),
      ('connected', false, 'disconnect'),
      ('disabled', false, null),
    ]) {
      final wire = transport(
        servers: [server('a b/c', status)],
        rest: (_) => noContent(),
      );
      final result = await OpenCodeMcpClient(
        wire,
      ).setConnected('a b/c', directory: '/w x', connected: connected);
      expect(result.state, OpenCodeWriteState.accepted);
      expect(wire.asked, [
        'GET api/mcp?$at',
        if (sent != null) 'POST api/experimental/mcp/a%20b%2Fc/$sent?$at',
      ]);
    }
    final lost = ScriptedTransport((_) => answer('', status: 500));
    final result = await OpenCodeMcpClient(
      lost,
    ).setConnected('a', directory: '/w x', connected: true);
    expect(result.state, OpenCodeWriteState.notSent);
    expect(lost.requests, hasLength(1));
  });

  test('signing out removes the given sign-ins and stops at a no', () async {
    var left = 1;
    final wire = transport(
      rest: (_) => left-- > 0 ? noContent() : answer('', status: 500),
    );
    final result = await OpenCodeMcpClient(wire).signOut(['c1', 'c2', 'c3']);
    expect(result.state, OpenCodeWriteState.uncertain);
    expect(wire.asked, [
      'DELETE api/credential/c1',
      'DELETE api/credential/c2',
    ]);
  });

  group('sign-in', () {
    Map<String, Object?> begun({
      String url = 'https://login.test/a?state=s1',
      String mode = 'auto',
      bool paste = true,
    }) => {
      'attemptID': 'con_1',
      'url': url,
      'instructions': '',
      'mode': mode,
      if (paste) 'paste': true,
      'notice': 'Terms apply',
      'time': {'created': 1000, 'expires': 601000},
    };

    ScriptedTransport signIn(
      TransportResponse Function(TransportRequest request) rest,
    ) => transport(
      servers: [server('a', 'needs_auth', integration: 'mcp_a')],
      integrations: [
        integration(
          'mcp_a',
          methods: [
            {'id': 'm 1', 'type': 'oauth'},
          ],
        ),
      ],
      rest: rest,
    );

    Future<({OpenCodeWriteAnswer answer, McpSignInAttempt? attempt})> start(
      ScriptedTransport wire, {
      bool Function()? wanted,
    }) => OpenCodeMcpClient(
      wire,
    ).startSignIn('a', directory: '/w x', wanted: wanted ?? () => true);

    test('begins with the method of the server', () async {
      final wire = signIn((_) => answer(located(begun())));
      final started = await start(wire);
      final attempt = started.attempt!;
      expect(attempt.authorization.host, 'login.test');
      expect(attempt.lifetime, const Duration(minutes: 10));
      expect(attempt.takesReturnAddress, isTrue);
      expect(attempt.notice, 'Terms apply');
      expect(started.answer.json, isNull);
      expect(wire.asked.last, 'POST api/integration/mcp_a/connect/oauth?$at');
      expect(jsonDecode(utf8.decode(wire.requests.last.body!)), {
        'methodID': 'm 1',
      });
    });

    test('an attempt it cannot finish is cancelled', () async {
      for (final data in [
        begun(mode: 'code'),
        begun(url: 'http://login.test/a'),
        begun(url: 'file:///etc'),
      ]) {
        final wire = signIn(
          (request) =>
              request.method == 'DELETE' ? noContent() : answer(located(data)),
        );
        final started = await start(wire);
        expect(started.attempt, isNull);
        expect(started.answer.state, OpenCodeWriteState.refused);
        expect(
          wire.asked.last,
          'DELETE api/integration/mcp_a/connect/oauth/con_1?$at',
        );
      }
    });

    test('one no longer wanted when it begins is cancelled', () async {
      var wanted = true;
      final wire = signIn((request) {
        if (request.method == 'DELETE') return noContent();
        wanted = false;
        return answer(located(begun()));
      });
      expect((await start(wire, wanted: () => wanted)).attempt, isNull);
      expect(wire.asked.last, startsWith('DELETE api/integration/mcp_a/'));
      final none = signIn((_) => noContent());
      expect((await start(none, wanted: () => false)).attempt, isNull);
      expect(none.asked, everyElement(startsWith('GET')));
    });

    test('the reason of a refused start is told', () async {
      final started = await start(
        signIn((_) => answer({'message': 'Port 1455 is in use'}, status: 400)),
      );
      expect(started.answer.reason, 'Port 1455 is in use');
    });

    final attempt = McpSignInAttempt(
      id: 'con_1',
      service: 'mcp_a',
      authorization: Uri.parse('https://login.test/a?state=s1'),
      lifetime: const Duration(minutes: 10),
      takesReturnAddress: true,
    );

    test('its state, also once the server forgot it', () async {
      for (final (response, state) in [
        for (final state in ['pending', 'complete', 'failed', 'expired'])
          (
            answer(located({'status': state, 'message': 'code SENTINEL'})),
            McpSignInState.values.byName(state),
          ),
        (answer({'_tag': 'x'}, status: 404), McpSignInState.gone),
      ]) {
        final wire = ScriptedTransport((_) => response);
        expect(
          await OpenCodeMcpClient(wire).signInState(attempt, directory: '/w x'),
          state,
        );
        expect(wire.asked, [
          'GET api/integration/mcp_a/connect/oauth/con_1?$at',
        ]);
      }
    });

    test('the address goes in one body and comes back in nothing', () async {
      const address = 'http://127.0.0.1:1/cb?code=SENTINEL&state=s1';
      for (final response in [
        noContent(),
        answer({'message': 'bad SENTINEL'}, status: 400),
        answer('SENTINEL', status: 500),
      ]) {
        final wire = ScriptedTransport((_) => response);
        final result = await OpenCodeMcpClient(
          wire,
        ).finishSignIn(attempt, directory: '/w x', address: ' $address\n');
        expect(wire.asked, [
          'POST api/integration/mcp_a/connect/oauth/con_1/complete?$at',
        ]);
        expect(jsonDecode(utf8.decode(wire.requests.single.body!)), {
          'code': address,
        });
        expect((result.reason, result.json), (null, null));
        expect('$result', isNot(contains('SENTINEL')));
      }
      final lost = ScriptedTransport(
        (_) => throw const TransportException(TransportFailure.timeout),
      );
      final result = await OpenCodeMcpClient(
        lost,
      ).finishSignIn(attempt, directory: '/w x', address: address);
      expect(result.state, OpenCodeWriteState.uncertain);
      expect(lost.requests, hasLength(1));
    });
  });
}
