import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_claude/harness_claude.dart';
import 'package:test/test.dart';

/// Paths of Windows as text, told apart without Windows itself (#763).
void main() {
  const harness = HarnessRef(HostId('host'), HarnessInstanceId('claude'));

  test('a path of Windows has one form for scripts and one for people', () {
    for (final path in [r'c:\João Silva\app', 'C:/João Silva/app']) {
      expect(claudeIsAbsolute(path), isTrue);
      expect(claudeScriptPath(path), 'C:/João Silva/app');
      expect(claudeShownPath(path), r'C:\João Silva\app');
    }
    expect(claudeScriptPath(r'c:\'), 'C:/');
    expect(claudeShownPath('c:/'), r'C:\');
  });

  test('any other path and argument stays byte for byte', () {
    for (final path in [
      '/',
      '/home/me/a\\b',
      r'/home/me/C:\x',
      r'\\server\share',
      'C:',
      'C:x',
      'ab:/x',
      'https://x/y',
      '',
      r'{"a":"C:\\x"}',
    ]) {
      expect(claudeScriptPath(path), path);
      expect(claudeShownPath(path), path);
      expect(claudeIsAbsolute(path), path.startsWith('/'));
    }
    expect(claudeScriptArguments(['run', '', r'D:\a b\c', '/x\\y', '12']), [
      'run',
      '',
      'D:/a b/c',
      '/x\\y',
      '12',
    ]);
  });

  test('a conversation tells its project as Claude Code writes it', () {
    for (final (cwd, told) in [
      (r'c:\João Silva\app', r'C:\João Silva\app'),
      ('/home/me/a\\b', '/home/me/a\\b'),
    ]) {
      final line = jsonEncode({
        'type': 'user',
        'uuid': '11111111-1111-4111-8111-111111111111',
        'sessionId': '9507619d-ac28-449c-b0a6-06969ad074aa',
        'cwd': cwd,
        'message': {'role': 'user', 'content': 'hello'},
      });
      final summary = claudeTranscriptSummary(
        ClaudeTranscriptLite(
          path: 'C:/p/9507619d-ac28-449c-b0a6-06969ad074aa.jsonl',
          size: line.length,
          modifiedAt: DateTime.utc(2027),
          head: line,
          tail: line,
        ),
        harness: harness,
        version: '2.0.0',
        readAt: DateTime.utc(2027),
      );
      expect(summary!.info.project!.canonicalDirectory, told);
      expect(claudeForkTranscriptCwd(utf8.encode('$line\n')), told);
      final init = ClaudeFrame.parse(
        jsonEncode({'type': 'system', 'subtype': 'init', 'cwd': cwd}),
      );
      expect((init as SystemInit).cwd, told);
      expect(
        ClaudeAgent.fromJson({'pid': 1, 'sessionId': 's', 'cwd': cwd})!.cwd,
        told,
      );
    }
  });

  test('the output of a command is found in a folder with spaces', () {
    const path = r'C:\Users\João Silva\AppData\Local\Temp\x\tasks\b1.output';
    const words = 'running with ID: b1. Output is being written to: ';
    expect(claudeTaskOutputPath('b1', null, '$words$path. You will'), path);
    expect(claudeTaskOutputPath('b1', {'output_file': path}, null), path);
    expect(claudeTaskOutputPath('b2', null, '$words$path. You will'), isNull);
    expect(
      claudeTaskOutputPath('b1', null, '${words}C:\\x\\b1.output.'),
      isNull,
    );
    // No such thing for a server of another system.
    expect(
      claudeTaskOutputPath('b1', null, '$words/a b/tasks/b1.output.'),
      isNull,
    );
  });

  test('a command for PowerShell is shown as one for Bash', () {
    for (final tool in ['Bash', 'PowerShell']) {
      final events = ClaudeEvents(
        session: const SessionRef(
          HostId('host'),
          HarnessInstanceId('claude'),
          'session',
        ),
      );
      List<SessionEvent> project(Object line) => events.project(
        ClaudeFrame.parse(jsonEncode(line)),
        next: () => StreamPosition(id: 'i', epoch: 'e', seq: BigInt.one),
        receivedAt: DateTime.utc(2027),
      );
      final request = project({
        'type': 'control_request',
        'request_id': 'r',
        'request': {
          'subtype': 'can_use_tool',
          'tool_name': tool,
          'description': 'List the files',
          'input': {'command': 'ls', 'description': 'List the files'},
          'tool_use_id': 't',
        },
      }).whereType<InteractionOpened>().single.request;
      final subject = request.subject!.value! as ClaudeJson;
      expect(subject['command'], 'ls');
      expect(subject['input'], isEmpty);

      final shown = project({
        'type': 'assistant',
        'uuid': 'u',
        'message': {
          'id': 'm',
          'role': 'assistant',
          'content': [
            {
              'type': 'tool_use',
              'id': 't',
              'name': tool,
              'input': {'command': 'ls'},
            },
          ],
        },
      });
      expect(
        shown
            .whereType<ItemUpserted>()
            .map((event) => event.item)
            .whereType<ToolCall>()
            .single
            .kind
            .known,
        ToolKind.shell,
      );
    }
  });
}
