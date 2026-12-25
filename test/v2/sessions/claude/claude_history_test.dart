import 'dart:io';

import 'package:codewalk/platform/sessions/claude/claude_history_source.dart';
import 'package:codewalk/platform/sessions/claude/claude_servers.dart';
import 'package:codewalk/shared/sessions/session_history_source.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_ssh/codewalk_ssh.dart';
import 'package:flutter_test/flutter_test.dart';

import 'claude_sources_support.dart';

void main() {
  test('history pages are newest first and equal the transcript parser '
      'with its cursors', () async {
    final harness = makeClaudeHarness();
    addTearDown(harness.dispose);
    seedScenario(harness, 'write-edit');
    final connection = connectionFor(harness);
    final servers = serversFor(connection);
    final history = ClaudeHistorySource(
      claudeTestProfile,
      claudeTestCredential,
      claudeTestRef(writeEditSessionId),
      servers: servers,
      pageSize: 2,
    );
    addTearDown(() async {
      history.close();
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    final expected = transcriptsFor(harness, pageSize: 2);

    String? cursor;
    var pages = 0;
    while (true) {
      final result =
          await (cursor == null ? history.read() : history.read(cursor: cursor))
              .result;
      final page = cursor == null
          ? await expected.newest(writeEditSessionId)
          : await expected.older(writeEditSessionId, HistoryCursor(cursor));
      expect(page, isNotNull);
      expect(result.session, claudeTestRef(writeEditSessionId));
      expect(result.version, '2.1.350');
      expect(
        result.page.items.map(describeItem).toList(),
        page!.items.map(describeItem).toList(),
      );
      expect(result.page.nextCursor, page.olderCursor?.value);
      pages++;
      final next = result.page.nextCursor;
      if (next == null) break;
      cursor = next;
    }
    expect(pages, greaterThan(1));

    await expectLater(
      history.read(cursor: 'not-a-cursor').result,
      throwsA(
        isA<SessionHistoryException>().having(
          (error) => error.failure,
          'failure',
          SessionHistoryFailure.invalidCursor,
        ),
      ),
    );
    await expectLater(
      history.read(cursor: '-1').result,
      throwsA(
        isA<SessionHistoryException>().having(
          (error) => error.failure,
          'failure',
          SessionHistoryFailure.invalidCursor,
        ),
      ),
    );
    final missing = historyFor(
      connection,
      '00000000-0000-4000-8000-000000000099',
      servers: servers,
    );
    await expectLater(
      missing.read().result,
      throwsA(
        isA<SessionHistoryException>().having(
          (error) => error.failure,
          'failure',
          SessionHistoryFailure.notFound,
        ),
      ),
    );
    missing.close();
  });

  test('a child transcript is read-only history attributed to its Task '
      'call', () async {
    final harness = makeClaudeHarness();
    addTearDown(harness.dispose);
    seedScenario(harness, 'task');
    final connection = connectionFor(harness);
    final servers = serversFor(connection);
    final child = historyFor(connection, taskAgentId, servers: servers);
    final parent = historyFor(connection, taskSessionId, servers: servers);
    addTearDown(() async {
      child.close();
      parent.close();
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    final expected = transcriptsFor(harness);

    final childPage = await child.read().result;
    final wantChild = await expected.newest(taskAgentId);
    expect(wantChild, isNotNull);
    expect(
      childPage.page.items.map(describeItem).toList(),
      wantChild!.items.map(describeItem).toList(),
    );
    expect(
      childPage.page.items.whereType<UserInput>().single.text,
      'SCRIPT:text sub',
    );
    expect(
      childPage.page.items.whereType<AssistantText>().single.text,
      '17*23 is **391**.',
    );

    final parentPage = await parent.read().result;
    final task = parentPage.page.items.whereType<ToolCall>().singleWhere(
      (tool) => tool.rawName == 'Task',
    );
    expect(task.kind.known, ToolKind.subagent);
    expect(task.child?.nativeId, taskAgentId);
    expect(task.childEvidenceValid, isTrue);
  });

  test('history failures map authentication, unreachable, not found, '
      'incompatible and dropped connections', () async {
    final harness = makeClaudeHarness();
    addTearDown(harness.dispose);
    seedScenario(harness, 'text');
    final connection = connectionFor(harness);
    final servers = serversFor(connection);
    final history = historyFor(connection, textSessionId, servers: servers);
    addTearDown(() async {
      history.close();
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    expect((await history.read().result).page.items, isNotEmpty);

    final bad = ClaudeHistorySource(
      claudeTestProfile,
      EndpointCredential(kind: EndpointAuthKind.sshLogin, secret: 'bad'),
      claudeTestRef(textSessionId),
      servers: servers,
    );
    await expectLater(
      bad.read().result,
      throwsA(
        isA<SessionHistoryException>().having(
          (error) => error.failure,
          'failure',
          SessionHistoryFailure.authenticationRequired,
        ),
      ),
    );
    bad.close();

    final wrongHarness = ClaudeHistorySource(
      claudeTestProfile,
      claudeTestCredential,
      SessionRef(
        const HostId('other_host'),
        claudeTestHarness.harness,
        textSessionId,
      ),
      servers: servers,
    );
    await expectLater(
      wrongHarness.read().result,
      throwsA(
        isA<SessionHistoryException>().having(
          (error) => error.failure,
          'failure',
          SessionHistoryFailure.incompatibleResponse,
        ),
      ),
    );
    wrongHarness.close();

    final unreachableServers = ClaudeServers(
      linger: Duration.zero,
      backoff: const [3600],
      connect: (_, _) async => throw const SshException(SshFailure.unreachable),
    );
    final unreachable = ClaudeHistorySource(
      claudeTestProfile,
      claudeTestCredential,
      claudeTestRef(textSessionId),
      servers: unreachableServers,
    );
    await expectLater(
      unreachable.read().result,
      throwsA(
        isA<SessionHistoryException>().having(
          (error) => error.failure,
          'failure',
          SessionHistoryFailure.connection,
        ),
      ),
    );
    unreachable.close();

    connection.drop();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    await expectLater(
      history.read().result,
      throwsA(
        isA<SessionHistoryException>().having(
          (error) => error.failure,
          'failure',
          SessionHistoryFailure.connection,
        ),
      ),
    );

    final oldHarness = makeClaudeHarness(
      extraEnv: {'FAKE_CLAUDE_VERSION': '2.1.0'},
    );
    addTearDown(oldHarness.dispose);
    final oldConn = connectionFor(oldHarness);
    final old = historyFor(oldConn, textSessionId);
    addTearDown(() async {
      old.close();
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    await expectLater(
      old.read().result,
      throwsA(
        isA<SessionHistoryException>().having(
          (error) => error.failure,
          'failure',
          SessionHistoryFailure.incompatibleResponse,
        ),
      ),
    );
  });

  test(
    'history browsing starts no runtime and reads no credential file',
    () async {
      final harness = makeClaudeHarness();
      addTearDown(harness.dispose);
      seedScenario(harness, 'task');
      seedScenario(harness, 'write-edit');
      File(
        '${harness.config.path}/.credentials.json',
      ).writeAsStringSync('{"accessToken":"hidden"}');
      File(
        '${harness.config.path}/.claude.json',
      ).writeAsStringSync('{"account":"hidden"}');
      File(
        '${harness.config.path}/projects/-recording-project/.credentials.json',
      ).writeAsStringSync('{"hidden":true}');
      final files = LocalTestFiles('${harness.temp.path}/fs/home');
      final connection = connectionFor(harness);
      final servers = serversFor(connection);
      final catalog = catalogFor(
        connection,
        servers: servers,
        refreshInterval: Duration.zero,
        files: (_) async => files,
      );
      final writeHistory = historyFor(
        connection,
        writeEditSessionId,
        servers: servers,
        pageSize: 2,
      );
      final childHistory = historyFor(
        connection,
        taskAgentId,
        servers: servers,
      );
      addTearDown(() async {
        catalog.close();
        writeHistory.close();
        childHistory.close();
        await Future<void>.delayed(const Duration(milliseconds: 20));
      });

      final first = await catalog.list(SessionQuery()).result;
      expect(first.items.map((row) => row.info.title).toList()..sort(), [
        'SCRIPT:task',
        'SCRIPT:write',
      ]);
      final initialCommands = [...connection.commands];
      connection.commands.clear();

      await catalog.list(SessionQuery()).result;
      await catalog.read(claudeTestRef(taskSessionId)).result;
      await catalog.projects().result;
      await catalog.activity();
      String? cursor;
      var historyPages = 0;
      while (true) {
        final page =
            await (cursor == null
                    ? writeHistory.read()
                    : writeHistory.read(cursor: cursor))
                .result;
        historyPages++;
        final next = page.page.nextCursor;
        if (next == null) break;
        cursor = next;
      }
      expect(historyPages, greaterThan(1));
      await childHistory.read().result;

      const forbiddenTokens = [
        '.credentials.json',
        '.claude.json',
        'find-generic-password',
        'keychain',
        'secret-tool',
      ];
      for (final command in [...initialCommands, ...connection.commands]) {
        for (final token in forbiddenTokens) {
          expect(command.contains(token), isFalse, reason: token);
        }
      }

      final commands = connection.commands;
      expect(commands, isNotEmpty);
      final names = <String>{};
      for (final command in commands) {
        final found = scriptNamesOf(command).keys.toSet();
        expect(found, hasLength(1), reason: '$found');
        expect(
          found.difference({
            'sessions',
            'locate',
            'read',
            'runs',
            'work',
            'agents',
            'icons',
          }),
          isEmpty,
          reason: '$found',
        );
        names.addAll(found);
        if (found.contains('read')) {
          expect(
            command.contains("sh '${harness.config.path}' 'projects/"),
            isTrue,
            reason: 'read script must stay under projects/',
          );
        }
      }
      expect(names, containsAll(['sessions', 'read', 'runs', 'agents']));
      expect(names, isNot(contains('launch')));
      expect(names, isNot(contains('write')));
      expect(names, isNot(contains('stop')));
      expect(files.accessed, isEmpty);
      expect(Directory(harness.stateRoot).existsSync(), isFalse);
    },
  );
}
