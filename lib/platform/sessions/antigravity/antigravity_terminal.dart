import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_ssh/codewalk_ssh.dart';

import '../../../shared/sessions/command_ids.dart';
import '../../../shared/sessions/session_terminal.dart';
import 'antigravity_files.dart';
import 'antigravity_servers.dart';

abstract interface class AntigravityPty {
  Stream<List<int>> get stdout;
  Stream<List<int>> get stderr;
  Future<int?> get exitCode;
  void send(List<int> bytes);
  void resize(int cols, int rows);
  void close();
}

typedef AntigravityPtyOpener =
    Future<AntigravityPty> Function(
      SshConnection connection, {
      required String command,
      required int cols,
      required int rows,
    });

Future<AntigravityPty> _openSshPty(
  SshConnection connection, {
  required String command,
  required int cols,
  required int rows,
}) async => _SshPty(
  await connection.shell(width: cols, height: rows, command: command),
);

final class _SshPty implements AntigravityPty {
  _SshPty(this._process);
  final SshProcess _process;

  @override
  Stream<List<int>> get stdout => _process.stdout;
  @override
  Stream<List<int>> get stderr => _process.stderr;
  @override
  Future<int?> get exitCode => _process.exitCode;
  @override
  void send(List<int> bytes) => _process.stdin.add(bytes);
  @override
  void resize(int cols, int rows) => _process.resize(cols, rows);
  @override
  void close() {
    try {
      _process.kill();
    } finally {
      _process.close();
    }
  }
}

/// Where a terminal of [server] opens; null on this computer, where nothing
/// gives the app a terminal of its own.
SshConnection? antigravityTerminalConnection(AntigravityServer server) =>
    switch (server.connection) {
      final SshConnection ssh => ssh,
      _ => null,
    };

/// One PTY per project on one server. The shared terminal UI describes
/// non-persistent terminals: this shell ends with its SSH connection.
final class AntigravityTerminals {
  AntigravityTerminals(
    this._connection, {
    AntigravityPtyOpener open = _openSshPty,
  }) : _open = open;

  AntigravityTerminals.forServer(AntigravityServer server)
    : this(() => antigravityTerminalConnection(server));

  final SshConnection? Function() _connection;
  final AntigravityPtyOpener _open;
  final _terminals = <String, _AntigravityTerminal>{};
  SshConnection? _watchedConnection;
  bool _closed = false;

  static Map<String, Capability> capabilities({required bool available}) => {
    if (available)
      TerminalCapabilities.pty: Capability(
        support: const OpenValue.known(Support.native),
        verified: true,
      ),
  };

  SessionTerminalPort port(String directory, bool Function() usable) =>
      _AntigravityTerminalPort(
        this,
        antigravityCleanAbsolute(directory) ?? directory,
        usable,
      );

  SshConnection? get _live {
    if (_closed) return null;
    final current = _connection();
    if (current != null && identical(current, _endedConnection)) return null;
    if (!identical(current, _watchedConnection)) {
      _endConnection();
      if (current != null) {
        _watchedConnection = current;
        void dropped() {
          if (identical(_watchedConnection, current)) _endConnection();
        }

        unawaited(
          current.done.then((_) => dropped(), onError: (Object _) => dropped()),
        );
      }
    }
    return current;
  }

  SshConnection? _endedConnection;

  void _endConnection() {
    if (_watchedConnection != null) _endedConnection = _watchedConnection;
    _watchedConnection = null;
    for (final terminal in _terminals.values.toList()) {
      terminal._end(SessionTerminalPhase.stale);
    }
  }

  Future<SessionTerminalSession> _start(
    String directory,
    int cols,
    int rows,
    bool Function() usable,
  ) async {
    final connection = _live;
    if (connection == null ||
        !usable() ||
        antigravityCleanAbsolute(directory) == null) {
      throw const SessionTerminalException(SessionTerminalFailure.unavailable);
    }
    if (_terminals[directory] case final known?) {
      final session = await known._opened.future;
      if (!usable()) {
        throw const SessionTerminalException(SessionTerminalFailure.stale);
      }
      await session.resize(cols: cols, rows: rows);
      return session;
    }
    final terminal = _terminals[directory] = _AntigravityTerminal(
      onEnd: (ended) {
        if (identical(_terminals[directory], ended)) {
          _terminals.remove(directory);
        }
      },
    );
    final script =
        'cd ${shellQuote(directory)} || exit 1\n'
        r'''TERM=xterm-256color; export TERM; exec "${SHELL:-/bin/sh}" -i''';
    final command = '/bin/sh -c ${shellQuote(script)}';
    unawaited(() async {
      try {
        final pty = await _open(
          connection,
          command: command,
          cols: cols,
          rows: rows,
        );
        if (!identical(_live, connection) || !usable()) {
          terminal._end(SessionTerminalPhase.stale);
        }
        terminal._bind(pty);
      } on Object catch (error) {
        final failure = switch (error) {
          SshException(failure: SshFailure.channelRefused) =>
            SessionTerminalPhase.refused,
          SshException(failure: SshFailure.disconnected) =>
            SessionTerminalPhase.stale,
          _ => SessionTerminalPhase.unavailable,
        };
        terminal._end(failure);
      }
    }());
    return terminal._opened.future;
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _endConnection();
  }
}

