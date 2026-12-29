import 'dart:convert';
import 'dart:typed_data';

/// Whether [value] may name a session or a run in the state folder.
bool isRunId(String value) => RegExp(r'^[A-Za-z0-9-]{1,64}$').hasMatch(value);

/// Position immediately after a complete record in a run's out.jsonl.
final class RunCursor {
  RunCursor({required this.runId, required this.offset}) {
    if (!isRunId(runId) || offset < 0) throw ArgumentError();
  }
  final String runId;
  final int offset;

  @override
  bool operator ==(Object other) =>
      other is RunCursor && runId == other.runId && offset == other.offset;
  @override
  int get hashCode => Object.hash(runId, offset);
}

typedef LogLine = ({String text, int byteLength, int offsetAfter});

/// Split bytes before decoding: SSH can split even a single UTF-8 character.
final class LogLineSplitter {
  LogLineSplitter({int offset = 0}) : _offset = offset {
    if (offset < 0) throw ArgumentError.value(offset);
  }
  final _partial = BytesBuilder(copy: false);
  int _offset;
  int get offset => _offset;
  List<int> get pending => _partial.toBytes();

  List<LogLine> add(List<int> bytes) {
    final lines = <LogLine>[];
    var start = 0;
    for (var i = 0; i < bytes.length; i++) {
      if (bytes[i] != 10) continue;
      _partial.add(bytes.sublist(start, i));
      final line = _partial.takeBytes();
      _offset += line.length + 1;
      lines.add((
        text: utf8
            .decode(line, allowMalformed: true)
            .replaceFirst(RegExp(r'\r$'), ''),
        byteLength: line.length + 1,
        offsetAfter: _offset,
      ));
      start = i + 1;
    }
    if (start < bytes.length) _partial.add(bytes.sublist(start));
    return lines;
  }

  /// Exclude the synthetic resync marker from the file offset.
  void retreat(int bytes) {
    if (bytes < 0 || bytes > _offset) throw ArgumentError.value(bytes);
    _offset -= bytes;
  }
}
