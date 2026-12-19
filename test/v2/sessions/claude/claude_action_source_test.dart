import 'dart:convert';
import 'dart:io';

import 'package:codewalk/platform/sessions/claude/claude_action_source.dart';
import 'package:codewalk/platform/sessions/claude/claude_catalog_source.dart';
import 'package:codewalk/platform/sessions/claude/claude_live_directory.dart';
import 'package:codewalk/platform/sessions/claude/claude_servers.dart';
import 'package:codewalk/platform/storage/payload_store.dart';
import 'package:codewalk/shared/sessions/session_actions.dart';
import 'package:codewalk/shared/sessions/session_live_source.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_ssh/codewalk_ssh.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../../packages/harness_claude/test/support/claude_harness.dart';
import 'claude_sources_support.dart';

SessionSummary _row(SessionRef ref, String title) => SessionSummary(
  info: SessionInfo(
    ref: ref,
    title: title,
    ownership: const OwnershipInfo.unknown(reason: 'test'),
  ),
  updatedAt: DateTime.utc(2026, 12, 18),
  createdAt: DateTime.utc(2026, 12, 18),
);

Map<String, Object?> _user(
  String uuid,
  String? parent,
  Object content,
  String cwd,
  String sessionId,
) => {
  'type': 'user',
  'uuid': uuid,
  'parentUuid': parent,
  'sessionId': sessionId,
  'cwd': cwd,
  'timestamp': '2026-01-01T00:00:00.000Z',
  'message': {'role': 'user', 'content': content},
};

Map<String, Object?> _assistant(
  String uuid,
  String parent,
  String text,
  String cwd,
  String sessionId,
) => {
  'type': 'assistant',
  'uuid': uuid,
  'parentUuid': parent,
  'sessionId': sessionId,
  'cwd': cwd,
  'timestamp': '2026-01-01T00:00:01.000Z',
  'message': {
    'id': 'msg_$uuid',
    'type': 'message',
    'role': 'assistant',
    'model': 'claude-sonnet-5-5',
    'content': [
      {'type': 'text', 'text': text},
    ],
    'usage': <String, Object?>{},
  },
};

File _writeTranscript(
  TestHarness harness,
  String sessionId,
  List<Map<String, Object?>> entries,
) {
  final directory = Directory('${harness.config.path}/projects/-test')
    ..createSync(recursive: true);
  final file = File('${directory.path}/$sessionId.jsonl')
    ..writeAsStringSync('${entries.map(jsonEncode).join('\n')}\n');
  return file;
}

List<Map<String, Object?>> _jsonLines(File file) => [
  for (final line in file.readAsLinesSync())
    if (line.trim().isNotEmpty)
      Map<String, Object?>.from(jsonDecode(line) as Map),
];

final class _RemoveProbeStore implements PayloadStore {
  _RemoveProbeStore({this.fail = false});
  final bool fail;
  final removals = <String>[];

  @override
  Future<String?> read(String key) async => null;
  @override
  Future<bool> contains(String key) async => false;
  @override
  Future<PayloadWriteResult> write(String key, String value) async =>
      PayloadWriteResult.written;
  @override
  Future<void> remove(String key) async {
    removals.add(key);
    if (fail) throw StateError('unavailable');
  }
}

