import 'dart:async';
import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_net/codewalk_net.dart';
import 'package:crypto/crypto.dart';
import 'package:harness_opencode/harness_opencode.dart';

import '../../shared/sessions/session_terminal.dart';
import '../storage/payload_store.dart';

/// Persists only CodeWalk-owned PTY IDs (never tickets, cursors, or output)
/// keyed by profile ID and canonical project directory (#291).
String terminalStorageKey(String profileId, String directory) {
  final digest = sha256.convert(utf8.encode('$profileId\x00$directory'));
  return 'cw2.pty.v1.$digest';
}

/// Profile-scoped interactive PTY lane for OpenCode v2 (#291).
///
/// Enforces:
/// - at most one CodeWalk-owned PTY per canonical directory;
/// - single-flight creation/attach so rapid taps never spawn duplicate PTYs;
/// - never adopts arbitrary PTYs from `GET /api/pty`;
/// - minimize/detach/slot-dispose close only the local socket, never DELETE;
/// - only explicit [closeTerminal] sends `DELETE /api/pty/:id`.
final class OpenCodeTerminalLane {
  OpenCodeTerminalLane({
    required this.profileId,
    required OpenCodePtyClient client,
    required bool Function() currentBinding,
    required this.ptySupported,
    this.payloads,
    this.reconnectDelays = const [
      Duration(milliseconds: 250),
      Duration(milliseconds: 750),
      Duration(milliseconds: 1500),
    ],
  }) : _client = client,
       _currentBinding = currentBinding;

  final String profileId;
  final OpenCodePtyClient _client;
  final bool Function() _currentBinding;
  final bool ptySupported;
  final PayloadStore? payloads;
  final List<Duration> reconnectDelays;

  final _sessions = <String, _OpenCodeTerminalSession>{};
  final _opening = <String, Future<SessionTerminalSession>>{};
  final _closeEpoch = <String, int>{};
  bool _closed = false;

  bool get _usable => !_closed && _currentBinding();

  SessionTerminalPort portFor({
    required String directory,
    required bool Function() usable,
    required bool Function() supportsPty,
  }) => _OpenCodeTerminalPort(
    lane: this,
    directory: directory,
    usable: usable,
    supportsPty: supportsPty,
  );

  SessionTerminalSession? currentFor(String directory) => _sessions[directory];

  Future<SessionTerminalSession> open({
    required String directory,
    required bool Function() usable,
    int cols = 80,
    int rows = 24,
  }) {
    if (!_usable || !usable() || !ptySupported) {
      return Future.error(
        const SessionTerminalException(SessionTerminalFailure.unavailable),
      );
    }
    final existing = _sessions[directory];
    if (existing != null &&
        existing.phase != SessionTerminalPhase.exited &&
        existing.phase != SessionTerminalPhase.stale) {
      final sizeChanged = existing._cols != cols || existing._rows != rows;
      existing._cols = cols;
      existing._rows = rows;
      if (existing.phase == SessionTerminalPhase.live ||
          existing.phase == SessionTerminalPhase.connecting ||
          existing.phase == SessionTerminalPhase.reconnecting) {
        if (sizeChanged && existing.phase == SessionTerminalPhase.live) {
          unawaited(existing.resize(cols: cols, rows: rows));
        }
        return Future.value(existing);
      }
      return existing.reconnect().then((_) => existing);
    }
    final inFlight = _opening[directory];
    if (inFlight != null) return inFlight;

    final epoch = _closeEpoch[directory] ?? 0;
    final future = _openOnce(
      directory: directory,
      usable: usable,
      cols: cols,
      rows: rows,
      epoch: epoch,
    );
    _opening[directory] = future;
    future.whenComplete(() {
      if (identical(_opening[directory], future)) {
        _opening.remove(directory);
      }
    }).ignore();
    return future;
  }

