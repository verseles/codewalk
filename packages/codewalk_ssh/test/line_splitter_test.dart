import 'dart:convert';

import 'package:codewalk_ssh/detached.dart';
import 'package:test/test.dart';

void main() {
  test('splits a character cut between two chunks and counts bytes', () {
    final bytes = utf8.encode('{"a":"é"}\r\n{"b":1}\npart');
    final cut = bytes.indexOf(0xc3) + 1;
    final splitter = LogLineSplitter(offset: 100);
    expect(splitter.add(bytes.sublist(0, cut)), isEmpty);
    final lines = splitter.add(bytes.sublist(cut));
    expect(lines.map((l) => l.text), ['{"a":"é"}', '{"b":1}']);
    expect(lines.last.offsetAfter, 100 + bytes.length - 4);
    expect(splitter.offset, lines.last.offsetAfter);
    expect(utf8.decode(splitter.pending), 'part');
  });

  test('a cursor names a run and never a path', () {
    expect(
      RunCursor(runId: 'a-1', offset: 0),
      RunCursor(runId: 'a-1', offset: 0),
    );
    expect(() => RunCursor(runId: '../x', offset: 0), throwsArgumentError);
    expect(() => RunCursor(runId: 'a', offset: -1), throwsArgumentError);
  });

  group('decodeRunJournal', () {
    List<int> journal(String input, String output, List<int> offsets) {
      final index = offsets.map((n) => '$n\n').join();
      return utf8.encode(
        '${utf8.encode(input).length} ${utf8.encode(output).length} '
        '${index.length} 7\n$index$input$output',
      );
    }

    test('puts each sent line after what was visible when it was sent', () {
      const output = '{"o":1}\n{"o":2}\n{"cut';
      final read = decodeRunJournal(
        journal('{"i":1}\n{"i":2}\n', output, [0, 8]),
      );
      expect(read.lines.map((l) => l.text), [
        '{"i":1}',
        '{"o":1}',
        '{"i":2}',
        '{"o":2}',
      ]);
      expect(read.lines.map((l) => l.sent), [true, false, true, false]);
      expect(read.base, 7);
      expect(read.output, 16, reason: 'a partial record is read again');
    });

    test('refuses a journal that is short or does not match', () {
      expect(
        () => decodeRunJournal(utf8.encode('nothing')),
        throwsFormatException,
      );
      final cut = journal('{"i":1}\n', '{"o":1}\n', [0]);
      expect(
        () => decodeRunJournal(cut.sublist(0, cut.length - 1)),
        throwsFormatException,
      );
      expect(
        () => decodeRunJournal(journal('{"i":1}\n', '', [])),
        throwsFormatException,
      );
    });
  });
}
