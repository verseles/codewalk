import 'dart:convert';
import 'dart:io';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_claude/harness_claude.dart';
import 'package:test/test.dart';

import 'support/claude_harness.dart';

const _harness = HarnessRef(HostId('host'), HarnessInstanceId('harness'));
const _session = '00000000-0000-4000-8000-000000000015';

String _uuid(int value) =>
    '00000000-0000-4000-8000-${value.toRadixString(16).padLeft(12, '0')}';

void _writeLine(File file, Object line) {
  file.writeAsStringSync('${jsonEncode(line)}\n', mode: FileMode.append);
}

Map<String, Object?> _user(
  int id,
  String? parent,
  Object content, {
  Map<String, Object?>? toolUseResult,
}) => {
  'type': 'user',
  'uuid': _uuid(id),
  'parentUuid': parent,
  'sessionId': _session,
  'cwd': '/recording/project',
  'timestamp': '2026-12-18T00:00:00.000Z',
  'message': {'role': 'user', 'content': content},
  'toolUseResult': ?toolUseResult,
};

Map<String, Object?> _assistant(
  int id,
  String? parent,
  String messageId,
  List<Object?> content,
) => {
  'type': 'assistant',
  'uuid': _uuid(id),
  'parentUuid': parent,
  'sessionId': _session,
  'cwd': '/recording/project',
  'timestamp': '2026-12-18T00:00:01.000Z',
  'message': {
    'id': messageId,
    'type': 'message',
    'role': 'assistant',
    'model': 'claude-sonnet-5-5',
    'content': content,
    'usage': <String, Object?>{},
  },
};

Map<String, Object?> _toolUse(
  String id,
  String name,
  Map<String, Object?> input,
) => {'type': 'tool_use', 'id': id, 'name': name, 'input': input};

void main() {
  test(
    'chunked history omits a plan that misses the transcript start',
    () async {
      final shellInfo = availableShells().first;
      final harness = TestHarness.create(shellInfo, installClaude: false);
      addTearDown(harness.dispose);
      final file = File(
        '${harness.config.path}/projects/-recording-project/$_session.jsonl',
      );
      file.parent.createSync(recursive: true);
      _writeLine(file, _user(100, null, 'start'));
      _writeLine(
        file,
        _assistant(101, _uuid(100), 'msg_early', [
          _toolUse('toolu_early', 'TaskCreate', {'subject': 'Early task'}),
        ]),
      );
      _writeLine(
        file,
        _user(
          102,
          _uuid(101),
          [
            {
              'type': 'tool_result',
              'tool_use_id': 'toolu_early',
              'content': 'Task #1 created successfully: Early task',
            },
          ],
          toolUseResult: {
            'task': {'id': '1', 'subject': 'Early task'},
          },
        ),
      );
      _writeLine(
        file,
        _assistant(103, _uuid(102), 'msg_early_answer', [
          {'type': 'text', 'text': 'early answer'},
        ]),
      );
      _writeLine(file, {
        'type': 'api-request-blob',
        'hash': 'big',
        'text': 'A' * (2 * 1024 * 1024),
      });
      var parent = _uuid(103);
      var nextId = 200;
      for (var i = 0; i < 27; i++) {
        final user = _uuid(nextId++);
        final assistant = _uuid(nextId++);
        _writeLine(file, _user(nextId - 2, parent, 'tail prompt $i'));
        _writeLine(
          file,
          _assistant(nextId - 1, user, 'msg_tail_$i', [
            {'type': 'text', 'text': 'tail answer $i'},
          ]),
        );
        parent = assistant;
      }
      final updateId = nextId++;
      _writeLine(
        file,
        _assistant(updateId, parent, 'msg_update', [
          _toolUse('toolu_update', 'TaskUpdate', {
            'taskId': '1',
            'status': 'completed',
          }),
        ]),
      );
      _writeLine(
        file,
        _user(
          nextId,
          _uuid(updateId),
          [
            {
              'type': 'tool_result',
              'tool_use_id': 'toolu_update',
              'content': 'Updated task #1 status',
            },
          ],
          toolUseResult: {
            'success': true,
            'taskId': '1',
            'updatedFields': ['status'],
            'statusChange': {'from': 'pending', 'to': 'completed'},
          },
        ),
      );
      expect(file.lengthSync(), greaterThan(2 * 1024 * 1024));
      final transcripts = ClaudeTranscripts(
        shell: LocalClaudeShell(sh: shellInfo.path, environment: harness.env),
        harness: _harness,
        configRoot: harness.config.path,
        version: '2.1.350',
      );
      final page = await transcripts.newest(_session);
      expect(page, isNotNull);
      expect(page!.items, isNotEmpty);
      expect(page.plan, isNull);
    },
  );
}
