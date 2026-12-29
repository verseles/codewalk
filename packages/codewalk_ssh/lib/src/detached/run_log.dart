import 'dart:async';
import 'dart:convert';

import 'host_shell.dart';
import 'line_splitter.dart';

typedef RunJournalLine = ({String text, bool sent});

/// What `runShJournal` printed, read after the first [input], [output] and
/// [index] bytes. Merge by the stdout offset observed under the writer lock,
/// before each stdin record reached the run. The returned output size never
/// goes past a partial record.
({int input, int output, int index, int base, List<RunJournalLine> lines})
decodeRunJournal(
  List<int> bytes, {
  int input = 0,
  int output = 0,
  int index = 0,
}) {
  final end = bytes.indexOf(10);
  if (end < 0) throw const FormatException('Missing journal header');
  final sizes = ascii
      .decode(bytes.sublist(0, end))
      .split(' ')
      .map(int.parse)
      .toList();
  final [inSize, outSize, indexSize, base] = sizes;
  final inputStart = end + 1 + indexSize - index;
  final outputStart = inputStart + inSize - input;
  if (bytes.length != outputStart + outSize - output) {
    throw const FormatException('Short journal');
  }
  final offsets = const LineSplitter()
      .convert(ascii.decode(bytes.sublist(end + 1, inputStart)))
      .map(int.parse)
      .toList();
  final sent = const LineSplitter().convert(
    utf8.decode(bytes.sublist(inputStart, outputStart)),
  );
  if (offsets.length != sent.length || offsets.any((n) => n > outSize)) {
    throw const FormatException('Journal mismatch');
  }
  final splitter = LogLineSplitter(offset: output);
  final lines = splitter.add(bytes.sublist(outputStart));
  var n = 0;
  final merged = <RunJournalLine>[];
  void inputs(int until) {
    while (n < sent.length && offsets[n] <= until) {
      merged.add((text: sent[n++], sent: true));
    }
  }

  for (final line in lines) {
    inputs(line.offsetAfter - line.byteLength);
    merged.add((text: line.text, sent: false));
  }
  inputs(outSize);
  return (
    input: inSize,
    output: splitter.offset,
    index: indexSize,
    base: base,
    lines: merged,
  );
}

sealed class RunAttachmentEvent {}

final class RunLogLineEvent<M> extends RunAttachmentEvent {
  RunLogLineEvent(this.message, this.cursor);
  final M message;
  final RunCursor cursor;
}

final class RunResyncRequired extends RunAttachmentEvent {}

/// Reads what a run logs from a cursor on, with each line read by `parse`.
final class RunAttachment<M> {
  RunAttachment(this._cursor, this._process, this._parse) {
    unawaited(_read());
  }
  final HostShellProcess? _process;
  final M Function(String line) _parse;
  final _events = StreamController<RunAttachmentEvent>();
  Stream<RunAttachmentEvent> get events => _events.stream;
  RunCursor _cursor;
  RunCursor get cursor => _cursor;
  final _done = Completer<void>();
  Future<void> get done => _done.future;
  bool _closed = false;
  Future<void> _read() async {
    final p = _process;
    try {
      if (p == null) {
        _events.add(RunResyncRequired());
        return;
      }
      unawaited(p.stderr.drain<void>().catchError((Object _) {}));
      final splitter = LogLineSplitter(offset: cursor.offset);
      var resync = false;
      await for (final bytes in p.stdout) {
        if (_closed) break;
        for (final line in splitter.add(bytes)) {
          if (line.text == '{"codewalk":"resync"}') {
            resync = true;
            _events.add(RunResyncRequired());
            continue;
          }
          final msg = _parse(line.text);
          _cursor = RunCursor(runId: cursor.runId, offset: line.offsetAfter);
          _events.add(RunLogLineEvent<M>(msg, cursor));
        }
      }
      if (await p.exitCode == 5 && !resync && !_closed) {
        _events.add(RunResyncRequired());
      }
    } on Object catch (error, stack) {
      if (!_closed) _events.addError(error, stack);
    } finally {
      if (!_closed) p?.kill();
      _closed = true;
      unawaited(_events.close());
      _done.complete();
    }
  }

  Future<void> close() async {
    if (!_closed) {
      _closed = true;
      _process?.kill();
    }
    await done;
  }
}