  Future<SessionTerminalSession> _openOnce({
    required String directory,
    required bool Function() usable,
    required int cols,
    required int rows,
    required int epoch,
  }) async {
    _checkUsable(usable);
    void checkEpoch() {
      if ((_closeEpoch[directory] ?? 0) != epoch) {
        throw const SessionTerminalException(SessionTerminalFailure.cancelled);
      }
    }

    var knownId = _sessions[directory]?.id;
    knownId ??= await _readStoredPtyId(directory);
    _checkUsable(usable);
    checkEpoch();

    OpenCodePtyInfo? verified;
    if (knownId != null) {
      try {
        final info = await _client.get(directory: directory, ptyId: knownId);
        if (info.running) {
          verified = info;
        } else {
          await _clearStoredPtyId(directory);
        }
      } on OpenCodePtyException catch (error) {
        if (error.failure == OpenCodePtyFailure.notFound) {
          await _clearStoredPtyId(directory);
        } else {
          throw _mapError(error);
        }
      }
    }
    _checkUsable(usable);
    checkEpoch();

    final OpenCodePtyInfo active;
    final created = verified == null;
    if (verified != null) {
      active = verified;
    } else {
      try {
        active = await _client.create(directory: directory);
      } on OpenCodePtyException catch (error) {
        throw _mapError(error);
      }
      if ((_closeEpoch[directory] ?? 0) != epoch || !_usable || !usable()) {
        // Explicit closeTerminal raced with create: clean up the new PTY so it
        // is never left orphaned on the server.
        try {
          await _client.remove(directory: directory, ptyId: active.id);
        } on Object {
          // Best-effort orphan cleanup.
        }
        checkEpoch();
        _checkUsable(usable);
      }
      await _writeStoredPtyId(directory, active.id);
    }
    _checkUsable(usable);
    checkEpoch();

    final old = _sessions.remove(directory);
    if (old != null && old.id != active.id) {
      await old.disposeLocal();
    }
    final session = _OpenCodeTerminalSession(
      lane: this,
      directory: directory,
      id: active.id,
      usable: usable,
      initialCols: cols,
      initialRows: rows,
      initialCursor: created ? null : 0,
    );
    _sessions[directory] = session;
    await session.attach();
    return session;
  }

  Future<void> closeTerminal({
    required String directory,
    required bool Function() usable,
  }) async {
    _closeEpoch[directory] = (_closeEpoch[directory] ?? 0) + 1;
    final session = _sessions.remove(directory);
    final ptyId = session?.id ?? await _readStoredPtyId(directory);
    if (session != null) {
      await session.disposeLocal();
    }
    await _clearStoredPtyId(directory);
    if (ptyId == null || !_usable || !usable()) return;
    try {
      await _client.remove(directory: directory, ptyId: ptyId);
    } on OpenCodePtyException catch (error) {
      if (error.failure == OpenCodePtyFailure.notFound) return;
      throw _mapError(error);
    }
  }

  /// Detaches every local WebSocket on slot shutdown without deleting remote
  /// server-hosted PTY processes.
  void close() {
    if (_closed) return;
    _closed = true;
    for (final session in _sessions.values.toList()) {
      unawaited(session.disposeLocal());
    }
    _sessions.clear();
    _opening.clear();
  }

  void _checkUsable(bool Function() usable) {
    if (!_usable || !usable()) {
      throw const SessionTerminalException(SessionTerminalFailure.stale);
    }
  }

  Future<String?> _readStoredPtyId(String directory) async {
    final store = payloads;
    if (store == null) return null;
    try {
      final decoded = await store.readJson(
        terminalStorageKey(profileId, directory),
      );
      if (decoded is Map<String, Object?>) {
        final id = decoded['ptyId'];
        if (id is String && id.isNotEmpty) return id;
      }
    } on Object {
      // Unreadable persistence falls back cleanly to creating a fresh PTY.
    }
    return null;
  }

  Future<void> _writeStoredPtyId(String directory, String ptyId) async {
    final store = payloads;
    if (store == null) return;
    try {
      await store.writeJson(terminalStorageKey(profileId, directory), {
        'ptyId': ptyId,
      });
    } on Object {
      // Non-fatal: in-memory ownership stays intact for this profile session.
    }
  }

