import 'dart:convert';

/// A point in one run's output log: the generation and the byte offset just
/// after the last complete line consumed.
final class ClaudeCursor {
  ClaudeCursor({required this.runId, required this.offset}) {
    if (offset < 0) throw ArgumentError.value(offset, 'offset', 'negative');
  }

  final String runId;
  final int offset;

  @override
  bool operator ==(Object other) =>
      other is ClaudeCursor && other.runId == runId && other.offset == offset;

  @override
  int get hashCode => Object.hash(runId, offset);

  @override
  String toString() => 'ClaudeCursor($runId, $offset)';
}

/// One complete line from `out.jsonl`. [byteLength] includes its newline.
final class ClaudeLogLine {
  const ClaudeLogLine({
    required this.text,
    required this.byteLength,
    required this.offsetAfter,
  });

  final String text;
  final int byteLength;
  final int offsetAfter;
}

/// Splits a byte stream into whole lines and advances [offset] only over
/// complete lines. A trailing partial line stays buffered until its newline
/// arrives, across any number of chunks, including split UTF-8 sequences.
final class ClaudeLineSplitter {
  ClaudeLineSplitter({this.offset = 0}) : _partial = <int>[];

  /// Byte offset just after the last complete line emitted.
  int offset;
  final List<int> _partial;

  /// Bytes of the incomplete final line held for the next chunk.
  List<int> get pending => List.unmodifiable(_partial);

  /// Feeds [bytes] and returns every line completed by them.
  List<ClaudeLogLine> add(List<int> bytes) {
    final lines = <ClaudeLogLine>[];
    var start = 0;
    for (var index = 0; index < bytes.length; index++) {
      if (bytes[index] != 0x0a) continue;
      final chunk = bytes.sublist(start, index + 1);
      final total = _partial.length + chunk.length;
      final lineBytes = <int>[
        if (_partial.isNotEmpty) ..._partial,
        ...chunk.sublist(0, chunk.length - 1),
      ];
      if (lineBytes.isNotEmpty && lineBytes.last == 0x0d) {
        lineBytes.removeLast();
      }
      offset += total;
      lines.add(
        ClaudeLogLine(
          text: utf8.decode(lineBytes, allowMalformed: true),
          byteLength: total,
          offsetAfter: offset,
        ),
      );
      _partial.clear();
      start = index + 1;
    }
    if (start < bytes.length) {
      _partial.addAll(bytes.sublist(start));
    }
    return lines;
  }

  /// Gives back bytes of a line that was not from the file (the resync
  /// marker printed by the follow script).
  void retreat(int bytes) {
    if (bytes < 0 || bytes > offset) {
      throw ArgumentError.value(bytes, 'bytes', 'cannot retreat past zero');
    }
    offset -= bytes;
  }
}
