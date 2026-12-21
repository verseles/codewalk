import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:codewalk/platform/sessions/antigravity/antigravity_catalog_source.dart';
import 'package:codewalk/platform/sessions/antigravity/antigravity_live_data.dart';
import 'package:codewalk/platform/sessions/antigravity/antigravity_models.dart';
import 'package:codewalk/platform/sessions/antigravity/antigravity_servers.dart';
import 'package:codewalk/shared/sessions/session_catalog_source.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:harness_antigravity/harness_antigravity.dart';

import 'antigravity_rig.dart';

void main() {
  test(
    'list is per project directory, locally searchable, paged, and reads one',
    () async {
      final harness = AgyHarness();
      addTearDown(harness.dispose);
      harness.writeSession(
        id: 's-ext-1',
        cwd: harness.project,
        title: 'Alpha task',
        messages: [
          {'role': 'user', 'text': 'hello'},
          {'role': 'assistant', 'text': 'world'},
        ],
      );
      harness.writeSession(
        id: 's-ext-2',
        cwd: harness.project,
        title: 'Beta task',
      );
      harness.writeSession(
        id: 's-other',
        cwd: '/elsewhere',
        title: 'Elsewhere',
      );
      final source = AntigravityCatalogSource(
        antigravityProfile,
        antigravityCredential,
        servers: serversFor(harness),
      );
      addTearDown(source.close);
      expect(
        source.listCapabilities[SessionListCapabilities.search]?.support.known,
        Support.unavailable,
      );
      final refProject = ProjectRef(
        antigravityTestHarness.host,
        harness.project,
      );
      final all = await source.list(SessionQuery(project: refProject)).result;
      expect(
        all.items.map((r) => r.info.title),
        containsAll(['Alpha task', 'Beta task']),
      );
      expect(
        all.items.map((r) => r.info.ref.nativeId),
        isNot(contains('s-other')),
      );

      final searched = await source
          .list(SessionQuery(project: refProject, search: ' beta '))
          .result;
      expect(searched.items.single.info.title, 'Beta task');

      final first = await source
          .list(SessionQuery(project: refProject, limit: 1))
          .result;
      expect(first.items, hasLength(1));
      expect(first.nextCursor, '1');
      final second = await source
          .list(
            SessionQuery(
              project: refProject,
              limit: 1,
              cursor: first.nextCursor,
            ),
          )
          .result;
      expect(second.items, hasLength(1));
      expect(second.nextCursor, isNull);

      await expectLater(
        source.list(SessionQuery(project: refProject, cursor: 'bad')).result,
        throwsA(
          isA<SessionCatalogException>().having(
            (e) => e.failure,
            'failure',
            SessionCatalogFailure.invalidCursor,
          ),
        ),
      );

      final read = await source.read(antigravityTestRef('s-ext-1')).result;
      expect(read.info.title, 'Alpha task');
      expect(read.info.project?.canonicalDirectory, harness.project);
      expect(read.info.ownership.kind, OwnershipKind.savedHistory);
      await expectLater(
        source.read(antigravityTestRef('s-missing')).result,
        throwsA(
          isA<SessionCatalogException>().having(
            (e) => e.failure,
            'failure',
            SessionCatalogFailure.notFound,
          ),
        ),
      );
      expect(
        (await source
                .list(SessionQuery(parent: antigravityTestRef('s-ext-1')))
                .result)
            .items,
        isEmpty,
      );

      final projects = await source.projects().result;
      expect(
        projects.map((p) => p.ref.canonicalDirectory),
        contains(harness.project),
      );
    },
  );

  test('a project icon is read from the project directory', () async {
    final harness = AgyHarness();
    addTearDown(harness.dispose);
    // A 1x1 PNG so the icon reader accepts it.
    final png = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aJ1sAAAAASUVORK5CYII=',
    );
    File('${harness.project}/favicon.png').writeAsBytesSync(png);
    harness.writeSession(id: 's-icon', cwd: harness.project, title: 'Icon');
    final source = AntigravityCatalogSource(
      antigravityProfile,
      antigravityCredential,
      servers: serversFor(harness),
    );
    addTearDown(source.close);
    await source
        .list(
          SessionQuery(
            project: ProjectRef(antigravityTestHarness.host, harness.project),
          ),
        )
        .result;
    final projects = await source.projects().result;
    final project = projects.singleWhere(
      (p) => p.ref.canonicalDirectory == harness.project,
    );
    expect(project.icon, isNotNull);
  });

  test(
    'a failed draft model discovery is retried only after reconnect',
    () async {
      final harness = AgyHarness(extra: {'FAKE_AGY_MODELS_UNAVAILABLE': '1'});
      addTearDown(harness.dispose);
      final connections = <AntigravityTestConnection>[];
      final servers = AntigravityServers(
        linger: Duration.zero,
        backoff: const [0],
        connect: (_, _) async {
          final connection = harness.connect();
          connections.add(connection);
          return connection;
        },
      );
      final lease = servers.acquire(antigravityProfile, antigravityCredential);
      addTearDown(lease.release);
      var now = DateTime.utc(2026, 12, 21);
      final source = AntigravityCatalogSource(
        antigravityProfile,
        antigravityCredential,
        servers: servers,
        now: () => now,
      );
      addTearDown(source.close);
      Future<DraftDefaults> defaults() =>
          source.draftDefaults(directory: harness.project);
      int attempts(AntigravityTestConnection connection) => connection.commands
          .where((cmd) => cmd.contains(r'exec "$1" models'))
          .length;

      await lease.server.ready();
      final results = await Future.wait([defaults(), defaults()]);
      expect(results.every((defaults) => defaults.models.isEmpty), isTrue);
      now = now.add(const Duration(minutes: 2));
      expect((await defaults()).models, isEmpty);
      expect(attempts(connections.single), 1);
      final first = connections.single;
      first.drop();
      await until(
        () =>
            lease.server.connection != null &&
            !identical(lease.server.connection, first),
      );
      expect((await defaults()).models, isEmpty);
      expect((await defaults()).models, isEmpty);
      expect(attempts(connections.last), 1);
    },
  );

  test(
    'a timed-out model discovery is retried after cooldown on the same connection',
    () async {
      final harness = AgyHarness();
      addTearDown(harness.dispose);
      var attempts = 0;
      final connection = harness.connect()
        ..beforeRun = (command, _) async {
          if (command.contains(r'exec "$1" models') && ++attempts == 1) {
            throw TimeoutException('model discovery');
          }
        };
      final servers = AntigravityServers(
        linger: Duration.zero,
        connect: (_, _) async => connection,
      );
      var now = DateTime.utc(2026, 12, 21);
      final source = AntigravityCatalogSource(
        antigravityProfile,
        antigravityCredential,
        servers: servers,
        now: () => now,
      );
      addTearDown(source.close);
      Future<DraftDefaults> defaults() =>
          source.draftDefaults(directory: harness.project);

      expect((await defaults()).models, isEmpty);
      expect(attempts, 1);
      now = now.add(const Duration(seconds: 59));
      expect((await defaults()).models, isEmpty);
      expect(attempts, 1);
      now = now.add(const Duration(seconds: 1));
      expect((await defaults()).models, isNotEmpty);
      expect((await defaults()).models, isNotEmpty);
      expect(attempts, 2);
    },
  );

  test('draft defaults come from the kept catalog', () async {
    final harness = AgyHarness();
    addTearDown(harness.dispose);
    final servers = serversFor(harness);
    final lease = servers.acquire(antigravityProfile, antigravityCredential);
    addTearDown(lease.release);
    await lease.server.ready();
    final version = lease.server.assessment!.version!;
    final models = AntigravityModels.fromResult({
      'configOptions': [
        {
          'type': 'select',
          'id': 'model',
          'currentValue': 'gemini-4-neon',
          'options': [
            {'value': 'gemini-4-neon', 'name': 'Gemini 4 Neon'},
          ],
        },
        {
          'type': 'select',
          'id': 'thought_level',
          'currentValue': 'high',
          'options': [
            {'value': 'low', 'name': 'Low'},
            {'value': 'high', 'name': 'High'},
          ],
        },
        {
          'type': 'select',
          'id': 'mode',
          'currentValue': 'accept-edits',
          'options': [
            {'value': 'default', 'name': 'Default'},
            {'value': 'accept-edits', 'name': 'Accept edits'},
            {'value': 'plan', 'name': 'Plan'},
          ],
        },
      ],
    });
    await lease.server.data.saveCatalog(
      version,
      AntigravityCatalog.fromLive(version, models, const []),
    );
    final source = AntigravityCatalogSource(
      antigravityProfile,
      antigravityCredential,
      servers: servers,
    );
    addTearDown(source.close);
    final defaults = await source.draftDefaults(directory: harness.project);
    expect(defaults.supportsAgents, isFalse);
    expect(defaults.models.map((m) => m.id), ['gemini-4-neon']);
    expect(defaults.models.single.variants, containsAll(['low', 'high']));
    expect(defaults.selection?.modelId, 'gemini-4-neon');
    expect(defaults.selection?.modeId, 'accept-edits');
    expect(defaults.modes.map((m) => m.id), [
      'default',
      'accept-edits',
      'plan',
    ]);
    expect(antigravityProvider, 'antigravity');
  });
}
