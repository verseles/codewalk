@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:codewalk/platform/sessions/permission_mode_store.dart';
import 'package:codewalk/platform/sessions/session_live_factory_connected.dart';
import 'package:codewalk/platform/sessions/unrestricted_ownership_store.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:codewalk/shared/sessions/permission_mode.dart';
import 'package:codewalk/shared/sessions/session_live_source.dart';
import 'package:codewalk/shared/sessions/session_unrestricted.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter_test/flutter_test.dart';

import '../storage/storage_fakes.dart';

/// A loopback OpenCode with `ses_top` > `ses_mid` > `ses_deep`.
final class _Server {
  _Server._(this._server) {
    _server.listen(_handle);
  }
  static Future<_Server> start() async =>
      _Server._(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));

  final HttpServer _server;
  final parents = <String, String?>{
    'ses_top': null,
    'ses_mid': 'ses_top',
    'ses_deep': 'ses_mid',
  };
  final permissions = <Map<String, Object?>>[];
  final forms = <Map<String, Object?>>[];
  final rules = <String, List<Object?>>{};

  /// The sessions whose record cannot be read.
  final unreadable = <String>{};

  /// The path of each reply, from `api` on.
  final replies = <String>[];
  int replyStatus = 204;
  final _streams = <HttpResponse>[];
  int _event = 0;

  int get port => _server.port;

  Map<String, Object?> _record(String id) => {
    'id': id,
    'parentID': ?parents[id],
    'title': id,
    'projectID': 'prj_a',
    'location': {'directory': '/workspace'},
    'time': {'created': 1, 'updated': 2},
    'permissions': ?rules[id],
  };

  Future<void> _handle(HttpRequest r) async {
    final path = r.uri.pathSegments;
    final response = r.response;
    if (path.last == 'event') {
      response.headers.contentType = ContentType('text', 'event-stream');
      response.bufferOutput = false;
      _streams.add(response);
      response.write('data: ${jsonEncode({'type': 'server.connected'})}\n\n');
      return response.flush();
    }
    await r.drain<void>();
    response.headers.contentType = ContentType.json;
    if (r.method == 'POST') {
      response.statusCode = path.last == 'reply' ? replyStatus : 400;
      if (path.last == 'reply') replies.add(path.join('/'));
      return response.close();
    }
    final session = path.length > 2 && path[1] == 'session' ? path[2] : null;
    final query = r.uri.queryParameters;
    List<Object?> of(List<Map<String, Object?>> rows) => [
      for (final row in rows)
        if (session == null || row['sessionID'] == session) row,
    ];
    final location = {
      if (query['location[directory]'] case final directory?)
        'location': {'directory': directory},
    };
    final body = switch (path.last) {
      'info' => {
        'version': '2.6.7',
        'pid': 1,
        'urls': <Object?>[],
        'paths': {'tmp': '/tmp'},
      },
      'session' => {
        'data': [
          for (final MapEntry(key: id, value: parent) in parents.entries)
            if (parent == query['parentID']) _record(id),
        ],
        'cursor': <String, Object?>{},
      },
      'active' => {'data': <String, Object?>{}},
      'message' => {
        'data': <Object?>[],
        'cursor': {'previous': null, 'next': null},
      },
      'permission' || 'request' => {...location, 'data': of(permissions)},
      'form' => {...location, 'data': of(forms)},
      _ when session != null && path.length == 3 =>
        parents.containsKey(session) && !unreadable.contains(session)
            ? {'data': _record(session)}
            : null,
      _ => {...location, 'data': <Object?>[]},
    };
    if (body == null) {
      response.statusCode = unreadable.contains(session) ? 500 : 404;
    } else {
      response.write(jsonEncode(body));
    }
    return response.close();
  }

  Future<void> emit(Iterable<(String, Map<String, Object?>)> events) async {
    final frames = StringBuffer();
    for (final (type, data) in events) {
      final at = ++_event;
      final frame = {
        'id': 'evt_$at',
        'type': type,
        'created': 1000 + at,
        'data': data,
      };
      frames.write('data: ${jsonEncode(frame)}\n\n');
    }
    for (final stream in _streams) {
      stream.write('$frames');
      await stream.flush();
    }
  }

  Future<void> close() async {
    for (final stream in _streams) {
      unawaited(stream.close().catchError((_) {}));
    }
    await _server.close(force: true);
  }
}

