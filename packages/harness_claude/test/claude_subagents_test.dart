import 'dart:convert';
import 'dart:io';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_claude/harness_claude.dart';
import 'package:test/test.dart';

import 'support/claude_harness.dart';

void main() {
  const session = '00000000-0000-4000-8000-0000000000aa';
  // What Alpine has for a `grep` gives less than the others do (#787).
  final busybox = File('/usr/bin/busybox');
  for (final (shell, grep) in [
    for (final shell in availableShells()) (shell, null),
    (availableShells().first, busybox.path),
  ]) {
    test('[${shell.name}${grep == null ? '' : ', BusyBox grep'}] the '
        'sub-agents of a conversation, at any depth, name who started them '
        '(#713)', () async {
      final h = TestHarness.create(shell, installClaude: false);
      addTearDown(h.dispose);
      var path = h.env['PATH']!;
      if (grep != null) {
        final tools = Directory('${h.config.path}/tools')..createSync();
        Link('${tools.path}/grep').createSync(grep);
        path = '${tools.path}:$path';
      }
      final folder = Directory(
        '${h.config.path}/projects/subagents/$session/subagents',
      )..createSync(recursive: true);
      void write(
        String id,
        Map<String, Object?>? about,
        List<Object?> lines, {
        String within = '',
      }) {
        File('${folder.path}/${within}agent-$id.jsonl').writeAsStringSync(
          [for (final line in lines) '${jsonEncode(line)}\n'].join(),
        );
        if (about != null) {
          File(
            '${folder.path}/${within}agent-$id.meta.json',
          ).writeAsStringSync(jsonEncode(about));
        }
      }

      Map<String, Object?> said(Object? content, String time) => {
        'isSidechain': true,
        'message': {'role': 'user', 'content': content},
        'timestamp': time,
        'cwd': '/a project',
      };
      write(
        'top',
        {
          'agentType': 'Explore',
          'description': 'Look "around"\tnow',
          'toolUseId': 'toolu_1',
          'spawnDepth': 1,
          'finished': true,
        },
        [
          said('the "timestamp":"never" of it', '2026-12-25T10:00:00Z'),
          {
            'message': {
              'content': [
                {'type': 'tool_use', 'id': 'toolu_2', 'name': 'Task'},
              ],
            },
          },
        ],
      );
      write(
        'deep',
        {
          'agentType': 'general-purpose',
          'toolUseId': 'toolu_2',
          'spawnDepth': 2,
          'stoppedByUser': true,
        },
        [said('go on', '2026-12-25T10:01:00Z')],
      );
      write('bare', null, [said('?', '2026-12-25T10:02:00Z')]);
      // One in a folder below may start others too.
      Directory('${folder.path}/more').createSync();
      write('nested', null, [
        {
          'message': {
            'content': [
              {'type': 'tool_use', 'id': 'toolu_3', 'name': 'Task'},
            ],
          },
        },
      ], within: 'more/');
      write(
        'last',
        {'toolUseId': 'toolu_3', 'spawnDepth': 3},
        [said('end', '2026-12-25T10:03:00Z')],
        within: 'more/',
      );
      Link('${folder.path}/agent-link.jsonl').createSync('/etc/hostname');
      // What it is told about is never read from elsewhere.
      final elsewhere = File('${h.config.path}/elsewhere.json')
        ..writeAsStringSync('{"description":"secret"}');
      Link('${folder.path}/agent-bare.meta.json').createSync(elsewhere.path);

      final subagents = ClaudeSubagents(
        shell: LocalClaudeShell(
          sh: shell.path,
          environment: {...h.env, 'PATH': path},
        ),
        configRoot: h.config.path,
      );
      final all = {
        for (final child in await subagents.of(session)) child.id: child,
      };
      expect(all.keys, {'top', 'deep', 'bare', 'nested', 'last'});
      final (top, deep, bare) = (all['top']!, all['deep']!, all['bare']!);
      expect(all['last']!.startedBy, 'nested');
      expect(top.title, 'Look "around"\tnow');
      expect(top.kind, 'Explore');
      expect(top.directory, '/a project');
      expect(top.createdAt, DateTime.utc(2026, 12, 25, 10));
      expect(top.finished, isTrue);
      expect(top.startedBy, isNull);
      expect(deep.startedBy, 'top');
      expect(deep.finished, isTrue);
      expect(bare.title, isNull);
      expect(bare.finished, isNull);

      final harness = HarnessRef(
        const HostId('h'),
        const HarnessInstanceId('c'),
      );
      SessionRef ref(String id) =>
          SessionRef(harness.host, harness.harness, id);
      SessionInfo info(ClaudeSubagent child) => child
          .summary(harness, version: '2.1.350', readAt: DateTime.utc(2026))
          .info;
      expect(info(top).lineage.parent, ref(session));
      expect(info(deep).lineage.parent, ref('top'));
      expect(info(deep).title, 'general-purpose');

      expect((await subagents.read('deep'))?.session, session);
      expect(await subagents.read('gone'), isNull);
      expect(await subagents.read('../top'), isNull);
      expect(await subagents.of('top'), isEmpty);
    }, skip: grep == null || busybox.existsSync() ? null : 'no BusyBox here');
  }
}
