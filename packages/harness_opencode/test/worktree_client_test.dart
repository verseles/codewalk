import 'dart:async';
import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_net/codewalk_net.dart';
import 'package:harness_opencode/harness_opencode.dart';
import 'package:test/test.dart';

final class _Transport implements EndpointHttpTransport {
  _Transport(this.handle);
  final FutureOr<(int, Object?)> Function(TransportRequest) handle;
  final requests = <TransportRequest>[];
  @override
  Uri endpoint = Uri.parse('http://127.0.0.1/');
  @override
  bool isClosed = false;
  @override
  Future<TransportResponse> send(
    TransportRequest request, {
    RequestCancellation? cancellation,
  }) async {
    requests.add(request);
    final (status, body) = await handle(request);
    return TransportResponse(
      statusCode: status,
      headers: const {
        'content-type': ['application/json'],
      },
      body: status == 204
          ? const Stream.empty()
          : Stream.value(utf8.encode(jsonEncode(body))),
      cancel: () {},
    );
  }

  @override
  void close() => isClosed = true;
}

void main() {
  Map<String, Object?> at(String directory, Object? data) => {
    'location': {'directory': directory},
    'data': data,
  };
  Map<String, Object?> location(
    String directory, {
    String? root,
    String? origin,
  }) => {
    'directory': directory,
    'project': {
      'id': 'p1',
      'directory': root ?? directory,
      'canonical': origin ?? root ?? directory,
    },
  };
  String? query(TransportRequest request, String key) =>
      Uri.parse(request.path).queryParameters[key];

  group('a checkout', () {
    late List<Object?> states;
    late List<int> waits;
    Future<(CheckoutInfo, _Transport)> read(
      Map<String, Object?> place, {
      String directory = '/repo',
    }) async {
      waits = [];
      final transport = _Transport((request) {
        expect(query(request, 'location[directory]'), directory);
        if (request.path.startsWith('api/location')) return (200, place);
        final state = states.length > 1 ? states.removeAt(0) : states.first;
        return (200, at(directory, state));
      });
      final client = OpenCodeWorktreeClient(
        transport,
        wait: (delay) async => waits.add(delay.inSeconds),
      );
      addTearDown(client.dispose);
      return (await client.checkout(directory), transport);
    }

    const git = {
      'provider': 'git',
      'branch': {'current': 'main', 'default': 'main'},
    };
    const loading = {'branch': <String, Object?>{}};

    test('at the top of a repository can start worktrees', () async {
      states = [git];
      final (info, _) = await read(location('/repo'));
      expect(info.startsWorktrees, isTrue);
      expect(info.isWorktree, isFalse);
      expect(info.branch, 'main');
      expect(waits, isEmpty);
    });

    test('still loading is read again before it counts as none', () async {
      states = [loading, git];
      final (info, _) = await read(location('/repo'));
      expect(info.repository, isTrue);
      expect(waits, [1]);
      states = [loading];
      final (plain, _) = await read(location('/repo'));
      expect(plain.repository, isFalse);
      expect(waits, [1, 3]);
    });

    test('a subfolder and a worktree are told apart', () async {
      states = [git];
      final (sub, _) = await read(
        location('/repo/sub', root: '/repo'),
        directory: '/repo/sub',
      );
      expect(sub.startsWorktrees, isFalse);
      states = [
        {'provider': 'git', 'branch': <String, Object?>{}},
      ];
      final (tree, _) = await read(
        location('/data/tree', origin: '/repo'),
        directory: '/data/tree',
      );
      expect(tree.isWorktree, isTrue);
      expect(tree.origin, '/repo');
      expect(tree.branch, isNull);
    });
  });

  test('branches come with a suggestion, or without one', () async {
    var base = (200, at('/repo', {'name': 'main', 'ref': 'refs/heads/main'}));
    final transport = _Transport(
      (request) => request.path.startsWith('api/vcs/base')
          ? base
          : (200, at('/repo', ['main', 'feature/x'])),
    );
    final client = OpenCodeWorktreeClient(transport);
    addTearDown(client.dispose);
    final choices = await client.branches('/repo');
    expect(choices.base, 'main');
    expect(choices.branches, ['main', 'feature/x']);
    base = (503, const {});
    expect((await client.branches('/repo')).base, isNull);
    transport.requests.clear();
    final found = await client.branches('/repo', search: ' FEAT ');
    expect(found.branches, ['feature/x']);
    expect(query(transport.requests.single, 'search'), isNull);
    expect(query(transport.requests.single, 'limit'), '50');
  });

  test(
    'more branches than a page are searched for on the server too',
    () async {
      final client = OpenCodeWorktreeClient(
        _Transport(
          (request) => (
            200,
            at(
              '/repo',
              query(request, 'search') == 'fix'
                  ? ['old-fix', 'fix/0']
                  : [for (var i = 0; i < 50; i++) 'fix/$i'],
            ),
          ),
        ),
      );
      addTearDown(client.dispose);
      final found = (await client.branches('/repo', search: 'fix')).branches;
      expect(found, hasLength(51));
      expect(found.last, 'old-fix');
    },
  );

  test('only the worktrees the server made can be removed', () async {
    final client = OpenCodeWorktreeClient(
      _Transport(
        (_) => (
          200,
          [
            {'directory': '/data/one', 'strategy': 'git'},
            {'directory': '/repo'},
          ],
        ),
      ),
    );
    addTearDown(client.dispose);
    expect(await client.list('p1'), const [
      Worktree(directory: '/data/one', removable: true),
      Worktree(directory: '/repo', removable: false),
    ]);
  });

  group('creating', () {
    Future<(WorktreeCreation, _Transport)> create(
      FutureOr<(int, Object?)> Function(TransportRequest) handle,
    ) async {
      final transport = _Transport(handle);
      final result =
          await OpenCodeWorktreeClient(
            transport,
            createDeadline: const Duration(milliseconds: 100),
          ).create(
            projectId: 'p1',
            from: '/repo',
            name: 'x-abc123',
            branch: 'feature/x',
          );
      return (result, transport);
    }

    test('sends the chosen start once and tells the folder', () async {
      final (result, transport) = await create(
        (_) => (200, {'directory': '/data/x-abc123-2'}),
      );
      expect(result.outcome, WorktreeOutcome.done);
      expect(result.directory, '/data/x-abc123-2');
      expect(jsonDecode(utf8.decode(transport.requests.single.body!)), {
        'projectID': 'p1',
        'from': '/repo',
        'name': 'x-abc123',
        'branch': 'feature/x',
      });
    });

    test(
      'a refusal carries the reason, a lost answer proves nothing',
      () async {
        final (refused, _) = await create(
          (_) => (
            400,
            {
              'name': 'WorktreeError',
              'data': {'message': 'fatal: no such branch'},
            },
          ),
        );
        expect(refused.outcome, WorktreeOutcome.refused);
        expect(refused.reason, 'fatal: no such branch');
        for (final handle
            in <FutureOr<(int, Object?)> Function(TransportRequest)>[
              (_) => (500, const {}),
              (_) => (200, const {}),
              (_) => Completer<(int, Object?)>().future,
            ]) {
          final (lost, transport) = await create(handle);
          expect(lost.outcome, WorktreeOutcome.uncertain);
          expect(transport.requests, hasLength(1));
        }
      },
    );
  });

  test('removing says when only force would do, and never adds it', () async {
    final transport = _Transport(
      (request) =>
          (jsonDecode(utf8.decode(request.body!)) as Map)['force'] == true
          ? (204, null)
          : (
              400,
              {
                'name': 'WorktreeError',
                'data': {'message': 'has changes', 'forceRequired': true},
              },
            ),
    );
    final client = OpenCodeWorktreeClient(transport);
    final kept = await client.remove(
      projectId: 'p1',
      directory: '/data/one',
      force: false,
    );
    expect(kept.outcome, WorktreeOutcome.refused);
    expect(kept.needsForce, isTrue);
    expect(kept.reason, 'has changes');
    expect(transport.requests, hasLength(1));
    final gone = await client.remove(
      projectId: 'p1',
      directory: '/data/one',
      force: true,
    );
    expect(gone.outcome, WorktreeOutcome.done);
    expect(transport.requests.last.method, 'DELETE');
  });

  test('its use counts the conversations and sees a sub-agent run', () async {
    Map<String, Object?> row(String id, [String? parent]) => {
      'id': id,
      'parentID': ?parent,
      'location': {'directory': '/data/one'},
    };
    var active = <String, Object?>{};
    var rows = [row('ses_a'), row('ses_b', 'ses_a')];
    final client = OpenCodeWorktreeClient(
      _Transport(
        (request) => (
          200,
          request.path.startsWith('api/vcs')
              ? at('/data/one', {
                  'provider': 'git',
                  'branch': <String, Object?>{},
                })
              : request.path == 'api/session/active'
              ? {'data': active}
              : {'data': rows},
        ),
      ),
    );
    var use = await client.use('/data/one');
    expect(
      (use.conversations, use.complete, use.running, use.branch),
      (1, true, false, null),
    );
    active = {
      'ses_b': {'type': 'running'},
    };
    use = await client.use('/data/one');
    expect(use.running, isTrue);
    // With more than one page, a turn elsewhere cannot be told apart.
    active = {
      'ses_z': {'type': 'running'},
    };
    rows = [for (var i = 0; i < 200; i++) row('ses_$i')];
    use = await client.use('/data/one');
    expect((use.complete, use.running), (false, null));
  });
}
