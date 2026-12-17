import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:typed_data';

import 'package:harness_codex/harness_codex.dart';

import '../../../shared/sessions/command_ids.dart';
import '../../../shared/sessions/session_terminal.dart';
import 'codex_servers.dart';

/// The terminals of one Codex server, one per project. Codex ends a process
/// with the connection that started it, so none survives a reconnect.
final class CodexTerminals {
  CodexTerminals(this._server) {
    _messages = _server.link.messages.listen(_receive);
    _changes = _server.link.changes.listen((phase) {
      if (phase == CodexLinkPhase.live) return;
      for (final terminal in _open.values) {
        terminal._end(SessionTerminalPhase.stale);
      }
      _open.clear();
    });
  }

  final CodexServer _server;
  late final StreamSubscription<CodexMessage> _messages;
  late final StreamSubscription<CodexLinkPhase> _changes;
  final _open = <String, CodexTerminal>{};
  final _opening = <String, Future<SessionTerminalSession>>{};
  bool _closed = false;

  bool get _live => !_closed && _server.link.phase == CodexLinkPhase.live;

  SessionTerminalPort port(String directory, bool Function() usable) =>
      _Port(this, directory, usable);

  void _receive(CodexMessage message) {
    if (!message.method.startsWith('process/')) return;
    final id = message.params['processHandle'];
    for (final MapEntry(key: directory, value: terminal)
        in _open.entries.toList()) {
      if (terminal.id != id) continue;
      switch (message.method) {
        case 'process/outputDelta':
          try {
            terminal._incoming.add(
              base64.decode(message.params['deltaBase64'] as String? ?? ''),
            );
          } on FormatException {
            return;
          }
        case 'process/exited':
          _open.remove(directory);
          terminal._ranOut = true;
          terminal._end(
            SessionTerminalPhase.exited,
            exitCode: jsonInt(message.params['exitCode']),
          );
      }
    }
  }

  Future<SessionTerminalSession> _start(String directory, int cols, int rows) {
    if (_opening[directory] case final opening?) return opening;
    if (_open[directory] case final known?) {
      unawaited(known.resize(cols: cols, rows: rows));
      return Future.value(known);
    }
    return _opening[directory] = _spawn(directory, cols, rows).whenComplete(() {
      // A block: returning the removed future would wait for itself.
      _opening.remove(directory)?.ignore();
    });
  }

  Future<SessionTerminalSession> _spawn(
    String directory,
    int cols,
    int rows,
  ) async {
    final terminal = CodexTerminal._(this, directory, mintCommandId().value);
    // Registered first: output may come before the answer.
    _open[directory] = terminal;
    try {
      await _server.link.call('process/spawn', {
        // The user's own shell; a login one may start in another directory.
        'command': ['/bin/sh', '-c', r'exec "${SHELL:-/bin/sh}" -i'],
        'processHandle': terminal.id,
        'cwd': directory,
        'tty': true,
        'streamStdin': true,
        'streamStdoutStderr': true,
        'outputBytesCap': null,
        'timeoutMs': null,
        'env': {'TERM': 'xterm-256color'},
        'size': {'cols': cols, 'rows': rows},
      });
    } on CodexCallException catch (error) {
      if (identical(_open[directory], terminal)) _open.remove(directory);
      terminal._end(SessionTerminalPhase.unavailable);
      // It may have started without saying so.
      if (error.failure == CodexCallFailure.unanswered) _kill(terminal);
      throw _failure(error);
    }
    // A shell may end before its start is answered.
    if (terminal._ranOut) return terminal;
    if (_closed || !identical(_open[directory], terminal)) {
      // Closed meanwhile; that kill may have come before the process.
      _kill(terminal);
      throw const SessionTerminalException(SessionTerminalFailure.stale);
    }
    terminal._set(SessionTerminalPhase.live);
    return terminal;
  }

  void _kill(CodexTerminal terminal) => _server.link.call('process/kill', {
    'processHandle': terminal.id,
  }).ignore();

  Future<void> _stop(String directory) async {
    final terminal = _open.remove(directory);
    if (terminal == null) return;
    terminal._end(SessionTerminalPhase.exited);
    try {
      await _server.link.call('process/kill', {'processHandle': terminal.id});
    } on CodexCallException catch (error) {
      // Refused: it ended by itself. Without a connection it ends anyway.
      if (error.failure == CodexCallFailure.unanswered) throw _failure(error);
    }
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await Future.wait([
      for (final directory in _open.keys.toList())
        _stop(directory).onError((_, _) {}),
    ]);
    await _messages.cancel();
    await _changes.cancel();
  }

  static SessionTerminalException _failure(CodexCallException error) =>
      SessionTerminalException(switch (error.failure) {
        CodexCallFailure.refused => SessionTerminalFailure.refused,
        CodexCallFailure.unsupported ||
        CodexCallFailure.unanswered => SessionTerminalFailure.unavailable,
        CodexCallFailure.disconnected => SessionTerminalFailure.stale,
      });
}

