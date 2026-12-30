import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:codewalk/platform/sessions/session_catalog_factory_connected.dart';
import 'package:codewalk/platform/sessions/session_snapshot_store.dart';
import 'package:codewalk/shared/sessions/session_activity.dart';
import 'package:codewalk/shared/sessions/session_catalog_source.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter_test/flutter_test.dart';

import 'outbox_fakes.dart';

void main() {
  test('the head of a list is kept for the next start (#452)', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      request.response.headers.contentType = ContentType.json;
      request.response.write(
        jsonEncode({
          'data': [
            {
              'id': 'ses_one',
              'title': 'One',
              'projectID': 'global',
              'time': {'created': 1, 'updated': 2},
            },
          ],
          'cursor': {'previous': null, 'next': 'more'},
        }),
      );
      await request.response.close();
    });
    final profile = EndpointProfile(
      id: 'profile_a',
      label: 'Native',
      endpoint: Uri.parse('http://127.0.0.1:${server.port}/'),
    );
    final payloads = OutboxStore();
    SessionCatalogSource start() {
      final source = createSessionCatalogSource(
        profile,
        EndpointCredential(kind: EndpointAuthKind.password, secret: 'fake'),
        snapshots: SessionSnapshotStore(payloads),
      );
      addTearDown(source.close);
      return source;
    }

    final query = SessionQuery(limit: 50);
    await start().list(SessionQuery(limit: 50, search: 'one')).result;
    expect(payloads.values, isEmpty, reason: 'a search is not the list');
    expect((await start().list(query).result).nextCursor, isNotNull);
    await pumpEventQueue();
    await server.close(force: true);

    final kept = start() as SessionCatalogSnapshotSource;
    expect((await kept.keptHead(query))!.single.info.title, 'One');
  });

  test('draft prefers the default agent model over the global model', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final fixture =
        jsonDecode(
              File(
                'test/contract/fixtures/opencode/2.0.22/model.json',
              ).readAsStringSync(),
            )
            as Map<String, dynamic>;
    Map<String, dynamic> model(String id) => {
      ...fixture,
      'id': id,
      'modelID': id,
      'providerID': 'provider',
      'name': 'Name $id',
      'enabled': true,
    };
    server.listen((request) async {
      request.response.headers.contentType = ContentType.json;
      if (request.uri.path == '/api/config') {
        request.response.write('[]');
        return request.response.close();
      }
      final data = switch (request.uri.path) {
        '/api/agent' => [
          {
            'id': 'build',
            'name': 'Build',
            'mode': 'primary',
            'hidden': false,
            'model': {'id': 'preferred', 'providerID': 'provider'},
            'color': '#1E88E5',
          },
        ],
        '/api/model' => [model('global'), model('preferred')],
        '/api/model/default' => model('global'),
        '/api/provider' => [
          {'id': 'provider', 'name': 'Provider'},
        ],
        _ => throw StateError('unexpected route'),
      };
      request.response.headers.contentType = ContentType.json;
      request.response.write(
        jsonEncode({
          'location': {'directory': '/work/a'},
          'data': data,
        }),
      );
      await request.response.close();
    });
    final source = createSessionCatalogSource(
      EndpointProfile(
        id: 'profile_a',
        label: 'Native',
        endpoint: Uri.parse('http://127.0.0.1:${server.port}/'),
      ),
      EndpointCredential(kind: EndpointAuthKind.password, secret: 'fake'),
    );
    addTearDown(source.close);
    final defaults = await source.draftDefaults(directory: '/work/a');
    expect(defaults.agent, 'Build');
    expect(defaults.model, 'Name preferred');
    expect(defaults.selection?.agentId, 'build');
    expect(defaults.selection?.modelProviderId, 'provider');
    expect(defaults.selection?.modelId, 'preferred');
    expect(defaults.agents.map((agent) => agent.id), ['build']);
    // The new chat's chip takes the agent's own color, as a live one does.
    expect(defaults.agents.single.color, '#1e88e5');
    expect(defaults.models, hasLength(2));
    expect(defaults.agentModels['build']?.modelId, 'preferred');
    expect(defaults.providers, {'provider': 'Provider'});
  });

  for (final kind in EndpointAuthKind.values) {
    test(
      'native bridge authenticates $kind and preserves proxy/port/opaque paging',
      () async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        var requests = 0;
        server.listen((request) async {
          expect(request.method, 'GET');
          expect(request.uri.path, '/proxy/api/session');
          expect(
            request.headers.value(HttpHeaders.authorizationHeader),
            'Basic ${base64Encode(utf8.encode('opencode:fake-secret'))}',
          );
          expect(request.uri.queryParameters['limit'], '50');
          if (requests++ == 0) {
            expect(request.uri.queryParameters['order'], 'desc');
          } else {
            expect(request.uri.queryParameters['cursor'], 'opaque+/%?=終');
            expect(request.uri.queryParameters.containsKey('order'), isFalse);
          }
          request.response.headers.contentType = ContentType.json;
          request.response.write(
            jsonEncode({
              'data': requests == 1
                  ? [
                      {
                        'id': 'ses_one',
                        'title': 'Real bridge',
                        'time': {'created': 1000, 'updated': 2000},
                        'location': {'directory': '/not-a-canonical-project'},
                      },
                    ]
                  : [],
              'cursor': requests == 1 ? {'next': 'opaque+/%?=終'} : {},
            }),
          );
          await request.response.close();
        });
        final profile = EndpointProfile(
          id: 'profile_a',
          label: 'Native',
          endpoint: Uri.parse('http://127.0.0.1:${server.port}/proxy/'),
        );
        final source = createSessionCatalogSource(
          profile,
          EndpointCredential(kind: kind, secret: 'fake-secret'),
        );
        addTearDown(source.close);
        final first = await source.list(SessionQuery()).result;
        expect(first.items.single.info.ref.harnessRef, source.harness);
        // The server's canonical directory is the project identity.
        expect(
          first.items.single.info.project?.canonicalDirectory,
          '/not-a-canonical-project',
        );
        expect(first.items.single.execution, isNull);
        final next = await source
            .list(SessionQuery(cursor: first.nextCursor))
            .result;
        expect(next.items, isEmpty);
        expect(requests, 2);
        source.close();
        source.close();
        await expectLater(
          source.list(SessionQuery()).result,
          throwsA(
            isA<SessionCatalogException>().having(
              (e) => e.failure,
              'failure',
              SessionCatalogFailure.cancelled,
            ),
          ),
        );
        expect(requests, 2);
      },
    );
  }

  for (final entry in {
    401: SessionCatalogFailure.authenticationRequired,
    429: SessionCatalogFailure.rateLimited,
    502: SessionCatalogFailure.unavailable,
  }.entries) {
    test(
      'status ${entry.key} maps safely without replay or raw response',
      () async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        var calls = 0;
        server.listen((request) async {
          calls++;
          request.response.statusCode = entry.key;
          request.response.write('private native error body');
          await request.response.close();
        });
        final source = createSessionCatalogSource(
          EndpointProfile(
            id: 'profile_a',
            label: 'Native',
            endpoint: Uri.parse('http://127.0.0.1:${server.port}/'),
          ),
          EndpointCredential(
            kind: EndpointAuthKind.password,
            secret: 'fake-secret',
          ),
        );
        addTearDown(source.close);
        await expectLater(
          source.list(SessionQuery()).result,
          throwsA(
            isA<SessionCatalogException>()
                .having((e) => e.failure, 'failure', entry.value)
                .having(
                  (e) => e.toString(),
                  'safe text',
                  isNot(contains('private')),
                ),
          ),
        );
        expect(calls, 1);
      },
    );
  }

  test(
    'cancel and close settle owned reads without waiting for server response',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final received = Completer<void>();
      server.listen((request) => received.complete());
      final source = createSessionCatalogSource(
        EndpointProfile(
          id: 'profile_a',
          label: 'Native',
          endpoint: Uri.parse('http://127.0.0.1:${server.port}/'),
        ),
        EndpointCredential(
          kind: EndpointAuthKind.password,
          secret: 'fake-secret',
        ),
      );
      addTearDown(source.close);
      final task = source.list(SessionQuery());
      final assertion = expectLater(
        task.result,
        throwsA(
          isA<SessionCatalogException>().having(
            (e) => e.failure,
            'failure',
            SessionCatalogFailure.cancelled,
          ),
        ),
      );
      await received.future;
      task.cancel();
      await assertion.timeout(const Duration(seconds: 2));
    },
  );

  for (final entry in {
    404: SessionCatalogFailure.notFound,
    401: SessionCatalogFailure.authenticationRequired,
    502: SessionCatalogFailure.unavailable,
  }.entries) {
    test('a session read maps native ${entry.key} safely', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) async {
        request.response.statusCode = entry.key;
        request.response.write('private native error body');
        await request.response.close();
      });
      final source = createSessionCatalogSource(
        EndpointProfile(
          id: 'profile_a',
          label: 'Native',
          endpoint: Uri.parse('http://127.0.0.1:${server.port}/'),
        ),
        EndpointCredential(
          kind: EndpointAuthKind.password,
          secret: 'fake-secret',
        ),
      );
      addTearDown(source.close);
      final ref = SessionRef(
        source.harness.host,
        source.harness.harness,
        'ses_one',
      );
      await expectLater(
        source.read(ref).result,
        throwsA(
          isA<SessionCatalogException>().having(
            (e) => e.failure,
            'failure',
            entry.value,
          ),
        ),
      );
    });
  }

  test('a list 404 stays unavailable, not a missing session', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      request.response.statusCode = 404;
      await request.response.close();
    });
    final source = createSessionCatalogSource(
      EndpointProfile(
        id: 'profile_a',
        label: 'Native',
        endpoint: Uri.parse('http://127.0.0.1:${server.port}/'),
      ),
      EndpointCredential(
        kind: EndpointAuthKind.password,
        secret: 'fake-secret',
      ),
    );
    addTearDown(source.close);
    await expectLater(
      source.list(SessionQuery()).result,
      throwsA(
        isA<SessionCatalogException>().having(
          (e) => e.failure,
          'failure',
          SessionCatalogFailure.unavailable,
        ),
      ),
    );
  });

  test('directory reads share the transport and map failures', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final paths = <String>[];
    server.listen((request) async {
      paths.add(request.uri.path);
      expect(
        request.headers.value(HttpHeaders.authorizationHeader),
        'Basic ${base64Encode(utf8.encode('opencode:fake-secret'))}',
      );
      final directory = request.uri.queryParameters['location[directory]'];
      request.response.headers.contentType = ContentType.json;
      switch (request.uri.path) {
        case '/api/project':
          request.response.write(
            jsonEncode([
              {
                'id': 'prj',
                'canonical': '/work/app',
                'time': {'created': 1, 'updated': 2, 'active': 3},
                'sandboxes': <String>[],
              },
            ]),
          );
        case '/api/location':
          if (directory == '/missing') request.response.statusCode = 404;
          request.response.write(
            jsonEncode({
              'directory': directory ?? '/home/me',
              'project': {
                'id': 'prj',
                'directory': '/work/app',
                'canonical': '/work/app',
              },
            }),
          );
        default:
          request.response.write(
            jsonEncode({
              'location': {'directory': directory},
              'data': [
                {'path': 'lib', 'type': 'directory'},
              ],
            }),
          );
      }
      await request.response.close();
    });
    final source = createSessionCatalogSource(
      EndpointProfile(
        id: 'profile_a',
        label: 'Native',
        endpoint: Uri.parse('http://127.0.0.1:${server.port}/'),
      ),
      EndpointCredential(
        kind: EndpointAuthKind.password,
        secret: 'fake-secret',
      ),
    );
    addTearDown(source.close);
    expect(
      (await source.projects().result).single.ref.canonicalDirectory,
      '/work/app',
    );
    expect((await source.location().result).canonicalDirectory, '/home/me');
    expect(
      (await source.listDirectory('/work/app').result).single.ref.path,
      'lib',
    );
    expect(
      (await source.findDirectories('/work/app', 'li').result).single.ref.path,
      'lib',
    );
    // A directory the server does not know is missing, not unavailable.
    await expectLater(
      source.location(directory: '/missing').result,
      throwsA(
        isA<SessionCatalogException>().having(
          (e) => e.failure,
          'failure',
          SessionCatalogFailure.notFound,
        ),
      ),
    );
    expect(paths, [
      '/api/project',
      '/api/info',
      '/api/location',
      '/api/fs/list',
      '/api/fs/find',
      '/api/location',
    ]);
  });

  test('the pending lists of every location, four at once (#668)', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final paths = <String>[];
    final inFlight = <String>{};
    var most = 0;
    server.listen((request) async {
      final directory = request.uri.queryParameters['location[directory]'];
      paths.add('${request.uri.path} ${directory ?? ''}'.trim());
      Object? body;
      if (directory == null) {
        body = {
          'data': {
            'ses_run': {'type': 'running'},
          },
        };
      } else {
        inFlight.add(directory);
        if (inFlight.length > most) most = inFlight.length;
        await Future<void>.delayed(const Duration(milliseconds: 20));
        inFlight.remove(directory);
        if (directory == '/2') request.response.statusCode = 500;
        body = {
          'location': {'directory': directory},
          'data': [
            if (request.uri.path == '/api/form')
              {'id': 'frm', 'sessionID': 'ses_${directory.substring(1)}'},
          ],
        };
      }
      request.response.headers.contentType = ContentType.json;
      request.response.write(jsonEncode(body));
      await request.response.close();
    });
    final source = createSessionCatalogSource(
      EndpointProfile(
        id: 'profile_a',
        label: 'Native',
        endpoint: Uri.parse('http://127.0.0.1:${server.port}/'),
      ),
      EndpointCredential(kind: EndpointAuthKind.password, secret: 'fake'),
    );
    addTearDown(source.close);
    final locations = {for (var i = 0; i < 7; i++) '/$i'};
    final activity = await source.activity(directories: locations);
    Set<String>? ids(Set<SessionRef>? refs) =>
        refs?.map((ref) => ref.nativeId).toSet();
    expect(ids(activity.running), {'ses_run'});
    // Only the location that failed stays unknown.
    expect(activity.directories, locations.difference({'/2'}));
    expect(ids(activity.waiting), {
      for (final i in [0, 1, 3, 4, 5, 6]) 'ses_$i',
    });
    expect(ids(activity.asks!.keys.toSet()), ids(activity.waiting));
    // The locations answer in any order.
    final MapEntry(key: asker, value: [ask]) = activity.asks!.entries.first;
    expect(ask.kind, InteractionKind.form);
    expect('ses_${ask.directory!.substring(1)}', asker.nativeId);
    expect(most, 4);
    expect(paths.take(5).toSet(), {
      '/api/session/active',
      for (var i = 0; i < 4; i++) '/api/permission/request /$i',
    });
    expect(
      paths,
      hasLength(1 + 2 * 6 + 1),
      reason: 'the failed location asks for no forms',
    );

    final none = await source.activity(directories: {'/2'});
    expect(none.waiting, isNull);
    expect(none.directories, isEmpty);
  });

  test('a location that never answers delays only its own marks', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final hanging = <String>{};
    server.listen((request) async {
      final directory = request.uri.queryParameters['location[directory]'];
      if (hanging.contains(directory)) return;
      request.response.headers.contentType = ContentType.json;
      request.response.write(
        jsonEncode(
          directory == null
              ? {'data': <String, Object?>{}}
              : {
                  'location': {'directory': directory},
                  'data': [
                    if (request.uri.path == '/api/form')
                      {
                        'id': 'frm',
                        'sessionID': 'ses_${directory.substring(1)}',
                      },
                  ],
                },
        ),
      );
      await request.response.close();
    });
    final source = createSessionCatalogSource(
      EndpointProfile(
        id: 'profile_a',
        label: 'Native',
        endpoint: Uri.parse('http://127.0.0.1:${server.port}/'),
      ),
      EndpointCredential(kind: EndpointAuthKind.password, secret: 'fake'),
    );
    addTearDown(source.close);
    const locations = {'/shown', '/slow', '/fast'};
    expect(
      (await source.activity(directories: locations)).directories,
      locations,
    );

    hanging.add('/slow');
    final shown = Completer<SessionActivity>();
    var ended = false;
    final all = source
        .activity(directories: locations, onShown: shown.complete)
        .whenComplete(() => ended = true);
    final first = await shown.future.timeout(const Duration(seconds: 2));
    expect(ended, isFalse);
    // The others keep what they last answered meanwhile.
    expect(first.directories, locations);
    expect(first.waiting!.map((ref) => ref.nativeId), contains('ses_slow'));

    final activity = await all.timeout(const Duration(seconds: 9));
    expect(activity.directories, {'/shown', '/fast'});
    expect(activity.waiting!.map((ref) => ref.nativeId).toSet(), {
      'ses_shown',
      'ses_fast',
    });
  });
}
