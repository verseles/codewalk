import 'dart:convert';
import 'dart:io';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_claude/harness_claude.dart';
import 'package:test/test.dart';

import 'support/claude_harness.dart';

void main() {
  for (final shell in availableShells()) {
    group('[${shell.name}] what a background command prints (#730)', () {
      late ClaudeShell remote;
      late File file;
      setUp(() {
        final harness = TestHarness.create(shell, installClaude: false);
        addTearDown(harness.dispose);
        remote = harness.runs().shell;
        file = File('${harness.temp.path}/tasks/b1.output')
          ..createSync(recursive: true);
      });

      test('is read page by page, while it grows', () async {
        file.writeAsStringSync('line 1\nação\n');
        var page = (await readClaudeTaskOutput(remote, file.path, limit: 9))!;
        // The page ends inside "ç", which comes whole with the next.
        expect((page.output, page.cursor, page.size), ('line 1\na', 8, 14));
        expect(page.hasMore, isTrue);
        page = (await readClaudeTaskOutput(remote, file.path, cursor: 8))!;
        expect((page.output, page.cursor), ('ção\n', 14));
        page = (await readClaudeTaskOutput(remote, file.path, cursor: 14))!;
        expect((page.output, page.hasMore), ('', false));
        file.writeAsStringSync('more', mode: FileMode.append);
        page = (await readClaudeTaskOutput(remote, file.path, cursor: 14))!;
        expect((page.output, page.size), ('more', 18));
      });

      test('that is not text never stops the paging', () async {
        file.writeAsBytesSync([0xff, 0xfe, 0x80, 0x80]);
        var page = (await readClaudeTaskOutput(remote, file.path, limit: 1))!;
        expect(page.cursor, 1);
        file.writeAsBytesSync([0x61, 0xff]);
        page = (await readClaudeTaskOutput(remote, file.path))!;
        expect(page.hasMore, isFalse);
      });

      test('is read from no other file', () async {
        final secret = File('${file.parent.parent.path}/secret')
          ..writeAsStringSync('secret');
        final link = '${file.parent.path}/b2.output';
        Link(link).createSync(secret.path);
        for (final path in [
          secret.path,
          link,
          '${file.parent.path}/../tasks/b1.output',
          '${file.parent.path}/gone.output',
          'tasks/b1.output',
        ]) {
          expect(
            await readClaudeTaskOutput(remote, path),
            isNull,
            reason: path,
          );
        }
      });
    });
  }

  group('where it is', () {
    late ClaudeEvents events;
    late void Function(Object) read;
    setUp(() {
      events = ClaudeEvents(
        session: const SessionRef(
          HostId('host'),
          HarnessInstanceId('harness'),
          'session',
        ),
      );
      var seq = BigInt.zero;
      read = (line) => events.project(
        ClaudeFrame.parse(jsonEncode(line)),
        next: () =>
            StreamPosition(id: 'id', epoch: 'epoch', seq: seq += BigInt.one),
        receivedAt: DateTime.utc(2026),
      );
      read({
        'type': 'assistant',
        'uuid': 'u1',
        'session_id': 'session',
        'message': {
          'id': 'm1',
          'role': 'assistant',
          'content': [
            {
              'type': 'tool_use',
              'id': 'tool',
              'name': 'Bash',
              'input': {'command': 'make'},
            },
          ],
        },
      });
    });
    void result(String content, [Object? details]) => read({
      'type': 'user',
      'uuid': 'u2',
      'session_id': 'session',
      'tool_use_result': ?details,
      'message': {
        'role': 'user',
        'content': [
          {'type': 'tool_result', 'tool_use_id': 'tool', 'content': content},
        ],
      },
    });
    const path = '/tmp/claude-1001/-p/s/tasks/b1.output';

    test('comes with the result, in words or not', () {
      result('Started', {
        'backgroundTaskId': 'b1',
        'backgroundOutputPath': path,
      });
      expect(events.taskOutput('b1'), path);
    });

    test('comes in the words of an older one', () {
      result(
        'Command running in background with ID: b1. Output is being written '
        'to: $path. You will be notified when it completes.',
      );
      expect(events.taskOutput('b1'), path);
    });

    test('is not what a foreground command prints', () {
      result(
        'Command running in background with ID: b1. Output is being written '
        'to: $path.',
        {'stdout': 'x', 'stderr': ''},
      );
      expect(events.taskOutput('b1'), isNull);
    });

    test('comes with the end', () {
      read({
        'type': 'system',
        'subtype': 'task_notification',
        'task_id': 'b1',
        'status': 'completed',
        'output_file': path,
      });
      expect(events.taskOutput('b1'), path);
    });

    test('is not what a command prints about another file', () {
      result('ok\nOutput is being written to: /home/me/tasks/b9.output.');
      expect(events.taskOutput('b9'), isNull);
    });

    test('is no file kept elsewhere', () {
      result('x', {'backgroundTaskId': 'b1', 'backgroundOutputPath': '/etc/x'});
      expect(events.taskOutput('b1'), isNull);
    });

    test('is known after a resync', () {
      result('x', {'backgroundTaskId': 'b1', 'backgroundOutputPath': path});
      final next = ClaudeEvents(session: events.session)..followOutputs(events);
      expect(next.taskOutput('b1'), path);
    });
  });
}
