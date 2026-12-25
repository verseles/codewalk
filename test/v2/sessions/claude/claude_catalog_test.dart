import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:codewalk/features/sessions/workspace_draft_selection.dart';
import 'package:codewalk/platform/sessions/claude/claude_action_source.dart';
import 'package:codewalk/platform/sessions/claude/claude_catalog_source.dart';
import 'package:codewalk/platform/sessions/claude/claude_choices.dart';
import 'package:codewalk/platform/sessions/claude/claude_files.dart';
import 'package:codewalk/platform/sessions/claude/claude_live_data.dart';
import 'package:codewalk/platform/sessions/claude/claude_servers.dart';
import 'package:codewalk/platform/storage/metadata_store.dart';
import 'package:codewalk/shared/sessions/session_actions.dart';
import 'package:codewalk/shared/sessions/session_catalog_source.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_ssh/codewalk_ssh.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:harness_claude/harness_claude.dart';

import '../../storage/storage_fakes.dart';
import 'claude_sources_support.dart';

List<String> _titles(Page<SessionSummary> page) => [
  for (final row in page.items) row.info.title,
];

Map<String, Object?> _catalogUserLine(String id, String cwd, String text) => {
  'parentUuid': null,
  'isSidechain': false,
  'type': 'user',
  'message': {'role': 'user', 'content': text},
  'uuid': '00000000-0000-4000-8000-${id.substring(24)}',
  'timestamp': '2026-12-18T00:00:00.000Z',
  'sessionId': id,
  'version': '2.1.350',
  'cwd': cwd,
  'gitBranch': 'HEAD',
};

Map<String, Object?> _catalogMetaLine(String id, String cwd) => {
  'type': 'system',
  'subtype': 'init',
  'sessionId': id,
  'uuid': '00000000-0000-4000-8000-${id.substring(24)}',
  'timestamp': '2026-12-18T00:00:00.000Z',
  'cwd': cwd,
};