final class _AntigravityTerminalPort implements SessionTerminalPort {
  _AntigravityTerminalPort(this._terminals, this.directory, this._usable);

  final AntigravityTerminals _terminals;
  final bool Function() _usable;
  @override
  final String directory;

  @override
  bool get canOpen =>
      _usable() &&
      antigravityCleanAbsolute(directory) != null &&
      _terminals._live != null;
  @override
  bool get persistent => false;
  @override
  SessionTerminalSession? get current {
    if (!canOpen) return null;
    return _terminals._terminals[directory];
  }

  @override
  Future<SessionTerminalSession> open({int cols = 80, int rows = 24}) =>
      _terminals._start(directory, cols, rows, _usable);

  @override
  Future<void> closeTerminal() async {
    await current?.detach();
  }
}

final class _AntigravityTerminal implements SessionTerminalSession {
  _AntigravityTerminal({required void Function(_AntigravityTerminal) onEnd})
    : _onEnd = onEnd;
  final void Function(_AntigravityTerminal) _onEnd;
  final _opened = Completer<SessionTerminalSession>();
  AntigravityPty? _pty;
  bool _ended = false;
  final _readers = <StreamSubscription<String>>[];
  final _drains = <Completer<void>>[];

  @override
  final id = mintCommandId().value;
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

  static const _historyLimit = 2 * 1024 * 1024;
  final _history = ListQueue<String>();
  int _kept = 0;
  int _cursor = 0;
  int? _exitCode;
  SessionTerminalPhase _phase = SessionTerminalPhase.connecting;
  final _output = StreamController<String>.broadcast();
  final _phases = StreamController<SessionTerminalPhase>.broadcast();

  void _deliver(String text) {
    if (text.isEmpty || _ended) return;
    _cursor += text.length;
    final kept = text.length > _historyLimit
        ? text.substring(text.length - _historyLimit)
        : text;
    _history.add(kept);
    _kept += kept.length;
    while (_kept > _historyLimit) {
      _kept -= _history.removeFirst().length;
    }
    _output.add(text);
  }

  void _bind(AntigravityPty pty) {
    if (_ended) {
      _closePty(pty);
      return;
    }
    _pty = pty;
    for (final stream in [pty.stdout, pty.stderr]) {
      final done = Completer<void>();
      _drains.add(done);
      _readers.add(
        // SSH exposes Stream<Uint8List>; transform checks the narrower
        // element type at runtime. Bind the decoder to the byte stream.
        const Utf8Decoder(allowMalformed: true)
            .bind(stream)
            .listen(
              _deliver,
              onDone: done.complete,
              onError: (Object _) => _end(SessionTerminalPhase.unavailable),
            ),
      );
    }
    _phase = SessionTerminalPhase.live;
    _phases.add(_phase);
    _opened.complete(this);
    final drained = Future.wait([for (final drain in _drains) drain.future]);
    unawaited(() async {
      try {
        final code = await pty.exitCode;
        // Keep final terminal output even if exit status arrived first.
        await drained;
        _end(SessionTerminalPhase.exited, exitCode: code);
      } on Object {
        _end(SessionTerminalPhase.unavailable);
      }
    }());
  }

  void _end(SessionTerminalPhase phase, {int? exitCode}) {
    if (_ended) return;
    _ended = true;
    _phase = phase;
    _exitCode = exitCode;
    _onEnd(this);
    if (!_opened.isCompleted) {
      _opened.completeError(
        SessionTerminalException(switch (phase) {
          SessionTerminalPhase.refused => SessionTerminalFailure.refused,
          SessionTerminalPhase.exited ||
          SessionTerminalPhase.stale => SessionTerminalFailure.stale,
          _ => SessionTerminalFailure.unavailable,
        }),
      );
    }
    _phases.add(phase);
    unawaited(_phases.close());
    unawaited(_output.close());
    for (final reader in _readers) {
      reader.cancel().ignore();
    }
    _readers.clear();
    for (final drain in _drains) {
      if (!drain.isCompleted) drain.complete();
    }
    _drains.clear();
    if (_pty case final pty?) _closePty(pty);
    _pty = null;
  }

  static void _closePty(AntigravityPty pty) {
    try {
      pty.close();
    } on Object {
      // A dropped channel has already closed the shell.
    }
  }

  @override
  Future<void> sendText(String text) => sendBytes(utf8.encode(text));
  @override
  Future<void> sendBytes(List<int> bytes) async {
    if (bytes.isEmpty) return;
    try {
      _pty?.send(bytes);
    } on Object {
      throw const SessionTerminalException(SessionTerminalFailure.unavailable);
    }
  }

  @override
  Future<void> resize({required int cols, required int rows}) async {
    try {
      _pty?.resize(cols, rows);
    } on Object {
      // The next size says it again.
    }
  }

  @override
  Future<void> reconnect() async {
    if (_phase != SessionTerminalPhase.live) {
      throw const SessionTerminalException(SessionTerminalFailure.notFound);
    }
  }

  @override
  Future<void> detach() async => _end(SessionTerminalPhase.exited);
}
