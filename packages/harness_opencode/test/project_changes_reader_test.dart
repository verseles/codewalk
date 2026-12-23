import 'dart:async';
import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_net/codewalk_net.dart';
import 'package:harness_opencode/harness_opencode.dart';
import 'package:test/test.dart';

typedef Answer = ({int status, Object? body});

Answer ok(Object? body) => (status: 200, body: body);

/// What a server says when its version control refuses.
const refused = (
  status: 503,
  body: {'_tag': 'ServiceUnavailableError', 'service': 'vcs'},
);

/// A server with one folder. Each route gives its answers in order and then
/// repeats the last one.
final class FakeVcs implements EndpointHttpTransport {
  FakeVcs({this.directory = '/work/app', String? checkout}) {
    routes['location'] = [
      ok({
        'directory': directory,
        'project': {'id': 'p', 'directory': checkout ?? directory},
      }),
    ];
    names([git(current: 'feature', main: 'main')]);
    base([refused]);
    status([[]]);
    diff([[]]);
  }

  final String directory;
  final routes = <String, List<Answer>>{};
  final asked = <Uri>[];
  Future<void>? held;

  Answer _data(Object? data) => data is Answer
      ? data
      : ok({
          'location': {'directory': directory},
          'data': data,
        });
  void names(List<Object?> answers) =>
      routes['vcs'] = answers.map(_data).toList();
  void base(List<Object?> answers) =>
      routes['base'] = answers.map(_data).toList();
  void status(List<Object?> answers) =>
      routes['status'] = answers.map(_data).toList();
  void diff(List<Object?> answers) =>
      routes['diff'] = answers.map(_data).toList();

  /// The routes asked, without the ones that name things.
  List<String> get reads => [
    for (final uri in asked)
      if (uri.pathSegments.last case final name
          when name == 'status' || name == 'diff')
        name,
  ];
  Map<String, String> get lastQuery => asked.last.queryParameters;

  @override
  Uri endpoint = Uri.parse('http://127.0.0.1/proxy/');
  @override
  bool isClosed = false;
  @override
  Future<TransportResponse> send(
    TransportRequest request, {
    RequestCancellation? cancellation,
  }) async {
    final uri = Uri.parse(request.path);
    asked.add(uri);
    await held;
    final answers = routes[uri.pathSegments.last]!;
    final answer = answers.length > 1 ? answers.removeAt(0) : answers.single;
    return TransportResponse(
      statusCode: answer.status,
      headers: const {
        'content-type': ['application/json; charset=utf-8'],
      },
      body: Stream.value(utf8.encode(jsonEncode(answer.body))),
      cancel: () {},
    );
  }

  @override
  void close() => isClosed = true;
}

Map<String, Object?> git({String? current, String? main}) => {
  'provider': 'git',
  'branch': {'current': ?current, 'default': ?main},
};

/// What a server answers for a folder without version control, or right after
/// the folder loaded.
const unknown = {'branch': <String, Object?>{}};

Map<String, Object?> row(
  String file, {
  String? patch,
  int additions = 1,
  int deletions = 0,
  String status = 'modified',
}) => {
  'file': file,
  'patch': ?patch,
  'additions': additions,
  'deletions': deletions,
  'status': status,
};

const patch = 'diff --git a/a.txt b/a.txt\n@@ -1 +1 @@\n-a\n+b\n';

OpenCodeProjectChangesReader readerOf(
  FakeVcs server, {
  int maxBodyBytes = 1 << 20,
}) {
  final reader = OpenCodeProjectChangesReader(
    server,
    readyDelay: const Duration(milliseconds: 5),
    maxBodyBytes: maxBodyBytes,
  );
  addTearDown(reader.dispose);
  return reader;
}

Future<ChangeSet> read(
  FakeVcs server, {
  ChangeScope scope = ChangeScope.uncommitted,
  bool patches = false,
}) => readerOf(
  server,
).read(directory: server.directory, scope: scope, patches: patches);

Matcher fails(OpenCodeSessionReadFailure kind) => throwsA(
  isA<OpenCodeSessionReadException>().having((e) => e.failure, 'failure', kind),
);

