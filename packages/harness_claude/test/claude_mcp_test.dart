import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_claude/harness_claude.dart';
import 'package:test/test.dart';

import 'support/claude_harness.dart';

void main() {
  for (final shell in availableShells()) {
    group('[${shell.name}] the MCP servers of a project (#725)', () {
      late TestHarness harness;
      late File kept;
      late File calls;
      setUp(() {
        harness = TestHarness.create(shell);
        addTearDown(harness.dispose);
        kept = File('${harness.temp.path}/mcp.json');
        calls = File('${harness.temp.path}/calls');
        harness.env['FAKE_CLAUDE_MCP'] = kept.path;
        harness.env['FAKE_CLAUDE_INVOCATIONS'] = calls.path;
      });

      ClaudeMcp open({
        String? project,
        Duration settle = const Duration(seconds: 5),
        Duration idle = const Duration(minutes: 5),
        Duration warmUp = Duration.zero,
        Duration deadline = const Duration(seconds: 30),
      }) {
        final mcp = ClaudeMcp(
          harness.runs().shell,
          claudePath: harness.claudePath,
          directory: project ?? harness.project.path,
          warmUp: warmUp,
          deadline: deadline,
          settle: settle,
          pace: const Duration(milliseconds: 20),
          idle: idle,
        );
        addTearDown(mcp.close);
        return mcp;
      }

      void configured(List<Map<String, Object?>> servers) =>
          kept.writeAsStringSync(jsonEncode(servers));
      String stateOf(String name) =>
          (jsonDecode(kept.readAsStringSync()) as List)
                  .cast<Map<String, Object?>>()
                  .firstWhere((s) => s['name'] == name)['status']!
              as String;

      test('are told with their state and no configuration', () async {
        configured([
          {
            'name': 'good',
            'status': 'connected',
            'serverInfo': {'name': 'x', 'title': 'Good one'},
            'config': {
              'env': {'TOKEN': 'SENTINEL'},
            },
          },
          {
            'name': 'bad',
            'status': 'failed',
            'error': 'no https://h.example/a?key=SENTINEL now',
          },
          {'name': 'login', 'status': 'needs-auth'},
          {'name': 'new', 'status': 'odd'},
          {'name': 'late', 'status': 'pending', 'ready': 'connected'},
        ]);
        final mcp = open();
        final rows = await mcp.list();
        expect(
          [for (final row in rows) (row.name, row.status.known)],
          [
            ('good', McpServerStatus.connected),
            ('bad', McpServerStatus.failed),
            ('login', McpServerStatus.needsSignIn),
            ('new', null),
            // It was waited for.
            ('late', McpServerStatus.connected),
          ],
        );
        expect(rows.first.title, 'Good one');
        expect(rows[1].problem, 'no https://h.example/a now');
        expect(rows[2].signIn, McpSignInSupport.elsewhere);
        await mcp.list();
        final argv = (jsonDecode(calls.readAsLinesSync().single) as List)
            .cast<String>();
        expect(argv, containsAll(['-p', '--no-session-persistence']));
        expect(argv, contains('{"disableAllHooks":true}'));
      });

      test('one that never starts does not hold the list', () async {
        configured([
          {'name': 'slow', 'status': 'pending'},
        ]);
        final rows = await open(
          settle: const Duration(milliseconds: 100),
        ).list();
        expect(rows.single.status.known, McpServerStatus.starting);
      });

      test('are turned on and off, once', () async {
        configured([
          {'name': 'a', 'status': 'connected'},
          {'name': 'bad', 'status': 'failed', 'error': 'ENOENT'},
        ]);
        final mcp = open();
        const done = (change: ClaudeMcpChange.done, detail: null);
        expect(await mcp.setEnabled('a', enabled: false), done);
        expect(stateOf('a'), 'disabled');
        expect(await mcp.setEnabled('a', enabled: false), done);
        expect(await mcp.setEnabled('a', enabled: true), done);
        expect(stateOf('a'), 'connected');
        // One that is on and failed is tried again, not turned on.
        expect(await mcp.setEnabled('bad', enabled: true), (
          change: ClaudeMcpChange.refused,
          detail: 'ENOENT',
        ));
        expect(await mcp.setEnabled('bad', enabled: false), done);
        expect(stateOf('bad'), 'disabled');
        expect(
          (await mcp.setEnabled('gone', enabled: false)).change,
          ClaudeMcpChange.notSent,
        );
      });

      test('of the account are waited for before one is turned off', () async {
        configured([
          {'name': 'cloud', 'status': 'connected', 'account': true},
        ]);
        final mcp = open(warmUp: const Duration(seconds: 2));
        final answer = await mcp.setEnabled('cloud', enabled: false);
        expect(answer.change, ClaudeMcpChange.done);
        expect(stateOf('cloud'), 'disabled');
      });

      test('that are on now but do not connect are not refused', () async {
        configured([
          {'name': 'x', 'status': 'disabled', 'broken': 'ENOENT'},
        ]);
        final mcp = open();
        final answer = await mcp.setEnabled('x', enabled: true);
        expect(answer.change, ClaudeMcpChange.done);
        expect((await mcp.list()).single.status.known, McpServerStatus.failed);
      });

      test('are no longer read once closed', () async {
        configured([
          {'name': 'slow', 'status': 'pending'},
        ]);
        final mcp = open(settle: const Duration(seconds: 20));
        final read = mcp.list();
        final watch = Stopwatch()..start();
        Timer(const Duration(milliseconds: 300), mcp.close);
        await expectLater(read, throwsA(isA<ClaudeMcpException>()));
        expect(watch.elapsed, lessThan(const Duration(seconds: 10)));
      });

      test('are asked of another process when one stops answering', () async {
        configured([
          {'name': 'a', 'status': 'connected', 'mute': true},
        ]);
        final mcp = open(deadline: const Duration(seconds: 2));
        await expectLater(
          mcp.list(),
          throwsA(
            isA<ClaudeMcpException>().having(
              (e) => e.failure,
              'why',
              ClaudeMcpFailure.timeout,
            ),
          ),
        );
        await Future<void>.delayed(const Duration(seconds: 2));
        expect(await mcp.list(), hasLength(1));
        expect(calls.readAsLinesSync(), hasLength(2));
      });

      test('that cannot be told say why', () async {
        Matcher failed(ClaudeMcpFailure failure) => throwsA(
          isA<ClaudeMcpException>().having((e) => e.failure, 'why', failure),
        );
        await expectLater(
          open(project: '/no/such/folder').list(),
          failed(ClaudeMcpFailure.folderMissing),
        );
        harness.env.remove('FAKE_CLAUDE_MCP');
        await expectLater(open().list(), failed(ClaudeMcpFailure.unsupported));
      });

      test('need no process once unused, and get another', () async {
        configured([
          {'name': 'a', 'status': 'connected'},
        ]);
        final mcp = open(idle: const Duration(milliseconds: 50));
        await mcp.list();
        await Future<void>.delayed(const Duration(milliseconds: 300));
        expect(await mcp.list(), hasLength(1));
        expect(calls.readAsLinesSync(), hasLength(2));
        mcp.close();
        await expectLater(mcp.list(), throwsA(isA<ClaudeMcpException>()));
      });
    });
  }
}