final class _Port implements SessionTerminalPort {
  _Port(this._terminals, this.directory, this._usable);
  final CodexTerminals _terminals;
  final bool Function() _usable;
  @override
  final String directory;

  @override
  bool get canOpen => _terminals._live && _usable();
  @override
  bool get persistent => false;
  @override
  SessionTerminalSession? get current => _terminals._open[directory];
  @override
  Future<SessionTerminalSession> open({int cols = 80, int rows = 24}) => canOpen
      ? _terminals._start(directory, cols, rows)
      : Future.error(
          const SessionTerminalException(SessionTerminalFailure.unavailable),
        );
  @override
  Future<void> closeTerminal() => _terminals._stop(directory);
}

final class CodexTerminal implements SessionTerminalSession {
  CodexTerminal._(this._terminals, this._directory, this.id) {
    // Decoded as one stream: a character may come in two pieces.
    _incoming.stream
        .transform(const Utf8Decoder(allowMalformed: true))
        .listen(_deliver);
  }

  final CodexTerminals _terminals;
  final String _directory;
  @override
  final String id;
  final _incoming = StreamController<List<int>>(sync: true);

  static const _historyLimit = 2 * 1024 * 1024;
  final _history = ListQueue<String>();
  int _kept = 0;
  int _cursor = 0;
  final _output = StreamController<String>.broadcast();
  final _phases = StreamController<SessionTerminalPhase>.broadcast();
  SessionTerminalPhase _phase = SessionTerminalPhase.connecting;
  int? _exitCode;
  bool _ranOut = false;

  @override
  int get cursor => _cursor;
  @override
  SessionTerminalPhase get phase => _phase;
  @override
  int? get exitCode => _exitCode;
  @override
  Stream<SessionTerminalPhase> get phases => _phases.stream;
  @override
  late final Stream<String> output = Stream.multi((listener) {
    _history.forEach(listener.add);
    final subscription = _output.stream.listen(
      listener.add,
      onDone: listener.close,
    );
    listener.onCancel = subscription.cancel;
  }, isBroadcast: true);

  void _deliver(String text) {
    if (text.isEmpty || _output.isClosed) return;
    _cursor += text.length;
    _history.add(text);
    _kept += text.length;
    while (_kept > _historyLimit && _history.length > 1) {
      _kept -= _history.removeFirst().length;
    }
    _output.add(text);
  }

  void _set(SessionTerminalPhase phase) {
    if (_phase == phase || _phases.isClosed) return;
    _phase = phase;
    _phases.add(phase);
  }

  void _end(SessionTerminalPhase phase, {int? exitCode}) {
    if (_phases.isClosed) return;
    _exitCode = exitCode;
    _set(phase);
    unawaited(_incoming.close());
    unawaited(_phases.close());
    unawaited(_output.close());
  }

  bool get _running => _phase == SessionTerminalPhase.live;

  final _typed = BytesBuilder(copy: false);
  Future<void>? _writing;

  /// One request at a time: Codex serves them side by side, so two keys sent
  /// together could arrive in the other order. What is typed meanwhile goes
  /// in the next one.
  Future<void> _write(List<int> bytes) {
    if (!_running || bytes.isEmpty) return Future.value();
    _typed.add(bytes);
    return _writing ??= _flush();
  }

  Future<void> _flush() async {
    // After [_write] has kept this future.
    await null;
    try {
      while (_running && _typed.isNotEmpty) {
        await _terminals._server.link.call('process/writeStdin', {
          'processHandle': id,
          'deltaBase64': base64.encode(_typed.takeBytes()),
        });
      }
    } on CodexCallException catch (error) {
      // Never typed again: part of it may have arrived.
      _typed.clear();
      throw CodexTerminals._failure(error);
    } finally {
      // At once with the last look at what was typed, so nothing waits.
      _writing = null;
    }
  }

  @override
  Future<void> sendText(String text) => _write(utf8.encode(text));
  @override
  Future<void> sendBytes(List<int> bytes) => _write(bytes);

  @override
  Future<void> resize({required int cols, required int rows}) async {
    if (!_running) return;
    try {
      await _terminals._server.link.call('process/resizePty', {
        'processHandle': id,
        'size': {'cols': cols, 'rows': rows},
      });
    } on CodexCallException {
      // The next size says it again.
    }
  }

  /// There is nothing to come back to: the process ended with its connection.
  @override
  Future<void> reconnect() async {
    if (!_running) {
      throw const SessionTerminalException(SessionTerminalFailure.notFound);
    }
  }

  @override
  Future<void> detach() async {
    // Another one may have taken its place.
    if (identical(_terminals._open[_directory], this)) {
      await _terminals._stop(_directory);
    }
  }
}