void main() {
  test('list is newest first, filtered by directory and locally searchable, '
      'paged, and reads one summary', () async {
    final harness = makeClaudeHarness();
    addTearDown(harness.dispose);
    seedScenario(
      harness,
      'task',
      modifiedAt: DateTime.utc(2026, 1, 1, 0, 0, 10),
    );
    seedScenario(
      harness,
      'text',
      modifiedAt: DateTime.utc(2026, 1, 1, 0, 0, 20),
    );
    seedScenario(
      harness,
      'write-edit',
      modifiedAt: DateTime.utc(2026, 1, 1, 0, 0, 30),
    );
    seedScenario(
      harness,
      'plan',
      slug: '-recording-other',
      replaceCwd: '/recording/other',
      modifiedAt: DateTime.utc(2026, 1, 1, 0, 0, 40),
    );
    final connection = connectionFor(harness);
    final source = catalogFor(connection);
    addTearDown(() async {
      source.close();
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });

    final recent = await source.list(SessionQuery(limit: 1)).result;
    expect(_titles(recent), ['SCRIPT:plan']);
    expect(recent.nextCursor, '1');
    final recentReads = connection.commands.where(
      (command) => command.contains(claudeShellQuote(claudeSessionsScript)),
    );
    expect(recentReads.single, endsWith("'2'"));

    final deepSearch = await source
        .list(SessionQuery(search: 'task', limit: 1))
        .result;
    expect(_titles(deepSearch), ['SCRIPT:task']);
    expect(deepSearch.nextCursor, isNull);

    final all = await source.list(SessionQuery()).result;
    expect(_titles(all), [
      'SCRIPT:plan',
      'SCRIPT:write',
      'SCRIPT:text',
      'SCRIPT:task',
    ]);
    expect(all.nextCursor, isNull);

    const project = '/recording/project';
    final filtered = await source
        .list(
          SessionQuery(project: ProjectRef(claudeTestHarness.host, project)),
        )
        .result;
    expect(_titles(filtered), ['SCRIPT:write', 'SCRIPT:text', 'SCRIPT:task']);

    final searched = await source
        .list(
          SessionQuery(
            search: '  write ',
            project: ProjectRef(claudeTestHarness.host, project),
          ),
        )
        .result;
    expect(_titles(searched), ['SCRIPT:write']);

    final first = await source
        .list(
          SessionQuery(
            project: ProjectRef(claudeTestHarness.host, project),
            limit: 2,
          ),
        )
        .result;
    expect(_titles(first), ['SCRIPT:write', 'SCRIPT:text']);
    expect(first.nextCursor, '2');
    final second = await source
        .list(
          SessionQuery(
            project: ProjectRef(claudeTestHarness.host, project),
            limit: 2,
            cursor: first.nextCursor,
          ),
        )
        .result;
    expect(_titles(second), ['SCRIPT:task']);
    expect(second.nextCursor, isNull);

    await expectLater(
      source.list(SessionQuery(cursor: 'bad')).result,
      throwsA(
        isA<SessionCatalogException>().having(
          (error) => error.failure,
          'failure',
          SessionCatalogFailure.invalidCursor,
        ),
      ),
    );

    final expected = {
      for (final row in await transcriptsFor(harness).summaries())
        row.info.ref.nativeId: row,
    };
    final read = await source.read(claudeTestRef(taskSessionId)).result;
    final want = expected[taskSessionId]!;
    expect(read.info.title, 'SCRIPT:task');
    expect(read.info.project?.canonicalDirectory, project);
    expect((read.info.metadata?.toJson() as Map)['branch'], 'HEAD');
    expect(read.createdAt, want.createdAt);
    expect(read.updatedAt, want.updatedAt);
    expect(read.info.ownership.kind, OwnershipKind.savedHistory);
    expect(read.archivedAt, isNull);

    await expectLater(
      source.read(claudeTestRef('00000000-0000-4000-8000-000000000099')).result,
      throwsA(
        isA<SessionCatalogException>().having(
          (error) => error.failure,
          'failure',
          SessionCatalogFailure.notFound,
        ),
      ),
    );
    expect(
      (await source
              .list(SessionQuery(parent: claudeTestRef(taskSessionId)))
              .result)
          .items
          .single
          .info
          .ref,
      claudeTestRef(taskAgentId),
    );
  });

  test('projects are the distinct transcript directories, most recent '
      'first', () async {
    final harness = makeClaudeHarness();
    addTearDown(harness.dispose);
    seedScenario(
      harness,
      'task',
      modifiedAt: DateTime.utc(2026, 1, 1, 0, 0, 10),
    );
    seedScenario(
      harness,
      'text',
      modifiedAt: DateTime.utc(2026, 1, 1, 0, 0, 20),
    );
    seedScenario(
      harness,
      'plan',
      slug: '-recording-other',
      replaceCwd: '/recording/other',
      modifiedAt: DateTime.utc(2026, 1, 1, 0, 0, 30),
    );
    final connection = connectionFor(harness);
    final source = catalogFor(connection);
    addTearDown(() async {
      source.close();
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    final projects = await source.projects().result;
    expect(projects.map((p) => p.ref.canonicalDirectory).toList(), [
      '/recording/other',
      '/recording/project',
    ]);
  });

  test(
    'read finds a created conversation before paging the transcripts',
    () async {
      final harness = makeClaudeHarness();
      addTearDown(harness.dispose);
      seedScenario(harness, 'text');
      const id = '00000000-0000-4000-8000-000000000401';
      await harness.launch(sessionId: id, projectDir: harness.project.path);
      final connection = connectionFor(harness);
      final servers = serversFor(connection);
      final lease = servers.acquire(claudeTestProfile, claudeTestCredential);
      await lease.server.ready();
      final ref = claudeTestRef(id);
      lease.server.data.created[id] = SessionSummary(
        info: SessionInfo(
          ref: ref,
          title: 'Just created',
          project: ProjectRef(claudeTestHarness.host, harness.project.path),
          ownership: const OwnershipInfo.unknown(reason: 'test'),
        ),
        updatedAt: DateTime.utc(2026, 12, 18),
        createdAt: DateTime.utc(2026, 12, 18),
      );
      final source = catalogFor(connection, servers: servers);
      addTearDown(() async {
        source.close();
        lease.release();
        await Future<void>.delayed(const Duration(milliseconds: 20));
      });
      int sessionsCalls() => connection.commands
          .where((command) => scriptNamesOf(command).containsKey('sessions'))
          .length;
      final created = await source.read(ref).result;
      expect(created.info.title, 'Just created');
      expect(sessionsCalls(), 0);

      // The cached snapshot's created rows serve the read without paging too.
      lease.server.data.created.remove(id);
      final cached = await source.read(ref).result;
      expect(cached.info.title, 'Just created');
      expect(sessionsCalls(), 0);
    },
  );

  test('projects skips icons while the server is disconnected', () async {
    final harness = makeClaudeHarness();
    addTearDown(harness.dispose);
    seedScenario(
      harness,
      'text',
      replaceCwd: harness.project.path,
      modifiedAt: DateTime.utc(2026, 1, 1, 0, 0, 20),
    );
    const png =
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=';
    File(
      '${harness.project.path}/favicon.png',
    ).writeAsBytesSync(base64Decode(png));
    final connection = connectionFor(harness);
    final source = catalogFor(connection);
    addTearDown(() async {
      source.close();
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    await source.list(SessionQuery()).result;
    final online = await source.projects().result;
    expect(online.single.icon?.data?.contentAsBytes(), isNotNull);
    final iconRuns = connection.commands
        .where((command) => scriptNamesOf(command).containsKey('icons'))
        .length;
    expect(iconRuns, 1);

    connection.drop();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    final watch = Stopwatch()..start();
    final offline = await source.projects().result;
    watch.stop();
    expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
    expect(offline.single.icon, isNull);
    expect(
      connection.commands
          .where((command) => scriptNamesOf(command).containsKey('icons'))
          .length,
      iconRuns,
    );
  });

  test('projects reads only transcript heads and never tails', () async {
    final harness = makeClaudeHarness();
    addTearDown(harness.dispose);
    seedScenario(
      harness,
      'task',
      modifiedAt: DateTime.utc(2026, 1, 1, 0, 0, 10),
    );
    seedScenario(
      harness,
      'text',
      modifiedAt: DateTime.utc(2026, 1, 1, 0, 0, 20),
    );
    seedScenario(
      harness,
      'plan',
      slug: '-recording-other',
      replaceCwd: '/recording/other',
      modifiedAt: DateTime.utc(2026, 1, 1, 0, 0, 30),
    );
    final local = LocalClaudeShell(
      sh: harness.shellInfo.path,
      environment: harness.env,
    );
    final capturing = _CapturingShell(local);
    final connection = LocalTestConnection(capturing);
    final source = catalogFor(connection);
    addTearDown(() async {
      source.close();
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    final projects = await source.projects().result;
    expect(projects.map((p) => p.ref.canonicalDirectory).toList(), [
      '/recording/other',
      '/recording/project',
    ]);
    final call = capturing.calls.singleWhere(
      (entry) => scriptNamesOf(entry.$1).containsKey('sessions'),
    );
    expect(call.$1, endsWith("'projects'"));
    final raw = call.$2;
    var index = 0;
    var frames = 0;
    while (index < raw.length) {
      final newline = raw.indexOf(0x0a, index);
      expect(newline, greaterThan(0));
      final header =
          jsonDecode(utf8.decode(raw.sublist(index, newline))) as Map;
      expect(header['tail'], 0);
      expect(header['head'], lessThanOrEqualTo(8192));
      frames++;
      index = newline + 1 + (header['head'] as int);
    }
    expect(frames, greaterThan(0));
    expect(
      connection.commands.where(
        (c) => scriptNamesOf(c).containsKey('sessions'),
      ),
      hasLength(1),
    );
  });

  test('projects finds a cwd beyond the 8 KiB head, with and without a cached '
      'complete page', () async {
    final harness = makeClaudeHarness();
    addTearDown(harness.dispose);
    const deepId = '00000000-0000-4000-8000-000000000290';
    const nearId = '00000000-0000-4000-8000-000000000291';
    final root = '${harness.config.path}/projects/-recording-project';
    final deep = File('$root/$deepId.jsonl')
      ..parent.createSync(recursive: true);
    final pad = {
      'type': 'system',
      'subtype': 'pad',
      'sessionId': deepId,
      'pad': 'x' * 9000,
    };
    deep.writeAsStringSync(
      '${jsonEncode(pad)}\n'
      '${jsonEncode(_catalogUserLine(deepId, '/recording/deep', 'deep prompt'))}\n',
    );
    deep.setLastModifiedSync(DateTime.utc(2026, 1, 1, 0, 0, 10));
    final near = File('$root/$nearId.jsonl')
      ..writeAsStringSync(
        '${jsonEncode(_catalogUserLine(nearId, '/recording/near', 'near prompt'))}\n',
      );
    near.setLastModifiedSync(DateTime.utc(2026, 1, 1, 0, 0, 20));

    final local = LocalClaudeShell(
      sh: harness.shellInfo.path,
      environment: harness.env,
    );
    final capturing = _CapturingShell(local);
    final connection = LocalTestConnection(capturing);
    final source = catalogFor(connection);
    addTearDown(() async {
      source.close();
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    final deepSize = deep.lengthSync();
    expect(deepSize, greaterThan(8192));
    final projects = await source.projects().result;
    expect(projects.map((p) => p.ref.canonicalDirectory).toSet(), {
      '/recording/near',
      '/recording/deep',
    });
    final reads = connection.commands
        .where((command) => scriptNamesOf(command).containsKey('read'))
        .toList();
    expect(reads, hasLength(1));
    expect(
      reads.single,
      contains(claudeShellQuote('projects/-recording-project/$deepId.jsonl')),
    );
    expect(reads.single, isNot(contains(nearId)));
    expect(reads.single, endsWith(claudeShellQuote('$deepSize')));
    expect(deepSize, lessThanOrEqualTo(65536));

    final cachedCapturing = _CapturingShell(
      LocalClaudeShell(sh: harness.shellInfo.path, environment: harness.env),
    );
    final cachedConnection = LocalTestConnection(cachedCapturing);
    final cached = catalogFor(cachedConnection);
    addTearDown(() async {
      cached.close();
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    final listed = await cached.list(SessionQuery()).result;
    expect(_titles(listed), contains('deep prompt'));
    final cachedProjects = await cached.projects().result;
    expect(cachedProjects.map((p) => p.ref.canonicalDirectory).toSet(), {
      '/recording/near',
      '/recording/deep',
    });
    expect(
      cachedConnection.commands.where(
        (c) => scriptNamesOf(c).containsKey('sessions'),
      ),
      hasLength(1),
    );
  });

  test(
    'projects counts summary-less cwd transcripts the same with and without a '
    'cached complete page',
    () async {
      final harness = makeClaudeHarness();
      addTearDown(harness.dispose);
      const id = '00000000-0000-4000-8000-000000000292';
      final file = File(
        '${harness.config.path}/projects/-recording-project/$id.jsonl',
      )..parent.createSync(recursive: true);
      file.writeAsStringSync(
        '${jsonEncode(_catalogMetaLine(id, '/recording/metadata'))}\n',
      );
      file.setLastModifiedSync(DateTime.utc(2026, 1, 1, 0, 0, 10));

      final freshConnection = connectionFor(harness);
      final fresh = catalogFor(freshConnection);
      addTearDown(() async {
        fresh.close();
        await Future<void>.delayed(const Duration(milliseconds: 20));
      });
      final freshDirs = [
        for (final project in await fresh.projects().result)
          project.ref.canonicalDirectory,
      ];
      expect(freshDirs, ['/recording/metadata']);

      final cachedConnection = connectionFor(harness);
      final cached = catalogFor(cachedConnection);
      addTearDown(() async {
        cached.close();
        await Future<void>.delayed(const Duration(milliseconds: 20));
      });
      final listed = await cached.list(SessionQuery()).result;
      expect(listed.items, isEmpty);
      final cachedDirs = [
        for (final project in await cached.projects().result)
          project.ref.canonicalDirectory,
      ];
      expect(cachedDirs, freshDirs);
    },
  );

  test(
    'projects does not drop a created session that has no summary yet',
    () async {
      final harness = makeClaudeHarness();
      addTearDown(harness.dispose);
      const id = '00000000-0000-4000-8000-000000000293';
      final file = File(
        '${harness.config.path}/projects/-recording-project/$id.jsonl',
      )..parent.createSync(recursive: true);
      file.writeAsStringSync(
        '${jsonEncode(_catalogMetaLine(id, '/recording/waiting'))}\n',
      );
      await harness.launch(sessionId: id, projectDir: harness.project.path);
      final connection = connectionFor(harness);
      final servers = serversFor(connection);
      final lease = servers.acquire(claudeTestProfile, claudeTestCredential);
      await lease.server.ready();
      final ref = claudeTestRef(id);
      lease.server.data.created[id] = SessionSummary(
        info: SessionInfo(
          ref: ref,
          title: 'Waiting for its first prompt',
          project: ProjectRef(claudeTestHarness.host, '/recording/waiting'),
          ownership: const OwnershipInfo.unknown(reason: 'test'),
        ),
        updatedAt: DateTime.utc(2026, 12, 18),
        createdAt: DateTime.utc(2026, 12, 18),
      );
      final source = catalogFor(
        connection,
        servers: servers,
        refreshInterval: Duration.zero,
      );
      addTearDown(() async {
        source.close();
        lease.release();
        await Future<void>.delayed(const Duration(milliseconds: 20));
      });
      final projects = await source.projects().result;
      expect(
        projects.map((p) => p.ref.canonicalDirectory),
        contains('/recording/waiting'),
      );
      expect(lease.server.data.created.containsKey(id), isTrue);
      final listed = await source.list(SessionQuery()).result;
      expect(listed.items.map((row) => row.info.ref.nativeId), contains(id));
    },
  );

  test('projects keeps a created row for a summary-bearing cwd-less transcript '
      'with and without a cached complete page', () async {
    final harness = makeClaudeHarness();
    addTearDown(harness.dispose);
    const id = '00000000-0000-4000-8000-000000000294';
    final file = File(
      '${harness.config.path}/projects/-recording-project/$id.jsonl',
    )..parent.createSync(recursive: true);
    final user = _catalogUserLine(id, '', 'cwd-less prompt')..remove('cwd');
    file.writeAsStringSync('${jsonEncode(user)}\n');
    file.setLastModifiedSync(DateTime.utc(2026, 1, 1, 0, 0, 10));
    await harness.launch(sessionId: id, projectDir: harness.project.path);
    final created = SessionSummary(
      info: SessionInfo(
        ref: claudeTestRef(id),
        title: 'Created with a project',
        project: ProjectRef(claudeTestHarness.host, '/recording/created'),
        ownership: const OwnershipInfo.unknown(reason: 'test'),
      ),
      updatedAt: DateTime.utc(2026, 12, 18),
      createdAt: DateTime.utc(2026, 12, 18),
    );

    final freshConnection = connectionFor(harness);
    final freshServers = serversFor(freshConnection);
    final freshLease = freshServers.acquire(
      claudeTestProfile,
      claudeTestCredential,
    );
    await freshLease.server.ready();
    freshLease.server.data.created[id] = created;
    final fresh = catalogFor(freshConnection, servers: freshServers);
    addTearDown(() async {
      fresh.close();
      freshLease.release();
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    final freshDirs = [
      for (final project in await fresh.projects().result)
        project.ref.canonicalDirectory,
    ];
    expect(freshDirs, ['/recording/created']);

    final cachedConnection = connectionFor(harness);
    final cachedServers = serversFor(cachedConnection);
    final cachedLease = cachedServers.acquire(
      claudeTestProfile,
      claudeTestCredential,
    );
    await cachedLease.server.ready();
    cachedLease.server.data.created[id] = created;
    final cached = catalogFor(cachedConnection, servers: cachedServers);
    addTearDown(() async {
      cached.close();
      cachedLease.release();
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    final listed = await cached.list(SessionQuery()).result;
    expect(listed.items.map((row) => row.info.ref.nativeId), contains(id));
    final saved = (await cached.read(claudeTestRef(id)).result).info;
    expect(saved.title, 'cwd-less prompt');
    expect(saved.project, created.info.project);
    expect(listed.items.single.info.project, saved.project);
    final cachedDirs = [
      for (final project in await cached.projects().result)
        project.ref.canonicalDirectory,
    ];
    expect(cachedDirs, freshDirs);
  });

  test(
    'kept choices are bounded, and damage or a failed read is contained',
    () async {
      final backend = FakeMetadataBackend();
      const key = 'cw2.claude.choices.test';
      ClaudeChoices open() => ClaudeChoices(
        store: V2MetadataStore(backend: backend),
        key: key,
      );
      final choices = open();
      for (var n = 0; n < 205; n++) {
        await choices.put(
          's$n',
          const ClaudeChoice(model: 'opus', effort: 'low', seen: 'x'),
        );
      }
      final again = open();
      await again.load();
      expect(again['s4'], isNull);
      expect(again['s204']?.selection.effort, 'low');
      expect(again['s204']?.selection.permissionMode, isNull);
      expect(again['s204']?.seen, 'x');

      // What could not be read is not written over.
      final before = backend.values[key];
      backend.failRead = true;
      final blind = open();
      await blind.load();
      await blind.put('new', const ClaudeChoice(model: 'haiku'));
      expect(backend.values[key], before);
      backend.failRead = false;
      await blind.put('newer', const ClaudeChoice(model: 'haiku'));
      final whole = open();
      await whole.load();
      expect(whole['s204'], isNotNull);
      expect(whole['newer']?.model, 'haiku');

      // One dropped or chosen before the saved ones were read stays so.
      final early = open();
      await Future.wait([
        early.put('s204', null),
        early.put('early', const ClaudeChoice(model: 'opus')),
      ]);
      final after = open();
      await after.load();
      expect(after['s204'], isNull);
      expect(after['early']?.model, 'opus');
      expect((jsonDecode('${backend.values[key]}') as Map).length, 200);

      backend.values[key] =
          '{"a":{"model":"opus","effort":"turbo"},"b":7,"c":{"model":"opus"}}';
      final damaged = open();
      await damaged.load();
      expect(damaged['a'], isNull);
      expect(damaged['b'], isNull);
      expect(damaged['c']?.model, 'opus');
    },
  );

  test('the sub-agents of a conversation are listed and read (#713)', () async {
    final harness = makeClaudeHarness();
    addTearDown(harness.dispose);
    seedScenario(harness, 'task');
    final source = catalogFor(connectionFor(harness));
    addTearDown(() async {
      source.close();
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    final parent = claudeTestRef('0b099510-dc4b-4e81-865d-17741cd15af9');
    final page = await source.list(SessionQuery(parent: parent)).result;
    final child = page.items.single;
    expect(child.info.ref, claudeTestRef('ab4a047b39a28f2a6'));
    expect(child.info.title, 'Answer a question');
    expect(child.info.lineage.parent, parent);
    final read = await source.read(child.info.ref).result;
    expect(read.info.lineage.parent, parent);
    // It is no conversation of its own in the list.
    final roots = await source.list(SessionQuery()).result;
    expect(roots.items.single.info.ref, parent);
    await expectLater(
      source.read(claudeTestRef('gone')).result,
      throwsA(isA<SessionCatalogException>()),
    );
  });

  test('saved catalog contains no commands, agents or skills', () async {
    final backend = FakeMetadataBackend();
    final data = ClaudeLiveData(
      catalogStore: V2MetadataStore(backend: backend),
      catalogKey: 'cw2.claude.catalog.test',
    );
    final catalog = ClaudeInitialize.fromCatalog({
      'models': [
        {
          'value': 'default',
          'displayName': 'Default',
          'description': 'free-form model text',
          'supportsEffort': true,
          'supportedEffortLevels': ['high'],
          'supportsAutoMode': true,
        },
        {'value': 'haiku', 'displayName': 'Haiku', 'supportsAutoMode': false},
      ],
      'commands': [
        {'name': 'goal', 'description': 'goal text', 'argumentHint': '<x>'},
      ],
      'agents': [
        {'name': 'helper', 'description': 'agent text'},
      ],
      'skills': [
        {'name': 'skill', 'description': 'skill text'},
      ],
    })!;
    await data.saveCatalog('2.1.350', catalog);
    final raw = backend.values['cw2.claude.catalog.test'];
    expect(raw, isA<String>());
    final saved = jsonDecode(raw! as String) as Map;
    final body = saved['catalog'] as Map;
    expect(body.keys, ['models']);
    final text = jsonEncode(body);
    expect(text, isNot(contains('commands')));
    expect(text, isNot(contains('agents')));
    expect(text, isNot(contains('skills')));
    expect(text, isNot(contains('description')));
    expect(text, isNot(contains('argumentHint')));
    final loaded = await ClaudeLiveData(
      catalogStore: V2MetadataStore(backend: backend),
      catalogKey: 'cw2.claude.catalog.test',
    ).loadCatalog('2.1.350');
    expect(loaded?.models.map((m) => m.value), ['default', 'haiku']);
    expect(loaded?.commands, isEmpty);
    expect(loaded?.agents, isEmpty);
    expect(loaded?.skills, isEmpty);
  });

  test('draft defaults and capabilities name what Claude Code lacks', () async {
    final harness = makeClaudeHarness();
    addTearDown(harness.dispose);
    final connection = connectionFor(harness);
    final source = catalogFor(connection);
    addTearDown(() async {
      source.close();
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    final defaults = await source.draftDefaults(
      directory: harness.project.path,
    );
    expect(defaults.model, isNull);
    expect(defaults.selection?.modelId, isNull);
    expect(defaults.selection?.permissionMode, 'default');
    expect(defaults.models, isEmpty);
    expect(defaults.agents, isEmpty);
    expect(defaults.supportsAgents, isFalse);

    final search = source.listCapabilities[SessionListCapabilities.search]!;
    expect(search.support.known, Support.unavailable);
    expect(search.isAvailable, isFalse);
    expect(search.semantics, contains('locally'));
    expect((search.constraints.toJson() as Map)['archive'], isFalse);
    expect(source.listCapabilities.length, 1);
  });

  test(
    'drafts restore the last catalog only for the same server version',
    () async {
      final backend = FakeMetadataBackend();
      final catalog = ClaudeInitialize.fromCatalog({
        'models': [
          {
            'value': 'default',
            'displayName': 'Default',
            'supportsAutoMode': true,
          },
          {'value': 'haiku', 'displayName': 'Haiku', 'supportsAutoMode': false},
        ],
      })!;
      final first = makeClaudeHarness();
      addTearDown(first.dispose);
      final firstServers = ClaudeServers(
        linger: Duration.zero,
        connect: (_, _) async => connectionFor(first),
        catalogStore: V2MetadataStore(backend: backend),
      );
      final lease = firstServers.acquire(
        claudeTestProfile,
        claudeTestCredential,
      );
      await lease.server.ready();
      await lease.server.data.saveCatalog('2.1.350', catalog);
      lease.release();

      Future<DraftDefaults> reopen(String version) async {
        final fresh = makeClaudeHarness(
          extraEnv: {'FAKE_CLAUDE_VERSION': version},
        );
        addTearDown(fresh.dispose);
        final connection = connectionFor(fresh);
        final source = catalogFor(
          connection,
          servers: ClaudeServers(
            linger: Duration.zero,
            connect: (_, _) async => connection,
            catalogStore: V2MetadataStore(backend: backend),
          ),
        );
        try {
          return await source.draftDefaults(directory: fresh.project.path);
        } finally {
          source.close();
        }
      }

      final defaults = await reopen('2.1.350');
      expect(defaults.models.map((model) => model.id), ['default', 'haiku']);
      expect(defaults.selection?.modeId, 'auto');
      final draft = WorkspaceDraftSelection(
        canChange: () => true,
        refresh: () async {},
        profileId: () => null,
        project: () => null,
      );
      addTearDown(draft.dispose);
      draft.reset(defaults, loading: false);
      await draft.selectModel(defaults.models.last);
      expect(draft.selection?.modelId, 'haiku');
      expect(draft.selection?.modeId, 'default');
      // The model of the default agent is not what another one would use.
      draft.reset(
        const DraftDefaults(
          model: 'Opus',
          selection: Selection(modelId: 'opus'),
        ),
        loading: false,
      );
      expect(draft.selectionState.defaultModel, isNull);
      draft.reset(const DraftDefaults(model: 'Opus'), loading: false);
      expect(draft.selectionState.defaultModel, 'Opus');
      draft.reset(defaults, loading: false);
      await draft.selectModel(defaults.models.last);
      expect(
        draft.selectionState.modes.map((mode) => mode.id),
        isNot(contains('auto')),
      );
      await draft.selectModel(defaults.models.first);
      expect(draft.selection?.modeId, 'auto');
      await draft.selectAgent(draft.selectionState.modes.first);
      await draft.selectModel(defaults.models.last);
      await draft.selectModel(defaults.models.first);
      expect(draft.selection?.modeId, 'default');

      final upgraded = await reopen('2.1.351');
      expect(upgraded.models, isEmpty);
      expect(upgraded.selection?.modeId, 'default');
    },
  );

  test('activity and ownership see CodeWalk runs and foreign agents', () async {
    final harness = makeClaudeHarness();
    addTearDown(harness.dispose);
    seedScenario(
      harness,
      'task',
      modifiedAt: DateTime.utc(2026, 1, 1, 0, 0, 10),
    );
    seedScenario(
      harness,
      'text',
      modifiedAt: DateTime.utc(2026, 1, 1, 0, 0, 20),
    );
    seedScenario(
      harness,
      'write-edit',
      modifiedAt: DateTime.utc(2026, 1, 1, 0, 0, 30),
    );
    final agentsFile = File('${harness.temp.path}/agents.json')
      ..writeAsStringSync('[]');
    harness.env['FAKE_CLAUDE_AGENTS_FILE'] = agentsFile.path;
    final run = await harness.launch(
      sessionId: taskSessionId,
      projectDir: harness.project.path,
    );
    expect(run.pid, isNotNull);
    agentsFile.writeAsStringSync(
      jsonEncode([
        {
          'pid': run.pid,
          'sessionId': taskSessionId,
          'cwd': '/recording/project',
          'status': 'busy',
          'kind': 'interactive',
        },
        {
          'pid': 424242,
          'sessionId': textSessionId,
          'cwd': '/recording/project',
          'status': 'busy',
          'kind': 'interactive',
        },
        {
          'pid': 424243,
          'sessionId': writeEditSessionId,
          'cwd': '/recording/project',
          'status': 'idle',
          'kind': 'interactive',
        },
      ]),
    );
    final connection = connectionFor(harness);
    final source = catalogFor(connection, refreshInterval: Duration.zero);
    addTearDown(() async {
      source.close();
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });

    final rows = {
      for (final row in (await source.list(SessionQuery()).result).items)
        row.info.ref.nativeId: row,
    };
    final own = rows[taskSessionId]!;
    final foreign = rows[textSessionId]!;
    final idleForeign = rows[writeEditSessionId]!;
    expect(own.info.ownership.kind, OwnershipKind.liveShared);
    expect(foreign.info.ownership.kind, OwnershipKind.runningElsewhere);
    expect(foreign.info.ownership.proof?.source, 'claude-agents');
    expect(foreign.info.ownership.proof?.reference, '424242');
    expect(idleForeign.info.ownership.kind, OwnershipKind.runningElsewhere);
    expect(idleForeign.info.ownership.proof?.reference, '424243');

    final activity = await source.activity(directories: {'/recording/project'});
    expect(activity.running, isNotNull);
    // Its process is up, with no turn under way (#729).
    expect(activity.running, isNot(contains(claudeTestRef(taskSessionId))));
    expect(activity.running, contains(claudeTestRef(textSessionId)));
    expect(
      activity.running,
      isNot(contains(claudeTestRef(writeEditSessionId))),
    );
    expect(activity.runs(own), isFalse);
    expect(activity.runs(foreign), isTrue);
    expect(activity.runs(idleForeign), isFalse);
    expect(activity.waiting, isEmpty);
  });

  test('reads are cached for at most 30 s and start no timer', () async {
    final harness = makeClaudeHarness();
    addTearDown(harness.dispose);
    seedScenario(harness, 'text');
    var now = DateTime.utc(2026, 1, 1, 0, 0);
    final connection = connectionFor(harness);
    final source = catalogFor(
      connection,
      now: () => now,
      refreshInterval: const Duration(seconds: 30),
    );
    addTearDown(() async {
      source.close();
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    int sessions() => connection.commands
        .where((command) => scriptNamesOf(command).containsKey('sessions'))
        .length;

    await source.list(SessionQuery()).result;
    expect(sessions(), 1);
    await source.list(SessionQuery()).result;
    await source.read(claudeTestRef(textSessionId)).result;
    await source.projects().result;
    await source.activity();
    expect(sessions(), 1);

    now = now.add(const Duration(seconds: 29));
    await source.list(SessionQuery()).result;
    expect(sessions(), 1);

    now = now.add(const Duration(seconds: 2));
    await source.list(SessionQuery()).result;
    expect(sessions(), 2);
    await source.activity();
    expect(sessions(), 2);
  });

  test('directory listing and search are confined, skip hidden and '
      'symlink entries, and allow an explicit absolute path', () async {
    final harness = makeClaudeHarness();
    addTearDown(harness.dispose);
    final files = LocalTestFiles('${harness.temp.path}/fs/home');
    final home = files.homePath;
    files
      ..dir('project/sub')
      ..dir('project/.hidden')
      ..dir('project/.git')
      ..write('project/a.txt', 'a')
      ..write('project/sub/b.txt', 'b')
      ..write('project/.hidden/secret.txt', 'secret')
      ..write('project/.git/config', 'git');
    final outside = Directory('${harness.temp.path}/outside')
      ..createSync(recursive: true);
    File('${outside.path}/secret.txt').writeAsStringSync('outside');
    Link('$home/project/link').createSync(outside.path);
    Link('$home/project/link.txt').createSync('${outside.path}/secret.txt');
    final connection = connectionFor(harness);
    final source = catalogFor(connection, files: (_) async => files);
    addTearDown(() async {
      source.close();
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });

    expect((await source.location().result).canonicalDirectory, home);
    expect(
      (await source.location(directory: '$home/project').result)
          .canonicalDirectory,
      '$home/project',
    );
    await expectLater(
      source.location(directory: '$home/missing').result,
      throwsA(
        isA<SessionCatalogException>().having(
          (error) => error.failure,
          'failure',
          SessionCatalogFailure.notFound,
        ),
      ),
    );
    await expectLater(
      source.location(directory: '$home/project/a.txt').result,
      throwsA(isA<SessionCatalogException>()),
    );

    final direct = await source.listDirectory(home).result;
    expect(direct.map((e) => (e.ref.path, e.kind.known)).toList(), [
      ('project', FileKind.directory),
    ]);
    final project = await source.listDirectory(home, path: 'project').result;
    expect(project.map((e) => e.ref.path).toList(), [
      'project/a.txt',
      'project/sub',
    ]);
    expect(
      project.every((e) => e.ref.project.canonicalDirectory == home),
      isTrue,
    );
    final absolute = await source
        .listDirectory(home, path: '$home/project/sub')
        .result;
    expect(absolute.map((e) => e.ref.path).toList(), ['project/sub/b.txt']);

    final outsideAbsolute = await source
        .listDirectory(home, path: outside.path)
        .result;
    expect(outsideAbsolute.map((e) => e.ref.path).toList(), [
      '${outside.path}/secret.txt',
    ]);

    for (final escape in [
      '..',
      '../outside',
      'project/../outside',
      'project/sub/../../outside',
      'project/link',
    ]) {
      await expectLater(
        source.listDirectory(home, path: escape).result,
        throwsA(isA<SessionCatalogException>()),
        reason: escape,
      );
    }
    await expectLater(
      source.listDirectory(home, path: 'project/link/secret.txt').result,
      throwsA(isA<SessionCatalogException>()),
    );

    final found = await source.findDirectories(home, 'sub').result;
    expect(found.map((e) => e.ref.path).toList(), ['project/sub']);
    expect(found.every((e) => e.kind.known == FileKind.directory), isTrue);
    expect(await source.findDirectories(home, 'hidden').result, isEmpty);
    expect(await source.findDirectories(home, 'outside').result, isEmpty);
  });

  test('directory search keeps walking past 200 non-matches and stops when '
      'cancelled', () async {
    final harness = makeClaudeHarness();
    addTearDown(harness.dispose);
    final files = LocalTestFiles('${harness.temp.path}/fs/home');
    files.dir('project');
    for (var i = 0; i < 230; i++) {
      files.dir('project/dir${i.toString().padLeft(3, '0')}');
    }
    final connection = connectionFor(harness);
    final source = catalogFor(connection, files: (_) async => files);
    addTearDown(() async {
      source.close();
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    final found = await source.findDirectories(files.homePath, 'dir220').result;
    expect(found.map((e) => e.ref.path).toList(), ['project/dir220']);

    final slow = _SlowFiles();
    final slowConnection = connectionFor(harness);
    final slowSource = catalogFor(slowConnection, files: (_) async => slow);
    addTearDown(() async {
      slowSource.close();
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    final task = slowSource.findDirectories(slow.homePath, 'match');
    await slow.started.future;
    task.cancel();
    slow.release.complete();
    await expectLater(
      task.result,
      throwsA(
        isA<SessionCatalogException>().having(
          (error) => error.failure,
          'failure',
          SessionCatalogFailure.cancelled,
        ),
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(slow.lists, 1);
    expect(slow.closed, isTrue);
  });

  test('cancellation, bad credentials and a closed source fail the '
      'canonical way', () async {
    final harness = makeClaudeHarness();
    addTearDown(harness.dispose);
    seedScenario(harness, 'text');
    final connection = connectionFor(harness);
    final source = catalogFor(connection);
    addTearDown(() async {
      source.close();
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });

    final listTask = source.list(SessionQuery());
    listTask.cancel();
    await expectLater(
      listTask.result,
      throwsA(
        isA<SessionCatalogException>().having(
          (error) => error.failure,
          'failure',
          SessionCatalogFailure.cancelled,
        ),
      ),
    );
    final readTask = source.read(claudeTestRef(textSessionId));
    readTask.cancel();
    await expectLater(
      readTask.result,
      throwsA(
        isA<SessionCatalogException>().having(
          (error) => error.failure,
          'failure',
          SessionCatalogFailure.cancelled,
        ),
      ),
    );

    final bad = ClaudeCatalogSource(
      claudeTestProfile,
      EndpointCredential(kind: EndpointAuthKind.sshLogin, secret: 'bad'),
      servers: serversFor(connection),
    );
    await expectLater(
      bad.list(SessionQuery()).result,
      throwsA(
        isA<SessionCatalogException>().having(
          (error) => error.failure,
          'failure',
          SessionCatalogFailure.authenticationRequired,
        ),
      ),
    );
    bad.close();

    final closed = ClaudeCatalogSource(
      claudeTestProfile,
      claudeTestCredential,
      servers: serversFor(connection),
    )..close();
    await expectLater(
      closed.list(SessionQuery()).result,
      throwsA(
        isA<SessionCatalogException>().having(
          (error) => error.failure,
          'failure',
          SessionCatalogFailure.cancelled,
        ),
      ),
    );
    expect((await closed.activity()).running, isNull);
  });

  test('a dropped connection and a refused probe map to canonical '
      'failures', () async {
    final harness = makeClaudeHarness();
    addTearDown(harness.dispose);
    seedScenario(harness, 'text');
    final connection = connectionFor(harness);
    final source = catalogFor(connection, refreshInterval: Duration.zero);
    addTearDown(() async {
      source.close();
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    await source.list(SessionQuery()).result;
    connection.drop();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    await expectLater(
      source.list(SessionQuery()).result,
      throwsA(
        isA<SessionCatalogException>().having(
          (error) => error.failure,
          'failure',
          SessionCatalogFailure.connection,
        ),
      ),
    );
    expect((await source.activity()).running, isNull);

    final unreachableServers = ClaudeServers(
      linger: Duration.zero,
      backoff: const [3600],
      connect: (_, _) async => throw const SshException(SshFailure.unreachable),
    );
    final unreachable = ClaudeCatalogSource(
      claudeTestProfile,
      claudeTestCredential,
      servers: unreachableServers,
    );
    final refusal = await unreachable
        .list(SessionQuery())
        .result
        .then<Object?>((page) => page, onError: (Object error) => error);
    expect(
      refusal,
      isA<SessionCatalogException>().having(
        (error) => error.failure,
        'failure',
        anyOf(SessionCatalogFailure.connection, SessionCatalogFailure.timeout),
      ),
    );
    unreachable.close();

    final authServers = ClaudeServers(
      linger: Duration.zero,
      backoff: const [3600],
      connect: (_, _) async =>
          throw const SshException(SshFailure.refusedLogin),
    );
    final signedOut = ClaudeCatalogSource(
      claudeTestProfile,
      claudeTestCredential,
      servers: authServers,
    );
    await expectLater(
      signedOut.list(SessionQuery()).result,
      throwsA(
        isA<SessionCatalogException>().having(
          (error) => error.failure,
          'failure',
          SessionCatalogFailure.authenticationRequired,
        ),
      ),
    );
    signedOut.close();

    final oldHarness = makeClaudeHarness(
      extraEnv: {'FAKE_CLAUDE_VERSION': '2.1.0'},
    );
    addTearDown(oldHarness.dispose);
    final oldConn = connectionFor(oldHarness);
    final old = catalogFor(oldConn);
    addTearDown(() async {
      old.close();
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    await expectLater(
      old.list(SessionQuery()).result,
      throwsA(
        isA<SessionCatalogException>().having(
          (error) => error.failure,
          'failure',
          SessionCatalogFailure.incompatibleResponse,
        ),
      ),
    );
  });

  test(
    'actions are available for a live server and refuse a closed lease',
    () async {
      final harness = makeClaudeHarness();
      addTearDown(harness.dispose);
      seedScenario(harness, 'text');
      final connection = connectionFor(harness);
      final servers = serversFor(connection);
      final actions = ClaudeActionSource(
        claudeTestProfile,
        claudeTestCredential,
        servers: servers,
      );
      addTearDown(actions.close);
      final support = await actions.support();
      expect(support.available, isTrue);
      expect(support.reason, SessionActionReason.none);
      final row = SessionSummary(
        info: SessionInfo(
          ref: claudeTestRef(textSessionId),
          title: 'SCRIPT:text',
          ownership: const OwnershipInfo.unknown(reason: 'test'),
        ),
      );
      expect(actions.viewState(row), SessionViewState.unknown);
      // Renames and deletes, without counting the children or stopping a
      // turn (#672).
      expect(
        actions.actionCapabilities.keys,
        unorderedEquals([
          SessionActionCapabilities.rename,
          SessionActionCapabilities.delete,
        ]),
      );
      expect(
        actions.actionCapabilities.values.every((c) => c.isAvailable),
        isTrue,
      );
      expect(await actions.childCount(row), isNull);
      expect(
        (await actions.create(directory: harness.project.path)).outcome,
        SessionActionOutcome.unavailable,
      );
      expect(await actions.markViewed(row), SessionActionOutcome.unavailable);
      expect(
        await actions.rename(row, 'Renamed'),
        SessionActionOutcome.accepted,
      );
      expect((await actions.fork(row)).outcome, SessionActionOutcome.accepted);

      final bad = ClaudeActionSource(
        claudeTestProfile,
        EndpointCredential(kind: EndpointAuthKind.sshLogin, secret: 'bad'),
        servers: servers,
      );
      expect(
        (await bad.support()).reason,
        SessionActionReason.authenticationRequired,
      );
      bad.close();
      actions.close();
      expect(
        (await actions.support()).reason,
        SessionActionReason.authenticationRequired,
      );
    },
  );
}

final class _CapturingShell implements ClaudeShell {
  _CapturingShell(this.inner);

  final ClaudeShell inner;
  final calls = <(String command, List<int> stdout)>[];
  final runs = <({String script, List<String> args})>[];

  @override
  Future<ClaudeProcess> start(String script, List<String> args) =>
      inner.start(script, args);

  @override
  Future<ClaudeShellResult> run(
    String script,
    List<String> args, {
    List<int>? stdin,
    Duration? timeout,
  }) async {
    runs.add((script: script, args: List.of(args)));
    final result = await inner.run(
      script,
      args,
      stdin: stdin,
      timeout: timeout,
    );
    calls.add((script, result.stdout));
    return result;
  }
}

final class _SlowFiles implements ClaudeRemoteFiles {
  final started = Completer<void>();
  final release = Completer<void>();
  int lists = 0;
  bool closed = false;
  String get homePath => '/slow';

  @override
  Future<String?> home() async => homePath;
  @override
  Future<String?> canonical(String path) async => path;
  @override
  Future<bool?> isDirectory(String path) async => true;
  @override
  Future<List<ClaudeFileEntry>?> list(String path) async {
    lists++;
    if (lists == 1) {
      started.complete();
      await release.future;
      return const [
        ClaudeFileEntry(
          name: 'match',
          isDirectory: true,
          isSymbolicLink: false,
        ),
      ];
    }
    return const [];
  }

  @override
  Future<void> close() async {
    closed = true;
  }
}
