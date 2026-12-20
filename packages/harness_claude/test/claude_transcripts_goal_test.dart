import 'dart:convert';
import 'dart:io';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_claude/harness_claude.dart';
import 'package:test/test.dart';

import 'support/claude_harness.dart';

const _harness = HarnessRef(HostId('host'), HarnessInstanceId('harness'));
const _id = '00000000-0000-4000-8000-0000000000a1';

String _uuid(int value) =>
    '00000000-0000-4000-8000-${value.toRadixString(16).padLeft(12, '0')}';

Map<String, Object?> _entry(
  int uuid,
  int? parent,
  String type,
  Map<String, Object?> body, {
  int second = 0,
}) => {
  'parentUuid': parent == null ? null : _uuid(parent),
  'isSidechain': false,
  'type': type,
  ...body,
  'uuid': _uuid(uuid),
  'timestamp': '2026-12-19T21:00:${second.toString().padLeft(2, '0')}.000Z',
  'sessionId': _id,
  'cwd': '/recording/project',
};

Map<String, Object?> _user(int uuid, int? parent, String text) =>
    _entry(uuid, parent, 'user', {
      'message': {'role': 'user', 'content': text},
    });

Map<String, Object?> _assistant(int uuid, int parent, String text) =>
    _entry(uuid, parent, 'assistant', {
      'message': {
        'id': 'msg_${_uuid(uuid)}',
        'type': 'message',
        'role': 'assistant',
        'model': 'claude-sonnet-5-5',
        'content': [
          {'type': 'text', 'text': text},
        ],
      },
    });

Map<String, Object?> _goal(
  int uuid,
  int parent, {
  required bool met,
  bool sentinel = false,
  String condition = 'say hello three times',
  String? reason,
  int second = 0,
}) => _entry(uuid, parent, 'attachment', {
  'attachment': {
    'type': 'goal_status',
    'met': met,
    if (sentinel) 'sentinel': true,
    'condition': condition,
    'reason': ?reason,
    if (met) 'iterations': 2,
  },
}, second: second);

ClaudeTranscripts _transcripts(TestHarness harness) => ClaudeTranscripts(
  shell: LocalClaudeShell(sh: harness.shellInfo.path, environment: harness.env),
  harness: _harness,
  configRoot: harness.config.path,
  version: '2.1.352',
  now: () => DateTime.utc(2026, 12, 19),
);

File _file(TestHarness harness, [String id = _id]) =>
    File('${harness.config.path}/projects/-recording-project/$id.jsonl')
      ..parent.createSync(recursive: true);

void _write(File file, Iterable<Object?> lines) => file.writeAsStringSync(
  lines
      .map((line) => line is String ? '$line\n' : '${jsonEncode(line)}\n')
      .join(),
  mode: FileMode.append,
);

void main() {
  late TestHarness harness;
  setUp(() {
    harness = TestHarness.create(availableShells().first, installClaude: false);
  });
  tearDown(() => harness.dispose());

  test('the recorded /goal transcript reports the goal active', () async {
    final source =
        Directory(
          '${repoRoot().path}/test/contract/fixtures/claude/2.1.350/'
          'transcripts-linux/goal/projects/-recording-project',
        ).listSync().whereType<File>().singleWhere(
          (file) => file.path.endsWith('.jsonl'),
        );
    final id = source.uri.pathSegments.last.replaceAll('.jsonl', '');
    _file(harness, id).writeAsBytesSync(source.readAsBytesSync());
    final goal = (await _transcripts(harness).newest(id))!.goal!;
    expect(goal.status.known, GoalStatus.active);
    expect(goal.objective, 'Say that 17 times 23 is 391.');
  });

  test('goal_status follows the goal from set to blocked to met, after the '
      'last assistant message, under one id', () async {
    final file = _file(harness);
    _write(file, [
      _user(1, null, 'hello there'),
      _goal(2, 1, met: false, sentinel: true),
      _assistant(3, 2, 'Olá (1 de 3)'),
      _goal(4, 3, met: false, reason: 'only one greeting'),
    ]);
    final transcripts = _transcripts(harness);
    final blocked = (await transcripts.newest(_id))!;
    expect(blocked.title, 'hello there');
    expect(blocked.goal!.status.known, GoalStatus.active);
    expect(blocked.goal!.reason, 'only one greeting');
    expect(blocked.goal!.id, 'claude:goal:${_uuid(2)}');

    _write(file, [
      _assistant(5, 4, 'Olá (3 de 3)'),
      _goal(6, 5, met: true, reason: 'three greetings', second: 51),
    ]);
    final met = (await transcripts.newest(_id))!.goal!;
    expect(met.status.known, GoalStatus.complete);
    expect(met.isComplete, isTrue);
    expect(met.objective, 'say hello three times');
    expect(met.reason, 'three greetings');
    expect(met.rounds, 2);
    expect(met.id, 'claude:goal:${_uuid(2)}');
    expect(met.updatedAt, DateTime.utc(2026, 12, 19, 21, 0, 51));
  });

  test('a rewound branch and a sidechain never report the goal', () async {
    _write(_file(harness), [
      _user(1, null, 'first'),
      _assistant(2, 1, 'answer'),
      // A branch rewound away from: its goal is not the conversation's.
      _user(3, 2, 'abandoned'),
      _goal(4, 3, met: false, sentinel: true, condition: 'abandoned goal'),
      {
        ..._goal(5, 2, met: false, sentinel: true, condition: 'side goal'),
        'isSidechain': true,
      },
      _user(6, 2, 'kept'),
      _assistant(7, 6, 'kept answer'),
    ]);
    expect((await _transcripts(harness).newest(_id))!.goal, isNull);
  });

  test('a large transcript read backwards still reports goal and tail '
      'title', () async {
    final file = _file(harness);
    _write(file, [
      jsonEncode({
        'type': 'api-request-blob',
        'text': 'A' * (2 * 1024 * 1024 + 1024),
      }),
      _user(1, null, 'first prompt'),
      _goal(2, 1, met: false, sentinel: true),
      _assistant(3, 2, 'done'),
      _goal(4, 3, met: true),
      {'type': 'custom-title', 'customTitle': 'Named here', 'sessionId': _id},
    ]);
    expect(file.lengthSync(), greaterThan(claudeTranscriptWholeReadLimit));
    final page = (await _transcripts(harness).newest(_id))!;
    expect(page.goal!.status.known, GoalStatus.complete);
    expect(page.title, 'Named here');
  });
}