  Future<void> _clearStoredPtyId(String directory) async {
    final store = payloads;
    if (store == null) return;
    try {
      await store.remove(terminalStorageKey(profileId, directory));
    } on Object {
      // Ignore storage cleanup errors.
    }
  }

  static SessionTerminalException _mapError(OpenCodePtyException error) =>
      SessionTerminalException(switch (error.failure) {
        OpenCodePtyFailure.notFound => SessionTerminalFailure.notFound,
        OpenCodePtyFailure.refused => SessionTerminalFailure.refused,
        OpenCodePtyFailure.authRequired => SessionTerminalFailure.authRequired,
        OpenCodePtyFailure.cancelled => SessionTerminalFailure.cancelled,
        OpenCodePtyFailure.stale => SessionTerminalFailure.stale,
        OpenCodePtyFailure.unavailable ||
        OpenCodePtyFailure.incompatibleResponse =>
          SessionTerminalFailure.unavailable,
      });
}

final class _OpenCodeTerminalPort implements SessionTerminalPort {
  _OpenCodeTerminalPort({
    required this.lane,
    required this.directory,
    required this.usable,
    required this.supportsPty,
  });

  final OpenCodeTerminalLane lane;
  @override
  final String directory;
  final bool Function() usable;
  final bool Function() supportsPty;

  @override
  bool get canOpen =>
      lane._usable && lane.ptySupported && usable() && supportsPty();

  @override
  bool get persistent => true;

  @override
  SessionTerminalSession? get current => lane.currentFor(directory);

  @override
  Future<SessionTerminalSession> open({int cols = 80, int rows = 24}) =>
      lane.open(directory: directory, usable: usable, cols: cols, rows: rows);

  @override
  Future<void> closeTerminal() =>
      lane.closeTerminal(directory: directory, usable: usable);
}

final class _OpenCodeTerminalSession implements SessionTerminalSession {
  _OpenCodeTerminalSession({
    required this.lane,
    required this.directory,
    required this.id,
    required this.usable,
    required int initialCols,
    required int initialRows,
    int? initialCursor,
  }) : _cols = initialCols,
       _rows = initialRows,
       _requestedCursor = initialCursor;

  final OpenCodeTerminalLane lane;
  final String directory;
  @override
  final String id;
  final bool Function() usable;

  final _output = StreamController<String>.broadcast();
  final _phases = StreamController<SessionTerminalPhase>.broadcast();

  SessionTerminalPhase _phase = SessionTerminalPhase.idle;
  int? _exitCode;
  int? _requestedCursor;
  PtyCursorAssembler _assembler = PtyCursorAssembler();
  EndpointWebSocket? _socket;
  StreamSubscription<WebSocketMessage>? _socketSub;
  RequestCancellation? _connectCancel;
  Timer? _reconnectTimer;
  int _reconnectAttempt = 0;
  bool _disposed = false;
  bool _detachedByUser = false;

  int _cols;
  int _rows;
  bool _resizing = false;
  (int, int)? _pendingResize;

  @override
  int get cursor => _assembler.cursor;

  @override
  SessionTerminalPhase get phase => _phase;

  @override
  int? get exitCode => _exitCode;

  @override
  Stream<String> get output => _output.stream;

  @override
  Stream<SessionTerminalPhase> get phases => _phases.stream;

  void _setPhase(SessionTerminalPhase next, {int? exitCode}) {
    if (_disposed) return;
    final changed = _phase != next || _exitCode != exitCode;
    _phase = next;
    if (exitCode != null) _exitCode = exitCode;
    if (changed && !_phases.isClosed) {
      _phases.add(next);
    }
  }

