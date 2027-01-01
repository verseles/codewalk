import 'dart:async';
import 'dart:io';

import 'claude_shell.dart';

/// What `claudeFollowScript` does, for a run of this computer on Windows: the
/// output of the run from a byte on, as it grows, without a process that looks
/// only once a second. It answers as the script: `resync` and the code 5 when
/// it is another run or less is there.
final class ClaudeFileLog implements ClaudeProcess {
  /// [arguments] are the script's: the run's folder, its id and the byte.
  ClaudeFileLog(
    List<String> arguments, {
    this.pace = const Duration(milliseconds: 100),
  }) {
    _output = StreamController<List<int>>(onResume: _wake, onCancel: kill);
    unawaited(_follow(arguments));
  }

  /// How long it waits at the end before it looks again.
  final Duration pace;
  late final StreamController<List<int>> _output;
  final _exit = Completer<int?>();
  Completer<void>? _waiting;
  Timer? _turn;
  bool _ended = false;

  static const _resync = '{"codewalk":"resync"}\n';

  @override
  Stream<List<int>> get stdout => _output.stream;
  @override
  final Stream<List<int>> stderr = const Stream.empty();
  @override
  final ClaudeStdin stdin = const _NoInput();

  /// Ends only after the file is closed: Windows deletes no open file.
  @override
  Future<int?> get exitCode => _exit.future;

  @override
  void kill() {
    _ended = true;
    _wake();
  }

  void _wake() {
    _turn?.cancel();
    final waiting = _waiting;
    _waiting = null;
    waiting?.complete();
  }

  /// Until somebody wakes it, or for [time].
  Future<void> _wait([Duration? time]) {
    final waiting = _waiting = Completer<void>();
    if (time != null) _turn = Timer(time, _wake);
    return waiting.future;
  }

  Future<void> _follow(List<String> arguments) async {
    int? code;
    try {
      code = await _read(arguments);
    } on FileSystemException {
      code = 1;
    }
    if (code == 5 && !_ended) _output.add(_resync.codeUnits);
    _ended = true;
    // Nobody may be listening, and then it never tells its end.
    unawaited(_output.close());
    _exit.complete(code);
  }

  Future<int?> _read(List<String> arguments) async {
    final [folder, run, from] = arguments;
    final offset = int.parse(from);
    final output = File('$folder/out.jsonl');
    try {
      final meta = await File('$folder/meta').readAsLines();
      final told = meta.where((line) => line.startsWith('run=')).firstOrNull;
      if (told != 'run=$run' || await output.length() < offset) return 5;
    } on FileSystemException {
      return 5;
    }
    final file = await output.open();
    try {
      await file.setPosition(offset);
      while (!_ended) {
        if (_output.isPaused) {
          await _wait();
          continue;
        }
        final bytes = await file.read(64 * 1024);
        if (_ended) break;
        bytes.isEmpty ? await _wait(pace) : _output.add(bytes);
      }
      return null;
    } finally {
      await file.close();
    }
  }
}

final class _NoInput implements ClaudeStdin {
  const _NoInput();
  @override
  void add(List<int> bytes) {}
  @override
  Future<void> close() async {}
}
