@TestOn('browser')
library;

import 'dart:async';

import 'dart:convert';

import 'package:codewalk/platform/endpoints/endpoint_transport.dart';
import 'package:codewalk/platform/endpoints/pairing_factory_connected.dart';
import 'package:codewalk/platform/endpoints/probe_factory_connected.dart';
import 'package:codewalk/platform/sessions/session_action_source_connected.dart';
import 'package:codewalk/platform/sessions/session_catalog_factory_connected.dart';
import 'package:codewalk/platform/sessions/session_history_factory_connected.dart';
import 'package:codewalk/shared/sessions/session_actions.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_net/codewalk_net.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:harness_opencode/harness_opencode.dart';

/// Explicit opt-in smoke against a disposable OpenCode 2 server, reached from
/// this test page over Fetch. The launcher owns the server, for example:
///
/// ```sh
/// OPENCODE_PASSWORD=$PW opencode serve --hostname 127.0.0.1 --port $PORT
/// flutter test --platform chrome test/web/live \
///   --dart-define=CW_LIVE_URL=http://127.0.0.1:$PORT/ \
///   --dart-define=CW_LIVE_PASSWORD=$PW
/// ```
///
/// OpenCode allows `localhost` origins by default; other test origins need
/// `--cors`. Without the defines the test is skipped and contacts nothing.
const _url = String.fromEnvironment('CW_LIVE_URL');
const _password = String.fromEnvironment('CW_LIVE_PASSWORD');

void main() {
  test(
    'probe, catalog, a new session, events and pairing work from the browser',
    () async {
      final endpoint = Uri.parse(_url);
      final assessment = await createEndpointProber()
          .start(endpoint, _password)
          .result;
      expect(assessment.status, EndpointStatus.compatible);

      final wrong = await createEndpointProber()
          .start(endpoint, 'not-the-password')
          .result;
      expect(wrong.status, EndpointStatus.authenticationRequired);

      final catalog = createSessionCatalogSource(
        EndpointProfile(id: 'live_web', label: 'Live', endpoint: endpoint),
        EndpointCredential(kind: EndpointAuthKind.password, secret: _password),
      );
      addTearDown(catalog.close);
      await catalog.list(SessionQuery()).result;
      expect((await catalog.projects().result), isA<List<Object?>>());

      // A session is created and read back, as a new chat does.
      final profile = EndpointProfile(
        id: 'live_web',
        label: 'Live',
        endpoint: endpoint,
      );
      final credential = EndpointCredential(
        kind: EndpointAuthKind.password,
        secret: _password,
      );
      final actions = createSessionActionSource(
        profile,
        credential,
        createEndpointProber(),
      );
      addTearDown(actions.close);
      expect((await actions.support()).available, isTrue);
      final home = (await catalog.location().result).canonicalDirectory;
      final created = await actions.create(
        directory: home,
        title: 'codewalk web smoke',
      );
      expect(created.outcome, SessionActionOutcome.accepted);
      final history = createSessionHistorySource(
        profile,
        credential,
        created.session!,
      );
      addTearDown(history.close);
      await history.read().result;

      final transport = createEndpointTransport(
        endpoint: endpoint,
        headers: basicEndpointHeaders(
          endpoint: endpoint,
          username: 'opencode',
          secret: () => _password,
        ),
      );
      addTearDown(transport.close);
      final events = createRecoveringSse(
        transport,
        'api/event',
        connectedWhen: openCodeServerConnected,
      );
      addTearDown(events.close);
      final connected = Completer<void>();
      final subscription = events.updates.listen((update) {
        if (update is SseConnected && !connected.isCompleted) {
          events.releaseGeneration(update.generation);
          connected.complete();
        }
      });
      addTearDown(subscription.cancel);
      await connected.future.timeout(const Duration(seconds: 20));

      // Pairing from the browser: the reach check, then the redeem with its
      // forced preflight, yields a usable credential.
      final issued = await transport.send(
        TransportRequest(method: 'POST', path: 'api/pair'),
      );
      final code =
          (jsonDecode(utf8.decode(await issued.readBytes())) as Map)['code']
              as String;
      final pairing = createEndpointPairing();
      final candidate = pairing.parse('${endpoint}auth/connect/$code')!;
      final paired = await pairing.redeem(candidate).result;
      expect(paired.status, PairingStatus.ready);
      expect(paired.credential, isNotNull);
    },
    skip: _url.isEmpty ? 'Set CW_LIVE_URL and CW_LIVE_PASSWORD.' : false,
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