  Future<void> attach() async {
    if (_disposed) return;
    _detachedByUser = false;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    await _closeSocketOnly();
    if (!lane._usable || !usable()) {
      _setPhase(SessionTerminalPhase.stale);
      throw const SessionTerminalException(SessionTerminalFailure.stale);
    }
    _setPhase(
      _reconnectAttempt == 0
          ? SessionTerminalPhase.connecting
          : SessionTerminalPhase.reconnecting,
    );
    final cancel = _connectCancel = RequestCancellation();
    final cursorToSend = _assembler.replayComplete
        ? _assembler.cursor
        : _requestedCursor;
    final EndpointWebSocket socket;
    try {
      socket = await lane._client.connectSocket(
        directory: directory,
        ptyId: id,
        cursor: cursorToSend,
        cancellation: cancel,
      );
    } on OpenCodePtyException catch (error) {
      if (_disposed || cancel.isCancelled) return;
      if (error.failure == OpenCodePtyFailure.notFound) {
        await lane._clearStoredPtyId(directory);
        _setPhase(SessionTerminalPhase.exited);
      } else if (error.failure == OpenCodePtyFailure.refused) {
        _setPhase(SessionTerminalPhase.refused);
      } else {
        _setPhase(SessionTerminalPhase.unavailable);
      }
      throw OpenCodeTerminalLane._mapError(error);
    }
    if (_disposed || cancel.isCancelled) {
      await socket.close();
      return;
    }
    _socket = socket;
    _requestedCursor = cursorToSend;
    _assembler = PtyCursorAssembler(initialCursor: cursorToSend ?? 0);
    _reconnectAttempt = 0;
    _setPhase(SessionTerminalPhase.live);
    unawaited(resize(cols: _cols, rows: _rows));

    _socketSub = socket.messages.listen(
      _onMessage,
      onError: (_) => _onSocketEnded(socket, hadError: true),
      onDone: () => _onSocketEnded(socket, hadError: false),
      cancelOnError: false,
    );
  }

  void _onMessage(WebSocketMessage message) {
    if (_disposed) return;
    final event = _assembler.handle(message);
    switch (event) {
      case PtyOutputFrame(:final text):
        if (!_output.isClosed && text.isNotEmpty) {
          _output.add(text);
        }
      case PtyCursorSynced():
        break;
      case PtyProtocolError():
        // Detach and reconnect once from the last good cursor.
        final socket = _socket;
        if (socket != null) {
          unawaited(_closeSocketOnly());
          _scheduleReconnect();
        }
    }
  }

  void _onSocketEnded(EndpointWebSocket socket, {required bool hadError}) {
    if (_disposed || !identical(_socket, socket)) return;
    _socket = null;
    unawaited(_socketSub?.cancel());
    _socketSub = null;
    if (_detachedByUser) {
      _setPhase(SessionTerminalPhase.idle);
      return;
    }
    final code = socket.closeCode;
    if (code == 1000 || code == 4404) {
      unawaited(lane._clearStoredPtyId(directory));
      _setPhase(SessionTerminalPhase.exited);
      return;
    }
    if (!lane._usable || !usable()) {
      _setPhase(SessionTerminalPhase.stale);
      return;
    }
    _scheduleReconnect();
  }

  void _scheduleReconnect() {
    if (_disposed || _detachedByUser) return;
    if (_reconnectAttempt >= lane.reconnectDelays.length) {
      _setPhase(SessionTerminalPhase.unavailable);
      return;
    }
    final delay = lane.reconnectDelays[_reconnectAttempt++];
    _setPhase(SessionTerminalPhase.reconnecting);
    _reconnectTimer?.cancel();
    _reconnectTimer = Timer(delay, () {
      if (_disposed || _detachedByUser) return;
      unawaited(
        attach().catchError((Object _) {
          if (!_disposed &&
              _phase != SessionTerminalPhase.exited &&
              _phase != SessionTerminalPhase.refused &&
              _phase != SessionTerminalPhase.stale) {
            _scheduleReconnect();
          }
        }),
      );
    });
  }

  @override
  Future<void> sendText(String text) async {
    final socket = _socket;
    if (_disposed || socket == null || socket.isClosed) return;
    try {
      await socket.sendText(text);
    } on Object {
      // Socket drop will surface through onDone/onError.
    }
  }

  @override
  Future<void> sendBytes(List<int> bytes) async {
    final socket = _socket;
    if (_disposed || socket == null || socket.isClosed) return;
    try {
      await socket.sendBytes(bytes);
    } on Object {
      // Socket drop will surface through onDone/onError.
    }
  }

