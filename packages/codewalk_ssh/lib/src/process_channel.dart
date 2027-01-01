import 'dart:async';
import 'dart:io';

import 'byte_channel.dart';

/// The stdin and stdout of a started process of this computer. Closing it ends
/// the process, and it ends with the process.
final class ProcessChannel implements RelayedByteChannel {
  ProcessChannel(
    this._process, {
    this.patience = const Duration(seconds: 3),
    Future<void> Function(Process process) kill = _killTree,
  }) : _kill = kill {
    // The process may end without reading its input.
    unawaited(_process.stdin.done.then<void>((_) {}, onError: (Object _) {}));
    _reading = _process.stdout.listen(
      (bytes) {
        // What it started may still write after this is over.
        if (!_input.isClosed) _input.add(bytes);
      },
      onError: (Object _) {},
      onDone: () {
        _silent.complete();
        _ended();
      },
    );
    _input
      ..onPause = _reading.pause
      ..onResume = _reading.resume
      // Nobody reads it any more: a full pipe would hold the process.
      ..onCancel = () {
        if (_reading.isPaused) _reading.resume();
      };
    // Only read, so that a full pipe does not hold the process.
    _process.stderr.listen((_) {}, onError: (Object _) {});
    unawaited(
      _process.exitCode.then((_) async {
        // What it started may still read from here.
        _closeInput();
        await _lastOutput();
        _ended();
      }),
    );
  }

  final Process _process;

  /// How long the process may take to end by itself.
  final Duration patience;
  final Future<void> Function(Process process) _kill;
  final _input = StreamController<List<int>>();
  final _silent = Completer<void>();
  late final StreamSubscription<List<int>> _reading;
  bool _open = true;
  Future<void>? _closing;

  Future<int> get exitCode => _process.exitCode;

  @override
  Stream<List<int>> get input => _input.stream;

  @override
  void add(List<int> bytes) {
    if (_open) _process.stdin.add(bytes);
  }

  /// Ends its input, which a relay takes as the goodbye, and then the process
  /// itself if it goes on.
  @override
  Future<void> close() => _closing ??= () async {
    _closeInput();
    // Nobody waits for more, and a full pipe would hold the process.
    if (_reading.isPaused) _reading.resume();
    try {
      await _process.exitCode.timeout(patience);
    } on TimeoutException {
      await _kill(_process);
    }
    await _lastOutput();
    _ended();
  }();

  /// The system may tell the end of a process before the last it wrote, and
  /// what it started may hold that output open for as long as it lives.
  Future<void> _lastOutput() => _silent.future.timeout(
    const Duration(milliseconds: 500),
    onTimeout: () {},
  );

  void _closeInput() {
    if (!_open) return;
    _open = false;
    unawaited(
      _process.stdin.close().then<void>((_) {}, onError: (Object _) {}),
    );
  }

  void _ended() {
    if (!_input.isClosed) unawaited(_input.close());
  }

  /// A script of a package manager runs the real program as its child, which
  /// Windows leaves alive when only the script is killed.
  static Future<void> _killTree(Process process) async {
    if (Platform.isWindows) {
      try {
        final system = Platform.environment['SystemRoot'] ?? r'C:\Windows';
        await Process.run('$system\\System32\\taskkill.exe', [
          '/T',
          '/F',
          '/PID',
          '${process.pid}',
        ]).timeout(const Duration(seconds: 5));
      } on Object {
        // The process itself is still killed below.
      }
    }
    process.kill(ProcessSignal.sigkill);
  }
}