void main() {
  test('the uncommitted list is read without its diffs', () async {
    final server = FakeVcs()
      ..status([
        [
          row('b.txt', additions: 2, deletions: 1),
          row('a.txt', status: 'added'),
          row('c.txt', additions: 0, deletions: 3, status: 'deleted'),
          row('d.txt', status: 'renamed'),
        ],
      ]);
    final set = await read(server);
    expect(server.asked.map((uri) => uri.path), [
      'api/location',
      'api/vcs',
      'api/vcs/status',
    ]);
    expect(server.asked.map((uri) => uri.queryParameters), [
      for (var i = 0; i < 3; i++) {'location[directory]': '/work/app'},
    ]);
    // In the server's order.
    expect(
      [
        for (final file in set.files)
          (file.path, file.kind.value, file.additions, file.deletions),
      ],
      [
        ('b.txt', 'modified', 2, 1),
        ('a.txt', 'added', 1, 0),
        ('c.txt', 'deleted', 0, 3),
        ('d.txt', 'renamed', 1, 0),
      ],
    );
    expect(set.files.last.kind.isKnown, isFalse);
    expect(set.files.first.patch, isNull);
    expect(set.patches, isFalse);
    expect((set.branch, set.base, set.gap), ('feature', null, null));
  });

  test('the uncommitted diffs come whole, with three lines around', () async {
    final server = FakeVcs()
      ..diff([
        [row('a.txt', patch: patch)],
      ]);
    final set = await read(server, patches: true);
    expect(server.reads, ['diff']);
    expect(server.lastQuery, {
      'location[directory]': '/work/app',
      'mode': 'working',
      'context': '3',
    });
    expect(set.patches, isTrue);
    expect(set.files.single.patch, patch);
  });

  test('a branch compares with the base the server names', () async {
    final server = FakeVcs()
      ..base([
        {'name': 'main', 'ref': 'refs/remotes/origin/main', 'source': 'x'},
      ])
      ..diff([
        [row('a.txt', patch: patch)],
      ]);
    final set = await read(server, scope: ChangeScope.branch);
    expect(server.lastQuery, {
      'location[directory]': '/work/app',
      'mode': 'branch',
      'context': '3',
      'base': 'refs/remotes/origin/main',
    });
    expect((set.patches, set.branch, set.base), (true, 'feature', 'main'));
  });

  test('a branch without a base to name is compared all the same', () async {
    // 503 for a branch made with `git checkout -b`, null without a commit.
    for (final base in [refused, null]) {
      final server = FakeVcs()
        ..names([git(current: 'feature', main: 'trunk')])
        ..base([base])
        ..diff([
          [row('a.txt', patch: patch)],
        ]);
      final set = await read(server, scope: ChangeScope.branch);
      expect(server.lastQuery.containsKey('base'), isFalse);
      expect((set.files.length, set.base), (1, 'trunk'));
    }
  });

  test('a branch that cannot be compared says so', () async {
    final server = FakeVcs()
      ..names([git(current: 'work')])
      ..diff([refused]);
    final set = await read(server, scope: ChangeScope.branch);
    expect((set.gap, set.branch, set.base), (ChangesGap.noBase, 'work', null));
    // Also before the server knows the folder's version control.
    server.names([unknown]);
    final early = await read(server, scope: ChangeScope.branch);
    expect(early.gap, ChangesGap.noBase);
    // The default branch is no base when nothing was compared with it.
    server.names([git(current: 'work', main: 'trunk')]);
    final alone = await read(server, scope: ChangeScope.branch);
    expect((alone.gap, alone.base), (ChangesGap.noBase, null));
    // With a base sent, the same answer is a failed read.
    server.base([
      {'name': 'main', 'ref': 'origin/main'},
    ]);
    await expectLater(
      read(server, scope: ChangeScope.branch),
      fails(OpenCodeSessionReadFailure.unavailable),
    );
    server.base([refused]);
    // The same answer for uncommitted changes is a failed read.
    await expectLater(
      read(server, patches: true),
      fails(OpenCodeSessionReadFailure.unavailable),
    );
    // And so is another one for a branch.
    server
      ..names([git(current: 'work')])
      ..diff([(status: 502, body: 'x')]);
    await expectLater(
      read(server, scope: ChangeScope.branch),
      fails(OpenCodeSessionReadFailure.unavailable),
    );
    server.base([(status: 401, body: 'x')]);
    await expectLater(
      read(server, scope: ChangeScope.branch),
      fails(OpenCodeSessionReadFailure.authenticationRequired),
    );
  });

  test('an empty status is confirmed by the diff', () async {
    final clean = FakeVcs();
    final set = await read(clean);
    expect(clean.reads, ['status', 'diff']);
    expect((set.files.length, set.patches, set.gap), (0, true, null));
    // A status that failed answers an empty list; the diff fails.
    await expectLater(
      read(FakeVcs()..diff([refused])),
      fails(OpenCodeSessionReadFailure.unavailable),
    );
  });

  test('names that come late are read again', () async {
    // The files were listed at once: nothing waits.
    final listed = FakeVcs()
      ..names([unknown, git(current: 'feature', main: 'main')])
      ..status([
        [row('a.txt')],
      ]);
    final set = await read(listed);
    expect((set.files.length, set.branch, set.gap), (1, 'feature', null));
    expect(listed.reads, ['status']);
    // Nothing was: the answers may be empty for the same reason.
    final empty = FakeVcs()
      ..names([unknown, git(current: 'feature')])
      ..status([
        [],
        [row('a.txt')],
      ]);
    final late = await read(empty);
    expect((late.files.length, late.gap), (1, null));
    expect(empty.reads, ['status', 'diff', 'status']);
  });

  test('a project without version control', () async {
    for (final scope in ChangeScope.values) {
      final server = FakeVcs()
        ..names([unknown])
        ..base([null]);
      final set = await read(server, scope: scope);
      expect(set.gap, ChangesGap.noVersionControl);
      expect(set.files, isEmpty);
    }
  });

  group('paths', () {
    Future<List<(String, bool)>> paths(
      FakeVcs server,
      List<String> files,
    ) async {
      server.status([files.map(row).toList()]);
      final set = await read(server);
      return [for (final file in set.files) (file.path, file.inProject)];
    }

    test('are relative to a folder below the checkout', () async {
      final server = FakeVcs(
        directory: '/work/app/lib/src/',
        checkout: '/work/app',
      );
      expect(
        await paths(server, ['lib/src/a b/ü.dart', 'lib/src/x', 'lib/other']),
        [('a b/ü.dart', true), ('x', true), ('lib/other', false)],
      );
      // The checkout is asked for once.
      final reader = readerOf(server);
      for (var i = 0; i < 2; i++) {
        await reader.read(
          directory: server.directory,
          scope: ChangeScope.uncommitted,
          patches: false,
        );
      }
      expect(
        server.asked.where((uri) => uri.path == 'api/location'),
        hasLength(2),
      );
    });

    test('of a Windows folder take either separator and case', () async {
      final server = FakeVcs(
        directory: r'C:\Work\App\Lib',
        checkout: 'c:/work/app',
      );
      expect(await paths(server, ['lib/a.dart', 'lib/b/c.dart']), [
        ('a.dart', true),
        ('b/c.dart', true),
      ]);
    });

    test('of a folder not below its checkout stay as git tells them', () async {
      for (final checkout in ['/work/application', '/other', r'C:\work\app']) {
        final server = FakeVcs(checkout: checkout);
        expect(await paths(server, ['a.dart']), [
          ('a.dart', false),
        ], reason: checkout);
      }
      // Neither is anything opened when the checkout is not known.
      final silent = FakeVcs()..routes['location'] = [(status: 500, body: 'x')];
      expect(await paths(silent, ['a.dart']), [('a.dart', false)]);
    });

    test('that are no project file are not opened', () async {
      expect(await paths(FakeVcs(), ['a\nb', '../x', 'ok']), [
        ('a\nb', false),
        ('../x', false),
        ('ok', true),
      ]);
    });
  });

  group('rows', () {
    Future<FileChange> one(Map<String, Object?> value) async {
      final set = await read(
        FakeVcs()..diff([
          [value],
        ]),
        patches: true,
      );
      return set.files.single;
    }

    test('lose the colors git was told to use', () async {
      // Recorded from OpenCode 2.0.20 with `color.ui=always`.
      const colored =
          '\x1B[1mdiff --git a/f.txt b/f.txt\x1B[m\n'
          '\x1B[1mindex 8a1218a..caecb17 100644\x1B[m\n'
          '\x1B[1m--- a/f.txt\x1B[m\n\x1B[1m+++ b/f.txt\x1B[m\n'
          '\x1B[36m@@ -1,2 +1,2 @@\x1B[m\n 3\x1B[m\n'
          '\x1B[31m-a\x1B[m\r\n\x1B[32m+\x1B[m\x1B[32mb\x1B[m\r\n';
      final change = await one(row('f.txt', patch: colored));
      final section = FileDiff.parse(change.patch!).sections.single;
      expect(section.lines.map((line) => line.text), [
        '3',
        'a\u240D',
        'b\u240D',
      ]);
    });

    test('keep the escapes a plain diff has in its lines', () async {
      const plain =
          'diff --git a/f.sh b/f.sh\n@@ -1 +1 @@\n'
          '-echo a\n+echo \x1B[31ma\x1B[0m\n';
      final change = await one(row('f.sh', patch: plain));
      expect(change.patch, plain);
    });

    test('with a bare header have no diff to show', () async {
      String bare(String name) =>
          'Index: $name\n${'=' * 67}\n--- $name\t\n+++ $name\t\n';
      final large = await one(
        row('big.txt', patch: bare('big.txt'), additions: 900000),
      );
      expect((large.patch, large.folder), (null, false));
      final folder = await one(
        row('inner/', patch: bare('inner/'), additions: 0, status: 'added'),
      );
      expect(
        (folder.patch, folder.folder, folder.path),
        (null, true, 'inner/'),
      );
      // Other marks inside a line are no content.
      final named = await one(
        row('x', patch: bare('Submodule @@ diff --git ')),
      );
      expect(named.patch, isNull);
    });

    test('that only say more files changed are skipped', () async {
      final set = await read(
        FakeVcs()..diff([
          [
            row('a.txt', patch: patch),
            {...row('...', patch: ''), 'more': true},
          ],
        ]),
        patches: true,
      );
      expect(set.files.single.path, 'a.txt');
    });

    test('that are malformed fail the read', () async {
      for (final (key, value) in <(String, Object?)>[
        ('file', ''),
        ('file', 3),
        ('status', null),
        ('status', ''),
        ('patch', 3),
        ('additions', -1),
        ('additions', '1'),
        ('deletions', null),
      ]) {
        await expectLater(
          one({...row('a.txt', patch: patch), key: value}),
          fails(OpenCodeSessionReadFailure.incompatibleResponse),
          reason: '$key $value',
        );
      }
      await expectLater(
        read(FakeVcs()..status(['x'])),
        fails(OpenCodeSessionReadFailure.incompatibleResponse),
      );
    });
  });

  test('an answer of another folder is refused', () async {
    final server = FakeVcs()
      ..routes['status'] = [
        ok({
          'location': {'directory': '/other'},
          'data': <Object?>[],
        }),
      ];
    await expectLater(
      read(server),
      fails(OpenCodeSessionReadFailure.incompatibleResponse),
    );
  });

  test('a diff over the limit fails, and the list still reads', () async {
    final server = FakeVcs()
      ..status([
        [row('a.txt')],
      ])
      ..diff([
        [row('a.txt', patch: '$patch${'x' * 4000}')],
      ]);
    final reader = readerOf(server, maxBodyBytes: 2000);
    Future<ChangeSet> ask({required bool patches}) => reader.read(
      directory: server.directory,
      scope: ChangeScope.uncommitted,
      patches: patches,
    );
    await expectLater(
      ask(patches: true),
      fails(OpenCodeSessionReadFailure.bodyTooLarge),
    );
    expect((await ask(patches: false)).files, hasLength(1));
  });

  test('cancelling or disposing ends a read, also while it waits', () async {
    final server = FakeVcs()..held = Completer<void>().future;
    final cancellation = RequestCancellation();
    final reader = readerOf(server);
    Future<ChangeSet> ask([RequestCancellation? signal]) => reader.read(
      directory: server.directory,
      scope: ChangeScope.uncommitted,
      patches: false,
      cancellation: signal,
    );
    final read = ask(cancellation);
    cancellation.cancel();
    await expectLater(read, fails(OpenCodeSessionReadFailure.cancelled));
    final pending = ask();
    reader.dispose();
    await expectLater(pending, fails(OpenCodeSessionReadFailure.closed));
    await expectLater(ask(), fails(OpenCodeSessionReadFailure.closed));

    final waiting = OpenCodeProjectChangesReader(
      FakeVcs()..names([unknown]),
      readyDelay: const Duration(hours: 1),
    );
    addTearDown(waiting.dispose);
    final late = RequestCancellation();
    final slow = waiting.read(
      directory: '/work/app',
      scope: ChangeScope.uncommitted,
      patches: false,
      cancellation: late,
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));
    late.cancel();
    await expectLater(slow, fails(OpenCodeSessionReadFailure.cancelled));
  });

  test('refuses a folder, limits or an endpoint it cannot read', () async {
    final server = FakeVcs();
    final reader = readerOf(server);
    for (final directory in ['', '/a\uD800']) {
      await expectLater(
        reader.read(
          directory: directory,
          scope: ChangeScope.branch,
          patches: true,
        ),
        fails(OpenCodeSessionReadFailure.invalidRequest),
      );
    }
    expect(server.asked, isEmpty);
    server.endpoint = Uri.parse('http://127.0.0.1/other/');
    await expectLater(
      reader.read(
        directory: '/work/app',
        scope: ChangeScope.branch,
        patches: true,
      ),
      fails(OpenCodeSessionReadFailure.invalidScope),
    );
    expect(
      () => OpenCodeProjectChangesReader(server, maxBodyBytes: 0),
      throwsArgumentError,
    );
  });

  test('changes.read is native where the version is supported', () {
    Capability of(String? version) =>
        openCodeFileCapabilities(version)[ChangeCapabilities.read]!;
    expect(of('2.0.20').isAvailable, isTrue);
    expect(of('2.0.20').support.known, Support.native);
    for (final version in ['2.0.19', '1.9.0', null]) {
      expect(of(version).isAvailable, isFalse, reason: version);
    }
  });
}