  @override
  Future<void> resize({required int cols, required int rows}) async {
    if (_disposed || cols < 1 || rows < 1) return;
    _cols = cols;
    _rows = rows;
    if (_phase == SessionTerminalPhase.exited ||
        _phase == SessionTerminalPhase.stale) {
      return;
    }
    if (_resizing) {
      _pendingResize = (cols, rows);
      return;
    }
    _resizing = true;
    try {
      var target = (cols, rows);
      while (!_disposed && lane._usable && usable()) {
        _pendingResize = null;
        try {
          await lane._client.resize(
            directory: directory,
            ptyId: id,
            cols: target.$1,
            rows: target.$2,
          );
        } on OpenCodePtyException catch (error) {
          if (error.failure == OpenCodePtyFailure.notFound) {
            await lane._clearStoredPtyId(directory);
            _setPhase(SessionTerminalPhase.exited);
          }
          return;
        } on Object {
          return;
        }
        final next = _pendingResize;
        if (next == null) break;
        target = next;
      }
    } finally {
      _resizing = false;
    }
  }

  @override
  Future<void> reconnect() async {
    if (_disposed) return;
    _reconnectAttempt = 0;
    await attach();
  }

  @override
  Future<void> detach() async {
    _detachedByUser = true;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _connectCancel?.cancel();
    await _closeSocketOnly();
    if (!_disposed && _phase != SessionTerminalPhase.exited) {
      _setPhase(SessionTerminalPhase.idle);
    }
  }

  Future<void> _closeSocketOnly() async {
    final sub = _socketSub;
    _socketSub = null;
    final socket = _socket;
    _socket = null;
    if (sub != null) {
      unawaited(sub.cancel());
    }
    if (socket != null && !socket.isClosed) {
      try {
        await socket.close();
      } on Object {
        // Ignore teardown socket close errors.
      }
    }
  }

  Future<void> disposeLocal() async {
    if (_disposed) return;
    _disposed = true;
    _detachedByUser = true;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _connectCancel?.cancel();
    await _closeSocketOnly();
    if (!_output.isClosed) await _output.close();
    if (!_phases.isClosed) await _phases.close();
  }
}

/// Harness-neutral composer `!` shell runner bound to one live OpenCode lease.
final class OpenCodeSessionShellRunPort implements SessionShellRunPort {
  OpenCodeSessionShellRunPort({
    required OpenCodeSessionShellRunClient client,
    required this.session,
    required bool Function() usable,
    required bool Function() currentBinding,
    String Function()? nextMessageId,
  }) : _client = client,
       _usable = usable,
       _currentBinding = currentBinding,
       _nextMessageId = nextMessageId;

  final OpenCodeSessionShellRunClient _client;
  final SessionRef session;
  final bool Function() _usable;
  final bool Function() _currentBinding;
  final String Function()? _nextMessageId;

  @override
  bool get canRun => _usable() && _currentBinding();

  @override
  Future<SessionShellRunOutcome> run(String command) async {
    if (!canRun) return SessionShellRunOutcome.unavailable;
    final outcome = await _client.run(
      session: session,
      command: command,
      messageId: _nextMessageId?.call(),
    );
    return switch (outcome) {
      OpenCodeSessionShellRunOutcome.accepted =>
        SessionShellRunOutcome.accepted,
      OpenCodeSessionShellRunOutcome.notFound =>
        SessionShellRunOutcome.notFound,
      OpenCodeSessionShellRunOutcome.rejected =>
        SessionShellRunOutcome.rejected,
      OpenCodeSessionShellRunOutcome.unavailable =>
        SessionShellRunOutcome.unavailable,
      OpenCodeSessionShellRunOutcome.uncertain =>
        SessionShellRunOutcome.uncertain,
      OpenCodeSessionShellRunOutcome.authRequired =>
        SessionShellRunOutcome.authRequired,
      OpenCodeSessionShellRunOutcome.cancelled =>
        SessionShellRunOutcome.cancelled,
    };
  }
}