void main() {
  test(
    'live directory start drops the stale project trust payload once',
    () async {
      final store = _RemoveProbeStore();
      final directory = ClaudeLiveDirectory(payloads: store);
      addTearDown(directory.close);
      await Future<void>.delayed(Duration.zero);
      expect(store.removals, ['cw2.projectTrust.v1']);
    },
  );

  test('stale project trust cleanup is best-effort', () async {
    final store = _RemoveProbeStore(fail: true);
    final directory = ClaudeLiveDirectory(payloads: store);
    addTearDown(directory.close);
    await Future<void>.delayed(Duration.zero);
    expect(store.removals, ['cw2.projectTrust.v1']);
  });

  group('Claude action refusals', () {
    test('unhealthy assessments map to non-version reasons', () {
      for (final status in [
        EndpointStatus.belowMinimum,
        EndpointStatus.legacyServer,
        EndpointStatus.harnessMissing,
        EndpointStatus.unsupportedPlatform,
        EndpointStatus.sshUnsupported,
      ]) {
        expect(
          claudeActionRefusal(status),
          SessionActionReason.unsupportedPlatform,
          reason: '$status',
        );
      }
      for (final status in [
        EndpointStatus.serviceStarting,
        EndpointStatus.serviceStopping,
        EndpointStatus.serviceFailed,
        EndpointStatus.serviceUnavailable,
        EndpointStatus.unreachable,
        EndpointStatus.cancelled,
      ]) {
        expect(
          claudeActionRefusal(status),
          SessionActionReason.unavailable,
          reason: '$status',
        );
      }
      for (final status in [
        EndpointStatus.authenticationRequired,
        EndpointStatus.credentialUnusable,
        EndpointStatus.identityUnconfirmed,
        EndpointStatus.identityChanged,
        EndpointStatus.harnessSignedOut,
      ]) {
        expect(
          claudeActionRefusal(status),
          SessionActionReason.authenticationRequired,
          reason: '$status',
        );
      }
      expect(
        claudeActionRefusal(EndpointStatus.unrecognized),
        SessionActionReason.versionUnverified,
      );
      expect(claudeActionRefusal(null), SessionActionReason.versionUnverified);
      expect(
        claudeActionRefusal(EndpointStatus.compatible),
        SessionActionReason.unavailable,
      );
    });

    test('creation reasons reuse the refusal table and failure kinds', () {
      for (final status in EndpointStatus.values) {
        expect(
          claudeCreationReason(status, SessionLiveFailure.incompatibleResponse),
          claudeActionRefusal(status),
          reason: '$status',
        );
      }
      for (final failure in SessionLiveFailure.values) {
        final expected = switch (failure) {
          SessionLiveFailure.authenticationRequired ||
          SessionLiveFailure.harnessSignedOut =>
            SessionActionReason.authenticationRequired,
          SessionLiveFailure.unsupportedPlatform =>
            SessionActionReason.unsupportedPlatform,
          SessionLiveFailure.incompatibleResponse =>
            SessionActionReason.versionUnverified,
          _ => SessionActionReason.unavailable,
        };
        expect(
          claudeCreationReason(null, failure),
          expected,
          reason: '$failure',
        );
      }
    });
  });

  group('Claude action source', () {
    late TestHarness harness;
    late LocalTestConnection connection;
    late ClaudeServers servers;
    SessionRef? deletedRef;

    setUp(() {
      harness = makeClaudeHarness();
      connection = connectionFor(harness);
      servers = serversFor(connection);
      deletedRef = null;
    });

    tearDown(() async {
      await Future<void>.delayed(const Duration(milliseconds: 30));
      await harness.dispose();
    });

    test(
      'support surfaces non-version reasons for unhealthy servers',
      () async {
        final oldHarness = makeClaudeHarness(
          extraEnv: {'FAKE_CLAUDE_VERSION': '2.1.0'},
        );
        addTearDown(oldHarness.dispose);
        final oldServers = serversFor(connectionFor(oldHarness));
        final oldActions = ClaudeActionSource(
          claudeTestProfile,
          claudeTestCredential,
          servers: oldServers,
        );
        addTearDown(oldActions.close);
        expect(
          (await oldActions.support()).reason,
          SessionActionReason.unsupportedPlatform,
        );

        final unreachableServers = ClaudeServers(
          linger: Duration.zero,
          backoff: const [3600],
          connect: (_, _) async =>
              throw const SshException(SshFailure.unreachable),
        );
        final unreachable = ClaudeActionSource(
          claudeTestProfile,
          claudeTestCredential,
          servers: unreachableServers,
        );
        addTearDown(unreachable.close);
        expect(
          (await unreachable.support()).reason,
          SessionActionReason.unavailable,
        );
      },
    );

    test('createReason reports connected unhealthy servers', () async {
      Future<SessionActionReason> reasonFor(TestHarness harness) async {
        final servers = serversFor(connectionFor(harness));
        final directory = ClaudeLiveDirectory(servers: servers);
        addTearDown(directory.close);
        return directory
            .creationFor(claudeTestProfile, claudeTestCredential)
            .createReason();
      }

      final healthy = makeClaudeHarness();
      addTearDown(healthy.dispose);
      expect(await reasonFor(healthy), SessionActionReason.none);

      final old = makeClaudeHarness(extraEnv: {'FAKE_CLAUDE_VERSION': '2.1.0'});
      addTearDown(old.dispose);
      expect(await reasonFor(old), SessionActionReason.unsupportedPlatform);

      final unknown = makeClaudeHarness(
        extraEnv: {'FAKE_CLAUDE_VERSION': 'banana'},
      );
      addTearDown(unknown.dispose);
      expect(await reasonFor(unknown), SessionActionReason.versionUnverified);

      final signedOut = makeClaudeHarness(
        extraEnv: {'FAKE_CLAUDE_LOGGED_IN': '0'},
      );
      addTearDown(signedOut.dispose);
      expect(
        await reasonFor(signedOut),
        SessionActionReason.authenticationRequired,
      );

      final missing = TestHarness.create(
        availableShells().first,
        installClaude: false,
      );
      addTearDown(missing.dispose);
      expect(await reasonFor(missing), SessionActionReason.unsupportedPlatform);

      final unreachableServers = ClaudeServers(
        linger: Duration.zero,
        backoff: const [3600],
        connect: (_, _) async =>
            throw const SshException(SshFailure.unreachable),
      );
      final unreachable = ClaudeLiveDirectory(servers: unreachableServers);
      addTearDown(unreachable.close);
      expect(
        await unreachable
            .creationFor(claudeTestProfile, claudeTestCredential)
            .createReason(),
        SessionActionReason.unavailable,
      );
    });

    test('delete commits even when Claude state cleanup fails', () async {
      final sessionId = claudeUuid();
      final ref = claudeTestRef(sessionId);
      final file = _writeTranscript(harness, sessionId, [
        _user(claudeUuid(), null, 'FIRST', harness.project.path, sessionId),
      ]);
      final stateDir = Directory('${harness.stateRoot}/$sessionId')
        ..createSync(recursive: true);
      final blocked = Directory('${stateDir.path}/blocked')..createSync();
      File('${blocked.path}/keep').writeAsStringSync('keep');
      Process.runSync('chmod', ['500', blocked.path]);
      addTearDown(() {
        if (blocked.existsSync()) {
          Process.runSync('chmod', ['700', blocked.path]);
        }
        if (stateDir.existsSync()) stateDir.deleteSync(recursive: true);
      });
      final actions = ClaudeActionSource(
        claudeTestProfile,
        claudeTestCredential,
        servers: servers,
        onDeleted: (deleted) => deletedRef = deleted,
      );
      addTearDown(actions.close);
      final lease = servers.acquire(claudeTestProfile, claudeTestCredential);
      addTearDown(lease.release);
      await lease.server.ready();
      final row = _row(ref, 'Cleanup');
      lease.server.data.created[sessionId] = row;
      final revision = lease.server.data.revision;
      expect(await actions.delete(row), SessionActionOutcome.accepted);
      expect(file.existsSync(), isFalse);
      expect(deletedRef, ref);
      expect(lease.server.data.created.containsKey(sessionId), isFalse);
      expect(lease.server.data.revision, greaterThan(revision));
    });

    test(
      'action source mutations and copy never launch a claude run',
      () async {
        final sessionId = claudeUuid();
        final file = _writeTranscript(harness, sessionId, [
          _user(claudeUuid(), null, 'FIRST', harness.project.path, sessionId),
        ]);
        final connection = connectionFor(harness);
        final servers = serversFor(connection);
        final lease = servers.acquire(claudeTestProfile, claudeTestCredential);
        addTearDown(lease.release);
        await lease.server.ready();
        final actions = ClaudeActionSource(
          claudeTestProfile,
          claudeTestCredential,
          servers: servers,
        );
        addTearDown(actions.close);
        final row = _row(claudeTestRef(sessionId), 'No launch');
        expect(
          (await actions.create(directory: harness.project.path)).outcome,
          SessionActionOutcome.unavailable,
        );
        expect(
          await actions.rename(row, 'No launch renamed'),
          SessionActionOutcome.accepted,
        );
        final forked = await actions.fork(row);
        expect(forked.outcome, SessionActionOutcome.accepted);
        expect(await actions.delete(row), SessionActionOutcome.accepted);
        expect(file.existsSync(), isFalse);
        expect(
          connection.commands
              .where((command) => scriptNamesOf(command).containsKey('launch'))
              .toList(),
          isEmpty,
        );
        expect(await lease.server.runs.listRuns(), isEmpty);
      },
    );

    test('catalog cache is bypassed after rename, fork and delete', () async {
      seedScenario(harness, 'write-edit');
      const id = writeEditSessionId;
      final ref = claudeTestRef(id);
      final catalog = ClaudeCatalogSource(
        claudeTestProfile,
        claudeTestCredential,
        servers: servers,
        refreshInterval: const Duration(seconds: 30),
      );
      addTearDown(catalog.close);
      final actions = ClaudeActionSource(
        claudeTestProfile,
        claudeTestCredential,
        servers: servers,
      );
      addTearDown(actions.close);
      final lease = servers.acquire(claudeTestProfile, claudeTestCredential);
      addTearDown(lease.release);
      await lease.server.ready();

      final initial = (await catalog.list(SessionQuery()).result).items;
      final original = initial.singleWhere((row) => row.info.ref == ref);
      expect(original.info.title, isNot('Renamed title'));

      expect(
        await actions.rename(original, 'Renamed title'),
        SessionActionOutcome.accepted,
      );
      final renamed = (await catalog.list(SessionQuery()).result).items;
      expect(
        renamed.singleWhere((row) => row.info.ref == ref).info.title,
        'Renamed title',
      );

      final forked = await actions.fork(original);
      expect(forked.outcome, SessionActionOutcome.accepted);
      final copy = forked.session!;
      final listed = (await catalog.list(SessionQuery()).result).items;
      expect(listed.any((row) => row.info.ref == copy), isTrue);
      final read = await catalog.read(copy).result;
      expect(read.info.ref, copy);

      lease.server.data.created[id] = original;
      expect(await actions.delete(original), SessionActionOutcome.accepted);
      expect(lease.server.data.created.containsKey(id), isFalse);
      final after = (await catalog.list(SessionQuery()).result).items;
      expect(after.any((row) => row.info.ref == ref), isFalse);
    });

    test('fork before and after an image-only prompt', () async {
      final sessionId = claudeUuid();
      final cwd = harness.project.path;
      const data = 'QUJD';
      final u0 = claudeUuid();
      final a0 = claudeUuid();
      final imagePrompt = claudeUuid();
      final a1 = claudeUuid();
      final u2 = claudeUuid();
      final source = _writeTranscript(harness, sessionId, [
        _user(u0, null, 'FIRST', cwd, sessionId),
        _assistant(a0, u0, 'ANSWER', cwd, sessionId),
        _user(
          imagePrompt,
          a0,
          [
            {
              'type': 'image',
              'source': {
                'type': 'base64',
                'media_type': 'image/png',
                'data': data,
              },
            },
          ],
          cwd,
          sessionId,
        ),
        _assistant(a1, imagePrompt, 'SEEN', cwd, sessionId),
        _user(u2, a1, 'AFTER', cwd, sessionId),
      ]);
      final actions = ClaudeActionSource(
        claudeTestProfile,
        claudeTestCredential,
        servers: servers,
      );
      addTearDown(actions.close);
      final row = _row(claudeTestRef(sessionId), 'Image');

      final whole = await actions.fork(row);
      expect(whole.outcome, SessionActionOutcome.accepted);
      final wholeFile = File(
        '${source.parent.path}/${whole.session!.nativeId}.jsonl',
      );
      expect(wholeFile.readAsStringSync(), contains(data));

      final beforeImage = await actions.fork(row, before: ItemId(imagePrompt));
      expect(beforeImage.outcome, SessionActionOutcome.accepted);
      final beforeFile = File(
        '${source.parent.path}/${beforeImage.session!.nativeId}.jsonl',
      );
      final beforeText = beforeFile.readAsStringSync();
      expect(beforeText, isNot(contains(data)));
      expect(beforeText, isNot(contains('AFTER')));
      expect(beforeText, contains('FIRST'));

      final beforeAfter = await actions.fork(row, before: ItemId(u2));
      expect(beforeAfter.outcome, SessionActionOutcome.accepted);
      final afterImageFile = File(
        '${source.parent.path}/${beforeAfter.session!.nativeId}.jsonl',
      );
      final afterImageText = afterImageFile.readAsStringSync();
      expect(afterImageText, contains(data));
      expect(afterImageText, isNot(contains('AFTER')));
    });

    test('fork before a message keeps tool_use and tool_result paired '
        'across an empty older page', () async {
      final sessionId = claudeUuid();
      final cwd = harness.project.path;
      final u0 = claudeUuid();
      final a1 = claudeUuid();
      final r1 = claudeUuid();
      final u2 = claudeUuid();
      final source = _writeTranscript(harness, sessionId, [
        _user(u0, null, 'FIRST', cwd, sessionId),
        {
          'type': 'assistant',
          'uuid': a1,
          'parentUuid': u0,
          'sessionId': sessionId,
          'cwd': cwd,
          'timestamp': '2026-01-01T00:00:01.000Z',
          'message': {
            'id': 'msg_a1',
            'type': 'message',
            'role': 'assistant',
            'model': 'claude-sonnet-5-5',
            'content': [
              {
                'type': 'tool_use',
                'id': 'toolu_pair',
                'name': 'Read',
                'input': {'file_path': '/project/a'},
              },
            ],
            'usage': <String, Object?>{},
          },
        },
        _user(
          r1,
          a1,
          [
            {
              'type': 'tool_result',
              'tool_use_id': 'toolu_pair',
              'content': 'file body',
            },
          ],
          cwd,
          sessionId,
        ),
        _user(u2, r1, 'SECOND', cwd, sessionId),
      ]);
      final actions = ClaudeActionSource(
        claudeTestProfile,
        claudeTestCredential,
        servers: servers,
        pageSize: 1,
      );
      addTearDown(actions.close);
      final row = _row(claudeTestRef(sessionId), 'Tools');
      final forked = await actions.fork(row, before: ItemId(u2));
      expect(forked.outcome, SessionActionOutcome.accepted);
      final copy = File(
        '${source.parent.path}/${forked.session!.nativeId}.jsonl',
      );
      final entries = _jsonLines(copy);
      expect(
        entries.any(
          (entry) =>
              entry['type'] == 'user' &&
              jsonEncode(entry).contains('tool_result') &&
              jsonEncode(entry).contains('toolu_pair'),
        ),
        isTrue,
      );
      expect(jsonEncode(entries), isNot(contains('SECOND')));
    });

    test('fork loops past an empty older history page', () async {
      final sessionId = claudeUuid();
      final cwd = harness.project.path;
      final u0 = claudeUuid();
      final a1 = claudeUuid();
      final attachment = claudeUuid();
      final u2 = claudeUuid();
      final source = _writeTranscript(harness, sessionId, [
        _user(u0, null, 'FIRST', cwd, sessionId),
        _assistant(a1, u0, 'ANSWER', cwd, sessionId),
        {
          'type': 'attachment',
          'uuid': attachment,
          'parentUuid': a1,
          'sessionId': sessionId,
          'cwd': cwd,
          'timestamp': '2026-01-01T00:00:02.000Z',
          'attachment': {'type': 'environment'},
        },
        _user(u2, attachment, 'SECOND', cwd, sessionId),
      ]);
      final actions = ClaudeActionSource(
        claudeTestProfile,
        claudeTestCredential,
        servers: servers,
        pageSize: 1,
      );
      addTearDown(actions.close);
      final row = _row(claudeTestRef(sessionId), 'Pages');
      final forked = await actions.fork(row, before: ItemId(u2));
      expect(forked.outcome, SessionActionOutcome.accepted);
      final copy = File(
        '${source.parent.path}/${forked.session!.nativeId}.jsonl',
      );
      final text = copy.readAsStringSync();
      expect(text, contains('FIRST'));
      expect(text, isNot(contains('SECOND')));
    });
  });
}
