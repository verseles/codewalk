import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_claude/src/claude_session_cut.dart';
import 'package:test/test.dart';

import 'support/claude_sessions_support.dart';

String _id(int n) => '00000000-0000-4000-8000-${'$n'.padLeft(12, '0')}';

void main() {
  Map<String, Object?> line(
    int n,
    int? parent,
    String type, {
    String? text,
    Map<String, Object?> more = const {},
  }) => {
    'type': type,
    'uuid': _id(n),
    'parentUuid': parent == null ? null : _id(parent),
    'isSidechain': false,
    'timestamp': '2026-12-25T10:00:${'$n'.padLeft(2, '0')}Z',
    if (text != null)
      'message': {
        'role': type,
        if (type == 'assistant') 'id': 'msg_$n',
        'content': type == 'assistant'
            ? [
                {'type': 'text', 'text': text},
              ]
            : text,
      },
    ...more,
  };
  ClaudeCutPoint? cut(List<Map<String, Object?>> lines, int boundary) =>
      claudeCutPoint(
        utf8.encode(lines.map(jsonEncode).join('\n')),
        ItemId(_id(boundary)),
        harness: sessionHarnessRef,
        version: '2.1.358',
      );
  final talk = [
    line(1, null, 'user', text: 'one'),
    line(2, 1, 'assistant', text: 'first'),
    line(3, 2, 'attachment'),
    line(4, 3, 'user', text: 'two'),
    line(5, 4, 'assistant', text: 'second'),
    line(6, 5, 'user', text: 'three'),
  ];

  test('resumes at the message before, never at an attachment (#724)', () {
    final found = cut(talk, 4)!;
    expect(found.resumeAt, _id(2));
    expect([for (final id in found.dropped) id.value], [_id(4), _id(6)]);
    expect(cut(talk, 6)!.resumeAt, _id(5));
  });

  test('has no place before the first prompt or for what is no prompt', () {
    expect(cut(talk, 1), isNull);
    expect(cut(talk, 2), isNull);
    expect(cut(talk, 9), isNull);
  });

  test('sees the conversation as it is now, not a branch it left', () {
    // The next prompt went on from the first answer.
    final moved = [...talk, line(7, 2, 'user', text: 'instead')];
    expect(cut(moved, 4), isNull);
    expect([for (final id in cut(moved, 7)!.dropped) id.value], [_id(7)]);
  });

  test('does not reach past a compaction', () {
    final compacted = [
      ...talk,
      line(
        7,
        null,
        'system',
        more: {'subtype': 'compact_boundary', 'logicalParentUuid': _id(6)},
      ),
      line(8, 7, 'user', text: 'summary', more: {'isCompactSummary': true}),
      line(9, 8, 'user', text: 'four'),
    ];
    expect(cut(compacted, 4), isNull);
    expect(cut(compacted, 9)!.resumeAt, _id(8));
  });
}
