import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_opencode/harness_opencode.dart';
import 'package:test/test.dart';

import 'execution_replay_test.dart' show refOf;
import 'history_test_data.dart';
import 'interaction_test_data.dart';
import 'session_hydration_test.dart' show formRow;
import 'session_reader_test.dart' show TestTransport, response;
import 'support/stream_owner_harness.dart'
    show ScheduledRun, ScriptedConnection, capture;

/// A server with a tree of sessions, `ses_root` > `ses_kid` > `ses_grand`,
/// and what each one asks.
final class _Tree {
  _Tree({int maxChildren = 64}) {
    owner = OpenCodeStreamOwner(
      connection: connection,
      reader: OpenCodeSessionReader(transport, harness: historyHarness),
      store: store,
      harness: historyHarness,
      sourceVersion: '2.0.22',
      delay: (_) async {},
      schedule: (delay, run) {
        final timer = ScheduledRun(delay, run);
        timers.add(timer);
        return timer;
      },
      observeChildren: true,
      maxChildren: maxChildren,
    )..start();
    owner.updates.listen((update) {
      if (update case OpenCodeSessionUpdated(:final ref, :final state)) {
        if (state.interactions.isNotEmpty) shown.add(ref);
      }
    });
  }

  final parents = <String, String?>{
    'ses_root': null,
    'ses_kid': 'ses_root',
    'ses_grand': 'ses_kid',
  };

  /// The folder of a session that is not in `/w`.
  final folders = <String, String>{};
  final permissions = <Map<String, Object?>>[];
  final forms = <Map<String, Object?>>[];

  /// The answers other than 200, and those held, by path without its query.
  final statuses = <String, int>{};
  final gates = <String, Completer<void>>{};

  final paths = <String>[];
  final timers = <ScheduledRun>[];
  final shown = <SessionRef>{};
  final connection = ScriptedConnection();
  final store = SessionStore(maxSessions: 8);
  late final OpenCodeStreamOwner owner;
  int _event = 0;

  String _folder(String id) => folders[id] ?? '/w';

  Map<String, Object?> _record(String id) => {
    'id': id,
    'parentID': ?parents[id],
    'title': id,
    'projectID': 'prj_a',
    'location': {'directory': _folder(id)},
    'time': {'created': 1, 'updated': 1},
  };

  late final transport = TestTransport((request, _) async {
    final uri = Uri.parse(request.path);
    final path = uri.path;
    paths.add(path);
    List<Object?> asked(
      List<Map<String, Object?>> rows,
      bool Function(String) of,
    ) => [
      for (final row in rows)
        if (of(row['sessionID']! as String)) row,
    ];
    final directory = uri.queryParameters['location[directory]'];
    final segments = uri.pathSegments;
    final session = segments.length > 2 ? segments[2] : '';
    final body = switch (segments.last) {
      _ when uri.queryParameters['parentID'] != null => {
        'data': [
          for (final entry in parents.entries)
            if (entry.value == uri.queryParameters['parentID'])
              _record(entry.key),
        ],
      },
      _ when directory != null => {
        'location': {'directory': directory},
        'data': asked(
          segments.last == 'form' ? forms : permissions,
          (id) => _folder(id) == directory,
        ),
      },
      'active' => {'data': <String, Object?>{}},
      'inbox' => {'data': <Object?>[]},
      'message' => {
        'data': <Object?>[],
        'cursor': {'previous': null, 'next': null},
      },
      'permission' => {'data': asked(permissions, (id) => id == session)},
      'form' => {'data': asked(forms, (id) => id == session)},
      _ => parents.containsKey(session) ? {'data': _record(session)} : null,
    };
    final missing = segments.length > 2 && !parents.containsKey(session);
    await gates[path]?.future;
    return response(
      body,
      status:
          statuses[path] ??
          (missing && !{'active', 'request'}.contains(session) ? 404 : 200),
    );
  });

