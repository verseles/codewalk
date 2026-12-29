import 'dart:convert';

import 'package:harness_omp/harness_omp.dart';
import 'package:test/test.dart';

import 'support/fixtures.dart';

String _chunk(int index, String data, {int count = 2, int length = 9}) =>
    jsonEncode({
      'type': 'rpc_chunk',
      'chunkId': 'c',
      'index': index,
      'count': count,
      'byteLength': length,
      'data': base64.encode(utf8.encode(data)),
    });

void main() {
  test('joins two chunks and skips what is not a frame', () {
    final reader = OmpFrameReader();
    expect(reader.add('plain text'), isNull);
    expect(reader.add('[1]'), isNull);
    expect(reader.add(_chunk(0, '{"a":')), isNull);
    expect(reader.joining, isTrue);
    expect(reader.add(_chunk(1, '"b"}')), {'a': 'b'});
    expect(reader.joining, isFalse);
  });

  test('refuses chunks out of order, interrupted, too long or too short', () {
    void refused(List<String> lines) => expect(() {
      final reader = OmpFrameReader();
      lines.forEach(reader.add);
    }, throwsFormatException);
    refused([_chunk(1, '"b"}')]);
    refused([_chunk(0, '{"a":'), _chunk(0, '{"a":')]);
    refused([_chunk(0, '{"a":'), '{"type":"ready"}']);
    refused([_chunk(0, '{"a":"too long"}')]);
    refused([_chunk(0, '{}', count: 1)]);
    refused([_chunk(0, '{}', count: 1, length: ompMaxFrameBytes + 1)]);
  });

  test('a saved file gives its branch, also from before a compaction', () {
    final file = OmpSessionFile.parse(
      recording('session_file').map((r) => jsonEncode(r.message)).join('\n'),
    );
    expect(file.title, 'Recorded name');
    expect(file.directory, '/work/project');
    expect(file.model, 'fake/fake-1');
    expect(file.lastEntryId, 'f3083bfa');
    expect(
      [
        for (final entry in file.entries)
          if (entry['message'] case {'role': final String role}) role,
      ],
      ['user', 'assistant', 'toolResult', 'assistant', 'user', 'assistant'],
    );
    expect(file.entries.where((e) => e['type'] == 'compaction'), hasLength(1));
  });

  test('follows the active branch over cut lines and a lost parent', () {
    final file = OmpSessionFile.parse('''
{"type":"session","id":"s","cwd":"/p"}
{"type":"message","id":"a","parentId":null}
{"type":"message","id":"old","parentId":"a"}
{"type":"message","id":"b","parentId":"a"}
{"type":"mess
{"type":"later","id":"c","parentId":"lost"}
{"type":"model_usage","id":"side","parentId":"old","activeLeafId":"c"}
{"type":"message","id":"cu''');
    expect(file.entries.map((e) => e['id']), ['a', 'b', 'c']);
    expect(file.lastEntryId, 'side');
  });

  test('a loop of parents ends', () {
    final file = OmpSessionFile.parse(
      '{"id":"a","parentId":"b"}\n{"id":"b","parentId":"a"}',
    );
    expect(file.entries, hasLength(2));
  });
}
