import 'dart:async';
import 'dart:io';

import 'host_connection.dart';

/// A started process of this computer.
final class LocalProcess implements HostProcess {
  LocalProcess(this._process, {void Function()? kill})
    : stdin = LocalStdin(_process.stdin),
      _kill = kill ?? (() => _process.kill(ProcessSignal.sigkill));

  final Process _process;
  final void Function() _kill;

  @override
  final HostStdin stdin;
  @override
  Stream<List<int>> get stdout => _process.stdout;
  @override
  Stream<List<int>> get stderr => _process.stderr;
  @override
  late final Future<int?> exitCode = _process.exitCode.then(
    (code) => code < 0 ? null : code,
  );
  @override
  void kill() => _kill();
  @override
  void close() => kill();
}

final class LocalStdin implements HostStdin {
  LocalStdin(this._sink) {
    // The command may end without reading its input.
    unawaited(_sink.done.then<void>((_) {}, onError: (Object _) {}));
  }

  final IOSink _sink;
  bool _closed = false;

  @override
  void add(List<int> bytes) {
    if (!_closed) _sink.add(bytes);
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    try {
      await _sink.close();
    } on Object {
      // Same: the other side may already be gone.
    }
  }
}
