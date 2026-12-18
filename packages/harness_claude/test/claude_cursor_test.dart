import 'dart:convert';

import 'package:harness_claude/harness_claude.dart';
import 'package:test/test.dart';

void main() {
  group('ClaudeLineSplitter', () {
    test('splits lines, holds a partial last line, and counts bytes', () {
      final splitter = ClaudeLineSplitter();
      final first = splitter.add(utf8.encode('{"a":1}\n{"b":'));
      expect(first, hasLength(1));
      expect(first.single.text, '{"a":1}');
      expect(first.single.byteLength, 8);
      expect(first.single.offsetAfter, 8);
      expect(splitter.offset, 8);
      expect(utf8.decode(splitter.pending), '{"b":');

      final second = splitter.add(utf8.encode('2}\n{"c":3}\n'));
      expect(second.map((line) => line.text), ['{"b":2}', '{"c":3}']);
      expect(second.map((line) => line.offsetAfter), [16, 24]);
      expect(splitter.offset, 24);
      expect(splitter.pending, isEmpty);
    });

    test('keeps split UTF-8 sequences and CRLF together until newline', () {
      final splitter = ClaudeLineSplitter(offset: 5);
      final line = utf8.encode('{"t":"🐈"}\r\n');
      final cut = line.length - 3;
      final head = splitter.add(line.sublist(0, cut));
      expect(head, isEmpty);
      expect(splitter.offset, 5);
      final tail = splitter.add(line.sublist(cut));
      expect(tail, hasLength(1));
      expect(tail.single.text, '{"t":"🐈"}');
      expect(tail.single.byteLength, line.length);
      expect(tail.single.offsetAfter, 5 + line.length);
      expect(splitter.offset, 5 + line.length);
    });

    test('retreat restores the offset of a marker line not in the file', () {
      final splitter = ClaudeLineSplitter(offset: 10);
      final marker = utf8.encode('{"codewalk":"resync"}\n');
      final lines = splitter.add(marker);
      expect(lines.single.offsetAfter, 10 + marker.length);
      splitter.retreat(lines.single.byteLength);
      expect(splitter.offset, 10);
      expect(() => splitter.retreat(11), throwsA(isA<ArgumentError>()));
    });
  });

  group('ClaudeCursor', () {
    test('carries run id and non-negative offset with value equality', () {
      final one = ClaudeCursor(runId: 'r', offset: 12);
      expect(one, ClaudeCursor(runId: 'r', offset: 12));
      expect(one, isNot(ClaudeCursor(runId: 'r', offset: 13)));
      expect(
        () => ClaudeCursor(runId: 'r', offset: -1),
        throwsA(isA<ArgumentError>()),
      );
    });
  });
}
