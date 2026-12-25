import 'dart:async';
import 'dart:convert';

import 'package:codewalk/platform/manage/server_manage.dart';
import 'package:codewalk/shared/manage/server_manage.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_net/codewalk_net.dart';
import 'package:flutter_test/flutter_test.dart';

import 'manage_support.dart';

class _Transport implements EndpointHttpTransport {
  _Transport(this.endpoint, this.handle);

  @override
  final Uri endpoint;
  final FutureOr<TransportResponse> Function(TransportRequest) handle;
  final asked = <String>[];
  @override
  bool isClosed = false;

  @override
  Future<TransportResponse> send(
    TransportRequest request, {
    RequestCancellation? cancellation,
  }) async {
    asked.add('${request.method} ${request.path.split('?').first}');
    return handle(request);
  }

  @override
  void close() => isClosed = true;
}

TransportResponse _json(Object? body, [int status = 200]) => TransportResponse(
  statusCode: status,
  headers: const {
    'content-type': ['application/json'],
  },
  body: Stream.value(utf8.encode(jsonEncode(body))),
  cancel: () {},
);

void main() {
  final credential = EndpointCredential(
    kind: EndpointAuthKind.password,
    secret: 'private',
  );
  late _Transport transport;

  ServerManageSource open(
    FutureOr<TransportResponse> Function(TransportRequest) handle, {
    String version = '2.6.7',
  }) => createServerManage(
    transport: (endpoint, headers) => transport = _Transport(endpoint, handle),
  ).open(manageProfile, credential, version: version);

  TransportResponse location(TransportRequest request) =>
      request.path.startsWith('api/location')
      ? _json({
          'directory': '/work',
          'project': {'id': 'prj_1', 'directory': '/work'},
        })
      : _json({
          'data': [
            {
              'id': 'psv_1',
              'projectID': 'prj_1',
              'action': 'edit',
              'resource': '*',
            },
          ],
        });

  test('only a server of a known version offers anything', () {
    final manage = createServerManage();
    EndpointProfile profile(String endpoint, String? kind) => EndpointProfile(
      id: 'profile_a',
      label: 'a',
      endpoint: Uri.parse(endpoint),
      harnessKind: kind,
    );
    Iterable<Capability> offered(EndpointProfile profile, String? version) =>
        manage
            .capabilities(profile, version: version)
            .values
            .where((capability) => capability.isAvailable);
    expect(offered(profile('http://h/', null), '2.6.7'), isNotEmpty);
    expect(offered(profile('http://h/', 'opencode'), '2.6.7'), isNotEmpty);
    expect(offered(profile('http://h/', 'opencode'), null), isEmpty);
    expect(offered(profile('ssh://h', 'codex'), '2.6.7'), isEmpty);
    expect(offered(profile('ssh://h', 'antigravity'), '1.0.0'), isEmpty);
    final claude = profile('ssh://h', 'claude');
    expect(offered(claude, null), isEmpty);
    // The choice is kept, and no event tells a change (#725).
    expect(manage.capabilities(claude, version: '2.1.358').keys.toSet(), {
      ManageCapabilities.mcp,
      ManageCapabilities.mcpKept,
    });
    expect(offered(profile('ssh://h', null), '2.6.7'), isEmpty);
    expect(offered(profile('http://h/', 'other'), '2.6.7'), isEmpty);
  });

  test('a version without a capability has no port to send with', () {
    expect(open(location, version: '2.0.19').approvals, isNull);
  });

  test('reads the rules of the project of the folder', () async {
    final source = open(location);
    final rules = await source.approvals!.read('/work');
    expect(rules.single.pattern, '*');
    expect(transport.asked, ['GET api/location', 'GET api/permission/saved']);
  });

  test('each failure has its own name', () async {
    for (final (status, failure) in [
      (401, ManageFailure.authenticationRequired),
      (403, ManageFailure.notAllowed),
      (404, ManageFailure.folderMissing),
      (429, ManageFailure.rateLimited),
      (503, ManageFailure.unavailable),
    ]) {
      await expectLater(
        open((_) => _json({}, status)).approvals!.read('/work'),
        throwsA(
          isA<ManageException>().having((e) => e.failure, 'failure', failure),
        ),
      );
    }
    await expectLater(
      open(
        (request) => request.path.startsWith('api/location')
            ? location(request)
            : _json({}, 404),
      ).approvals!.read('/work'),
      throwsA(
        isA<ManageException>().having(
          (e) => e.failure,
          'failure',
          ManageFailure.unsupported,
        ),
      ),
    );
  });

  test('closing ends at once, after an action on its way', () async {
    final idle = open(location);
    final idleTransport = transport;
    expect(idle.approvals, isNotNull);
    idle.close();
    // The transport is made by the source, and closed with it.
    expect(idleTransport.isClosed, isTrue);

    final gate = Completer<TransportResponse>();
    final source = open((_) => gate.future);
    final removal = source.approvals!.remove(rule('psv_1'));
    await Future<void>.value();
    source.close();
    expect(transport.isClosed, isFalse);
    gate.complete(
      TransportResponse(
        statusCode: 204,
        headers: const {},
        body: const Stream.empty(),
        cancel: () {},
      ),
    );
    expect((await removal).outcome, ManageOutcome.done);
    await Future<void>.delayed(Duration.zero);
    expect(transport.isClosed, isTrue);
    expect(
      (await source.approvals!.remove(rule('psv_1'))).outcome,
      ManageOutcome.notSent,
    );
  });

  test('automations come by project, the one asked from first', () async {
    Map<String, Object?> row(String id, String project, String status) => {
      'id': id,
      'projectID': project,
      'directory': '/$project',
      'status': status,
    };
    final source = open(
      (request) => request.path.startsWith('api/location')
          ? location(request)
          : _json({
              'data': [
                row('1', 'prj_2', 'done'),
                row('2', 'prj_1', 'paused'),
                row('3', 'prj_2', 'active'),
                row('4', 'global', 'active'),
                row('5', 'prj_1', 'active'),
                row('6', 'prj_1', 'strange'),
              ],
            }),
    );
    final rows = await source.automations!.read('/work');
    expect([for (final row in rows) row.id], ['5', '2', '6', '3', '1', '4']);
  });

  test('a folder that is gone does not hide the automations', () async {
    final source = open(
      (request) => request.path.startsWith('api/location')
          ? _json({}, 404)
          : _json({
              'data': [
                {'id': '1'},
              ],
            }),
    );
    expect(await source.automations!.read('/gone'), hasLength(1));
  });

  test('automations need 2.4.0', () {
    expect(open(location, version: '2.3.9').automations, isNull);
    expect(open(location, version: '2.4.0').automations, isNotNull);
  });

  test('a sign-in left while it begins is cancelled before closing', () async {
    final gate = Completer<TransportResponse>();
    final source = open((request) {
      if (request.method == 'DELETE') return _json({}, 204);
      if (request.method == 'POST') return gate.future;
      return _json({
        'location': {'directory': '/work'},
        'data': request.path.startsWith('api/mcp')
            ? [
                {
                  'name': 'docs',
                  'status': {'status': 'needs_auth', 'error': 'x'},
                  'integrationID': 'mcp_1',
                },
              ]
            : [
                {
                  'id': 'mcp_1',
                  'name': 'docs',
                  'metadata': {'source': 'mcp'},
                  'methods': [
                    {'id': 'm', 'type': 'oauth'},
                  ],
                  'connections': <Object>[],
                },
              ],
      });
    });
    final port = source.mcpServers!;
    final server = (await port.read('/work')).single;
    var wanted = true;
    final started = port.startSignIn(
      server,
      directory: '/work',
      wanted: () => wanted,
    );
    await pumpEventQueue();
    expect(transport.asked.last, startsWith('POST'));
    wanted = false;
    source.close();
    expect(transport.isClosed, isFalse);
    gate.complete(
      _json({
        'data': {
          'attemptID': 'con_1',
          'url': 'https://login.test/?state=s',
          'mode': 'auto',
        },
      }),
    );
    expect((await started).attempt, isNull);
    await pumpEventQueue();
    expect(
      transport.asked.last,
      'DELETE api/integration/mcp_1/connect/oauth/con_1',
    );
    expect(transport.isClosed, isTrue);
  });
}