/// The requests of a sub-agent's own sub-agents in the conversations above it
/// (#679): who shows them, where they are answered and who answers alone.
void main() {
  const allow = {'action': '*', 'resource': '*', 'effect': 'allow'};
  const ask = {'action': 'bash', 'resource': '*', 'effect': 'ask'};
  const unknown = {'action': '*', 'resource': '*', 'effect': 'other'};
  const reply = 'api/session/ses_deep/permission/per_1/reply';
  final credential = EndpointCredential(
    kind: EndpointAuthKind.password,
    secret: 'fake-secret',
  );
  late _Server server;
  late EndpointProfile profile;

  SessionRef ref(String id) =>
      SessionRef(HostId(profile.id), HarnessInstanceId(profile.id), id);

  Map<String, Object?> waiting([String id = 'per_1', String at = 'ses_deep']) =>
      {
        'id': id,
        'sessionID': at,
        'action': 'read',
        'resources': ['src/a.txt'],
      };

  Future<void> eventually(bool Function() test, [String? what]) async {
    final deadline = DateTime.now().add(const Duration(seconds: 10));
    while (!test() && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(test(), isTrue, reason: what);
  }

  /// Long enough for an automatic reply that should not come.
  Future<void> quiet() =>
      Future<void>.delayed(const Duration(milliseconds: 300));

  setUp(() async {
    server = await _Server.start();
    profile = EndpointProfile(
      id: 'profile_one',
      label: 'One',
      endpoint: Uri.parse('http://127.0.0.1:${server.port}/'),
    );
  });
  tearDown(() => server.close());

  /// Without [modes] nothing is answered alone. With [ruled] the server's
  /// session rules hold the switch.
  Future<SessionLiveDirectory> connect({
    Map<String, PermissionMode>? modes,
    bool ruled = false,
  }) async {
    V2MetadataStore metadata() =>
        V2MetadataStore(backend: FakeMetadataBackend());
    PermissionModeStore? policy;
    if (modes != null) {
      policy = PermissionModeStore(store: metadata());
      await policy.initialize();
      addTearDown(policy.dispose);
      for (final MapEntry(key: id, value: mode) in modes.entries) {
        await policy.setSessionMode(ref(id), mode);
      }
    }
    UnrestrictedOwnershipStore? ledger;
    if (ruled) {
      ledger = UnrestrictedOwnershipStore(store: metadata());
      await ledger.initialize();
    }
    final directory = createSessionLiveDirectory(
      permissionModes: policy,
      unrestrictedOwnership: ledger,
    )!;
    addTearDown(directory.close);
    return directory;
  }

  Future<SessionLiveHandle> watch(
    SessionLiveDirectory directory,
    String session, {
    bool ruled = false,
  }) async {
    final handle = await directory.open(
      profile: profile,
      credential: credential,
      session: ref(session),
    );
    addTearDown(handle.close);
    await eventually(
      () => handle.current.phase == SessionLivePhase.live,
      '$session is live',
    );
    if (ruled) {
      await eventually(
        () =>
            !handle.unrestrictedState.busy &&
            handle.unrestrictedState.phase != SessionUnrestrictedPhase.unknown,
        'the rules of $session',
      );
    }
    return handle;
  }

  InteractionRequest? card(SessionLiveHandle handle, [String id = 'per_1']) {
    for (final request
        in handle.current.state?.interactions ?? const <InteractionRequest>[]) {
      if (request.id.value == id) return request;
    }
    return null;
  }

  test('a permission shows in the main conversation and is answered where it '
      'was asked', () async {
    server.permissions.add(waiting());
    final top = await watch(await connect(), 'ses_top');
    final request = card(top)!;
    expect(
      request.owner,
      SessionOwner(ref('ses_deep'), origin: ref('ses_top')),
    );
    expect(top.current.state!.work.single.child, ref('ses_mid'));
    expect(top.canReply(request), isTrue);
    await top.reply(
      request: request,
      response: ApprovalResponse('once'),
      id: const CommandId('cmd_deep'),
    );
    expect(server.replies, [reply]);
    // The server tells that it is settled.
    server.permissions.clear();
    await server.emit([
      (
        'permission.replied',
        {'sessionID': 'ses_deep', 'requestID': 'per_1', 'reply': 'once'},
      ),
    ]);
    await eventually(() => card(top) == null);
  });

  test(
    'a question form shows there too, and is never answered alone',
    () async {
      server.forms.add({
        'id': 'frm_1',
        'sessionID': 'ses_deep',
        'title': 'Pick one',
        'fields': [
          {'key': 'choice', 'type': 'boolean'},
        ],
      });
      final top = await watch(await connect(modes: {}), 'ses_top');
      final form = card(top, 'frm_1')!;
      expect(form.kind.known, InteractionKind.form);
      expect(form.owner, SessionOwner(ref('ses_deep'), origin: ref('ses_top')));
      expect(top.canReply(form), isTrue);
      await quiet();
      expect(server.replies, isEmpty);
    },
  );

  group('the main conversation\'s switch decides', () {
    test('on: answered once, whatever the sub-agents\' rules say', () async {
      server.rules.addAll({
        'ses_top': [allow],
        'ses_mid': [ask],
        'ses_deep': [ask],
      });
      server.permissions.add(waiting());
      final directory = await connect(modes: {}, ruled: true);
      await watch(directory, 'ses_top', ruled: true);
      await eventually(() => server.replies.isNotEmpty);
      await quiet();
      expect(server.replies, [reply]);
    });

    test('off: never, also from the sub-agent\'s own view with the one '
        'between closed', () async {
      server.rules.addAll({
        'ses_top': [ask],
        'ses_mid': [allow],
        'ses_deep': [allow],
      });
      final directory = await connect(modes: {}, ruled: true);
      final top = await watch(directory, 'ses_top', ruled: true);
      final deep = await watch(directory, 'ses_deep', ruled: true);
      expect(deep.unrestrictedState.inEffect, isTrue);
      server.permissions.add(waiting());
      await server.emit([('permission.asked', waiting())]);
      await eventually(() => card(top) != null && card(deep) != null);
      await quiet();
      expect(server.replies, isEmpty);
    });
  });

  group('where the rules cannot be read, the local mode', () {
    Future<SessionLiveHandle> open(Map<String, PermissionMode> modes) async {
      for (final id in server.parents.keys) {
        server.rules[id] = [unknown];
      }
      server.permissions.add(waiting());
      final directory = await connect(modes: modes, ruled: true);
      final top = await watch(directory, 'ses_top', ruled: true);
      expect(top.unrestrictedState.phase, SessionUnrestrictedPhase.unavailable);
      await eventually(() => card(top) != null);
      return top;
    }

    test('answers by the default', () async {
      await open({});
      await eventually(() => server.replies.isNotEmpty);
      expect(server.replies, [reply]);
    });

    for (final id in ['ses_deep', 'ses_mid', 'ses_top']) {
      test('waits for an explicit Ask of $id', () async {
        await open({id: PermissionMode.ask});
        await quiet();
        expect(server.replies, isEmpty);
      });
    }
  });

  group('a sub-agent\'s own view', () {
    test('waits for an explicit Ask of a main conversation that is not '
        'open', () async {
      server.permissions.add(waiting());
      final directory = await connect(modes: {'ses_top': PermissionMode.ask});
      final deep = await watch(directory, 'ses_deep');
      expect(card(deep), isNotNull);
      await quiet();
      expect(server.replies, isEmpty);
      // Nor does the conversation between them answer.
      final mid = await watch(directory, 'ses_mid');
      await eventually(() => card(mid) != null);
      await quiet();
      expect(server.replies, isEmpty);
    });

    test('answers by the default once the chain is known, and not while it '
        'is not', () async {
      server.permissions.add(waiting());
      server.unreadable.add('ses_mid');
      final directory = await connect(modes: {});
      final deep = await watch(directory, 'ses_deep');
      expect(card(deep), isNotNull);
      await quiet();
      expect(server.replies, isEmpty);

      server.unreadable.clear();
      final other = await connect(modes: {});
      await watch(other, 'ses_deep');
      await eventually(() => server.replies.isNotEmpty);
      expect(server.replies, [reply]);
    });
  });

  test('three open conversations of the tree send one reply', () async {
    final directory = await connect(modes: {});
    final handles = [
      for (final id in server.parents.keys) await watch(directory, id),
    ];
    server.permissions.add(waiting());
    await server.emit([('permission.asked', waiting())]);
    await eventually(() => handles.every((handle) => card(handle) != null));
    await eventually(() => server.replies.isNotEmpty);
    await quiet();
    expect(server.replies, [reply]);
  });

  test('one answered elsewhere leaves after the refused reply', () async {
    server
      ..permissions.add(waiting())
      ..replyStatus = 404;
    final top = await watch(await connect(), 'ses_top');
    final request = card(top)!;
    server.permissions.clear();
    await top.reply(
      request: request,
      response: ApprovalResponse('once'),
      id: const CommandId('cmd_late'),
    );
    await eventually(() => card(top) == null);
    expect(server.replies, [reply]);
  });

  test('one its policy marks as required is never answered alone', () async {
    server.permissions.add({
      ...waiting(),
      'metadata': {'required': true},
    });
    final top = await watch(await connect(modes: {}), 'ses_top');
    expect(card(top), isNotNull);
    await quiet();
    expect(server.replies, isEmpty);
  });

  test(
    'a direct sub-agent is answered though its link was forgotten',
    () async {
      final top = await watch(await connect(modes: {}), 'ses_top');
      // More links than are kept.
      await server.emit([
        for (var i = 0; i < 2100; i++)
          ('session.created', {'sessionID': 'ses_x$i', 'parentID': 'ses_y'}),
      ]);
      server.permissions.add(waiting('per_2', 'ses_mid'));
      await server.emit([('permission.asked', waiting('per_2', 'ses_mid'))]);
      await eventually(() => card(top, 'per_2') != null);
      await eventually(() => server.replies.isNotEmpty);
      expect(server.replies, ['api/session/ses_mid/permission/per_2/reply']);
    },
  );
}