  Future<void> settle() async {
    for (var i = 0; i < 80; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  Future<void> open(Iterable<String> sessions, {int generation = 1}) async {
    for (final session in sessions) {
      owner.watch(refOf(session));
    }
    connection.connect(generation);
    await settle();
  }

  Future<void> send(String type, Map<String, Object?> data) async {
    connection.send([
      interactionFrame(type, data, id: 'evt_${++_event}', created: _event),
    ]);
    await settle();
  }

  Map<String, Object?> ask(String session, String id) => {
    'id': id,
    'sessionID': session,
    'action': 'read',
    'resources': ['src/file.txt'],
  };

  /// [session] asks now: the lists hold it and the event tells it.
  Future<void> asks(String session, String id) async {
    permissions.add(ask(session, id));
    await send('permission.asked', ask(session, id));
  }

  Future<void> replied(String session, String id) async {
    permissions.removeWhere((row) => row['id'] == id);
    await send('permission.replied', {
      'sessionID': session,
      'requestID': id,
      'reply': 'once',
    });
  }

  Future<void> created(String session, String parent) async {
    parents[session] = parent;
    await send('session.created', {'sessionID': session, 'parentID': parent});
  }

  SessionState state(String session) => store.read(refOf(session))!;

  List<(String, DomainOwner)> requests(String session) => [
    for (final request in state(session).interactions)
      (request.id.value, request.owner),
  ];

  List<SessionRef?> work(String session) => [
    for (final work in state(session).work) work.child,
  ];

  int reads(String path) => paths.where((read) => read == path).length;
  int records(String session) => reads('api/session/$session');
}

(String, DomainOwner) _request(String id, String asker, String origin) =>
    (id, SessionOwner(refOf(asker), origin: refOf(origin)));

/// The requests of sub-agents of sub-agents (#679).
void main() {
  final grand = [_request('per_g', 'ses_grand', 'ses_root')];

  group('a request pending before connecting', () {
    test('shows in the root, which counts only its own children', () async {
      final tree = _Tree();
      tree.permissions.add(tree.ask('ses_grand', 'per_g'));
      await tree.open(['ses_root']);
      expect(tree.requests('ses_root'), grand);
      expect(tree.work('ses_root'), [refOf('ses_kid')]);
      expect(tree.records('ses_grand'), 1);
      expect(tree.records('ses_kid'), 0, reason: 'the listing told it');
      expect(tree.owner.childrenOf(refOf('ses_root')), {
        refOf('ses_kid'),
        refOf('ses_grand'),
      });
      expect(tree.owner.pathTo(refOf('ses_grand'), refOf('ses_root')), [
        refOf('ses_grand'),
        refOf('ses_kid'),
        refOf('ses_root'),
      ]);
      expect(tree.timers.where((timer) => timer.isActive), isEmpty);
    });

    test('is a question form too', () async {
      final tree = _Tree();
      tree.forms.add(formRow(session: 'ses_grand'));
      await tree.open(['ses_root']);
      expect(tree.requests('ses_root'), [
        _request('frm_a', 'ses_grand', 'ses_root'),
      ]);
    });

    test('in a worktree shows also, and in the conversation\'s folder below a '
        'moved child', () async {
      final below = _Tree()..folders['ses_kid'] = '/tree';
      below.permissions.add(below.ask('ses_grand', 'per_g'));
      await below.open(['ses_root']);
      expect(below.requests('ses_root'), grand);
      expect(below.records('ses_root'), 2, reason: 'one more read');

      final tree = _Tree()..folders['ses_kid'] = '/tree';
      tree.folders['ses_grand'] = '/tree';
      tree.permissions.add(tree.ask('ses_grand', 'per_g'));
      await tree.open(['ses_root']);
      expect(tree.requests('ses_root'), grand);
      // A re-read keeps it, and one that fails too.
      tree.statuses['api/permission/request'] = 500;
      tree.owner.refresh(refOf('ses_root'));
      await tree.settle();
      expect(tree.requests('ses_root'), grand);
    });
  });

  test('a live request shows and leaves without reading a record', () async {
    final tree = _Tree()..parents.removeWhere((id, _) => id != 'ses_root');
    await tree.open(['ses_root']);
    await tree.created('ses_kid', 'ses_root');
    await tree.created('ses_grand', 'ses_kid');
    tree.paths.clear();
    await tree.asks('ses_grand', 'per_g');
    expect(tree.requests('ses_root'), grand);
    await tree.replied('ses_grand', 'per_g');
    expect(tree.requests('ses_root'), isEmpty);
    expect(tree.paths, isEmpty);
    // What it runs is no work of the root.
    final work = tree.work('ses_root');
    tree.connection.send([
      interactionFrame('session.execution.started', {'sessionID': 'ses_grand'}),
    ]);
    await tree.settle();
    expect(tree.work('ses_root'), work);
  });

  test('one created before connecting is placed once', () async {
    final tree = _Tree();
    await tree.open(['ses_root']);
    expect(tree.records('ses_grand'), 0);
    tree.paths.clear();
    await tree.asks('ses_grand', 'per_g');
    expect(tree.requests('ses_root'), grand);
    expect(tree.records('ses_grand'), 1);
    expect(tree.records('ses_root'), 1, reason: 'one re-read');
    await tree.asks('ses_grand', 'per_h');
    expect(tree.requests('ses_root'), [
      ...grand,
      _request('per_h', 'ses_grand', 'ses_root'),
    ]);
    expect(tree.records('ses_grand'), 1);
    expect(tree.records('ses_root'), 1);
  });

  test('eight levels show; more, a cycle and a fork do not', () async {
    final tree = _Tree();
    var parent = 'ses_root';
    for (var level = 1; level <= 9; level++) {
      tree.parents['ses_l$level'] = parent;
      parent = 'ses_l$level';
    }
    tree.parents.addAll({'ses_x': 'ses_y', 'ses_y': 'ses_x', 'ses_fork': null});
    for (final id in ['l8', 'l9', 'x', 'fork']) {
      tree.permissions.add(tree.ask('ses_$id', 'per_$id'));
    }
    await tree.open(['ses_root']);
    expect(tree.requests('ses_root'), [
      _request('per_l8', 'ses_l8', 'ses_root'),
    ]);
    await tree.asks('ses_x', 'per_x2');
    expect(tree.requests('ses_root'), hasLength(1));
  });

  test('another tree is read once and shows nothing', () async {
    final tree = _Tree()..parents['ses_other'] = null;
    await tree.open(['ses_root']);
    await tree.asks('ses_other', 'per_1');
    await tree.asks('ses_other', 'per_2');
    expect(tree.records('ses_other'), 1);
    expect(tree.requests('ses_root'), isEmpty);
  });

  test('a conversation without sub-agents reads nothing more', () async {
    final tree = _Tree()
      ..parents.removeWhere((id, _) => id != 'ses_root')
      ..parents['ses_other'] = null;
    await tree.open(['ses_root']);
    await tree.asks('ses_other', 'per_1');
    expect(tree.records('ses_other'), 0);
    expect(tree.reads('api/permission/request'), 0);
  });

  test('every open conversation above shows it, and one reply clears '
      'them', () async {
    final tree = _Tree();
    tree.permissions.add(tree.ask('ses_grand', 'per_g'));
    await tree.open(['ses_root', 'ses_kid']);
    expect(tree.requests('ses_root'), grand);
    expect(tree.requests('ses_kid'), [
      _request('per_g', 'ses_grand', 'ses_kid'),
    ]);
    await tree.replied('ses_grand', 'per_g');
    expect(tree.requests('ses_root'), isEmpty);
    expect(tree.requests('ses_kid'), isEmpty);
  });

  test('a re-read keeps it, takes no child\'s place and drops it once '
      'answered', () async {
    final tree = _Tree(maxChildren: 1);
    tree.permissions.add(tree.ask('ses_grand', 'per_g'));
    await tree.open(['ses_root']);
    for (var i = 0; i < 2; i++) {
      tree.owner.refresh(refOf('ses_root'));
      await tree.settle();
      expect(tree.requests('ses_root'), grand);
      expect(tree.work('ses_root'), [refOf('ses_kid')]);
    }
    // Its own list fails: what was known stays.
    tree.statuses['api/session/ses_grand/permission'] = 500;
    tree.owner.refresh(refOf('ses_root'));
    await tree.settle();
    expect(tree.requests('ses_root'), grand);
    tree.statuses.clear();
    // Answered while the stream was down.
    tree.permissions.clear();
    tree.connection.drop();
    await tree.open(const [], generation: 2);
    expect(tree.requests('ses_root'), isEmpty);
  });

  test('a location list that fails or never ends hides nothing else', () async {
    final tree = _Tree();
    tree.permissions.addAll([
      tree.ask('ses_kid', 'per_k'),
      tree.ask('ses_grand', 'per_g'),
    ]);
    final gate = tree.gates['api/permission/request'] = Completer<void>();
    await tree.open(['ses_root']);
    expect(tree.owner.connectionKind, ConnectionKind.live);
    expect(
      tree.state('ses_root').connection.kind.known,
      isNot(ConnectionKind.live),
    );
    final limit = tree.timers.singleWhere((timer) => timer.isActive);
    expect(limit.delay, const Duration(seconds: 5));
    limit.fire();
    await tree.settle();
    expect(tree.state('ses_root').connection.kind.known, ConnectionKind.live);
    expect(tree.requests('ses_root'), [
      _request('per_k', 'ses_kid', 'ses_root'),
    ]);
    // Its next request is found by its event, with the one before, once the
    // re-read stops waiting for the list too.
    await tree.asks('ses_grand', 'per_h');
    tree.timers.singleWhere((timer) => timer.isActive).fire();
    await tree.settle();
    expect(tree.requests('ses_root'), hasLength(3));
    gate.complete();
    await tree.settle();
  });

  test('one settled while the conversation is read is not shown', () async {
    final tree = _Tree();
    tree.permissions.add(tree.ask('ses_grand', 'per_g'));
    final gate = tree.gates['api/session/ses_grand/permission'] =
        Completer<void>();
    await tree.open(['ses_root']);
    await tree.replied('ses_grand', 'per_g');
    gate.complete();
    await tree.settle();
    expect(tree.requests('ses_root'), isEmpty);
  });

  test(
    'a child deleted during the first read takes what is below it',
    () async {
      final tree = _Tree();
      tree.permissions.add(tree.ask('ses_grand', 'per_g'));
      final gate = tree.gates['api/session/ses_grand/permission'] =
          Completer<void>();
      await tree.open(['ses_root']);
      tree.parents.remove('ses_kid');
      await tree.send('session.deleted', {'sessionID': 'ses_kid'});
      gate.complete();
      await tree.settle();
      expect(tree.requests('ses_root'), isEmpty);
      expect(tree.work('ses_root'), isEmpty);
    },
  );

  test('a deleted deeper sub-agent leaves with its request', () async {
    final tree = _Tree();
    tree.permissions.add(tree.ask('ses_grand', 'per_g'));
    await tree.open(['ses_root']);
    expect(tree.requests('ses_root'), grand);
    tree.parents.remove('ses_grand');
    tree.permissions.clear();
    await tree.send('session.deleted', {'sessionID': 'ses_grand'});
    expect(tree.requests('ses_root'), isEmpty);
  });

  test('a read of the chain goes on for whoever still waits', () async {
    final tree = _Tree()..parents['ses_great'] = 'ses_grand';
    tree.permissions.add(tree.ask('ses_great', 'per_d'));
    final gate = tree.gates['api/session/ses_great'] = Completer<void>();
    await tree.open(['ses_root', 'ses_kid']);
    expect(tree.records('ses_great'), 1);
    tree.owner.unwatch(refOf('ses_kid'));
    await tree.settle();
    gate.complete();
    await tree.settle();
    expect(tree.requests('ses_root'), [
      _request('per_d', 'ses_great', 'ses_root'),
    ]);
    expect(tree.records('ses_great'), 1);
  });

  test('a sub-agent\'s own view learns the conversations above it', () async {
    final tree = _Tree();
    await tree.open(['ses_grand']);
    final grand = refOf('ses_grand');
    expect(tree.owner.pathTo(grand, refOf('ses_root')), hasLength(3));
    expect(tree.owner.knownRoot(refOf('ses_root')), isTrue);

    final failing = _Tree()..statuses['api/session/ses_kid'] = 500;
    await failing.open(['ses_grand']);
    expect(
      failing.state('ses_grand').connection.kind.known,
      ConnectionKind.live,
    );
    expect(failing.owner.knownParent(grand), refOf('ses_kid'));
    expect(failing.owner.knownRoot(refOf('ses_kid')), isFalse);
  });

  test('a nested run of a real server reaches its root', () async {
    final run = capture('d/foreground-nested.json');
    final root = (run['summary']! as Map)['rootSessionID'] as String;
    final tree = _Tree()..parents.clear();
    tree.parents[root] = null;
    await tree.open([root]);
    String? deepest;
    for (final frame in (run['events']! as List).cast<Map<String, Object?>>()) {
      final event = (frame['event'] ?? frame) as Map<String, Object?>;
      if (event['type'] != 'session.created') continue;
      final data = event['data']! as Map<String, Object?>;
      final parent = data['parentID'];
      if (parent is! String) continue;
      final session = data['sessionID']! as String;
      if (parent != root) deepest = session;
      tree.parents[session] = parent;
      tree.connection.send([event]);
      await tree.settle();
    }
    expect(deepest, isNotNull);
    await tree.asks(deepest!, 'per_deep');
    expect(tree.requests(root), [_request('per_deep', deepest, root)]);
    expect(tree.records(deepest), 0);
  });
}
