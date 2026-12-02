import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_net/codewalk_net.dart';
import 'package:crypto/crypto.dart';
import 'package:harness_opencode/harness_opencode.dart';

import '../../shared/sessions/session_terminal.dart';
import '../storage/payload_store.dart';
import '../storage/storage_support.dart';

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

  // A replacement profile slot shares the same persisted terminal key.
  static final _ownershipWrites = KeySerialExecutor();

  final _sessions = <String, _OpenCodeTerminalSession>{};
  final _ownedIds = <String, String>{};
  final _opening = <String, Future<SessionTerminalSession>>{};
  final _closing = <String, Future<void>>{};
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
    final closing = _closing[directory];
    if (closing != null) {
      return closing.then(
        (_) =>
            open(directory: directory, usable: usable, cols: cols, rows: rows),
      );
    }
    final inFlight = _opening[directory];
    if (inFlight != null) return inFlight;
    final epoch = _closeEpoch[directory] ?? 0;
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
      return existing
          .reconnect()
          .then<SessionTerminalSession>((_) {
            _checkUsable(usable);
            if ((_closeEpoch[directory] ?? 0) != epoch) {
              throw const SessionTerminalException(
                SessionTerminalFailure.cancelled,
              );
            }
            return existing;
          })
          .catchError((Object error) {
            if (error is SessionTerminalException &&
                error.failure == SessionTerminalFailure.notFound &&
                (_closeEpoch[directory] ?? 0) == epoch &&
                _usable &&
                usable()) {
              return open(
                directory: directory,
                usable: usable,
                cols: cols,
                rows: rows,
              );
            }
            throw error;
          });
    }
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
    bool reuseKnownId = true,
  }) async {
    _checkUsable(usable);
    void checkEpoch() {
      if ((_closeEpoch[directory] ?? 0) != epoch) {
        throw const SessionTerminalException(SessionTerminalFailure.cancelled);
      }
    }

    final knownId = reuseKnownId
        ? _ownedIds[directory] ?? await _readStoredPtyId(directory)
        : null;
    _checkUsable(usable);
    checkEpoch();

    OpenCodePtyInfo? verified;
    if (knownId != null) {
      _ownedIds[directory] = knownId;
      try {
        final info = await _client.get(directory: directory, ptyId: knownId);
        if (info.running) {
          verified = info;
        } else {
          await _forgetPtyId(directory, knownId);
        }
      } on OpenCodePtyException catch (error) {
        if (error.failure == OpenCodePtyFailure.notFound) {
          await _forgetPtyId(directory, knownId);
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
      // The directory owns the PTY after the initiating session lease leaves.
      // A racing close also needs this ID even if its DELETE fails.
      if (!_usable) {
        throw const SessionTerminalException(SessionTerminalFailure.stale);
      }
      _ownedIds[directory] = active.id;
      await _writeStoredPtyId(directory, active.id);
    }
    _checkUsable(usable);
    checkEpoch();

    final old = _sessions.remove(directory);
    if (old != null) {
      await old.disposeLocal();
      _checkUsable(usable);
      checkEpoch();
    }
    final session = _OpenCodeTerminalSession(
      lane: this,
      directory: directory,
      id: active.id,
      initialCols: cols,
      initialRows: rows,
      initialCursor: created ? null : 0,
    );
    _sessions[directory] = session;
    try {
      await session.attach();
    } on SessionTerminalException catch (error) {
      if (!reuseKnownId ||
          created ||
          error.failure != SessionTerminalFailure.notFound) {
        rethrow;
      }
      checkEpoch();
      return _openOnce(
        directory: directory,
        usable: usable,
        cols: cols,
        rows: rows,
        epoch: epoch,
        reuseKnownId: false,
      );
    }
    checkEpoch();
    if (!_usable || !usable()) {
      await session.detach();
      throw const SessionTerminalException(SessionTerminalFailure.stale);
    }
    return session;
  }

  Future<void> closeTerminal({
    required String directory,
    required bool Function() usable,
  }) {
    if (!_usable || !usable()) {
      return Future.error(
        const SessionTerminalException(SessionTerminalFailure.stale),
      );
    }
    final inFlight = _closing[directory];
    if (inFlight != null) return inFlight;
    _closeEpoch[directory] = (_closeEpoch[directory] ?? 0) + 1;
    final future = _closeOnce(directory, usable);
    _closing[directory] = future;
    future.whenComplete(() => _closing.remove(directory)).ignore();
    return future;
  }

  Future<void> _closeOnce(String directory, bool Function() usable) async {
    final session = _sessions.remove(directory);
    if (session != null) {
      await session.disposeLocal();
    }
    try {
      await _opening[directory];
    } on SessionTerminalException {
      // A cancelled open may still have recorded the created process.
    }
    _checkUsable(usable);
    final ptyId = _ownedIds[directory] ?? await _readStoredPtyId(directory);
    if (ptyId == null) return;
    _checkUsable(usable);
    _ownedIds[directory] = ptyId;
    try {
      await _client.remove(directory: directory, ptyId: ptyId);
    } on OpenCodePtyException catch (error) {
      if (error.failure != OpenCodePtyFailure.notFound) {
        throw _mapError(error);
      }
    }
    await _forgetPtyId(directory, ptyId);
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
    _ownedIds.clear();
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
    final key = terminalStorageKey(profileId, directory);
    try {
      await _ownershipWrites.run(key, () async {
        if (_usable) {
          await store.writeJson(key, {'ptyId': ptyId});
        }
      });
    } on Object {
      // Non-fatal: in-memory ownership stays intact for this profile session.
    }
  }

  Future<void> _forgetPtyId(String directory, String id) async {
    if (_ownedIds[directory] != id) return;
    _ownedIds.remove(directory);
    final store = payloads;
    if (store == null) return;
    final key = terminalStorageKey(profileId, directory);
    try {
      await _ownershipWrites.run(key, () async {
        if (await _readStoredPtyId(directory) == id) {
          await store.remove(key);
        }
      });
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

  // The server retains up to 2 Mi UTF-16 code units of terminal history.
  static const int _maxBufferChars = 2 * 1024 * 1024;

  final _output = StreamController<String>.broadcast();
  final _phases = StreamController<SessionTerminalPhase>.broadcast();
  final _history = ListQueue<String>();
  int _historyChars = 0;
  final _replayBuffer = ListQueue<String>();
  int _replayBufferChars = 0;

  SessionTerminalPhase _phase = SessionTerminalPhase.idle;
  int? _exitCode;
  int? _requestedCursor;
  PtyCursorAssembler _assembler = PtyCursorAssembler();
  EndpointWebSocket? _socket;
  StreamSubscription<WebSocketMessage>? _socketSub;
  RequestCancellation? _connectCancel;
  Timer? _reconnectTimer;
  int _reconnectAttempt = 0;
  int _attachEpoch = 0;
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
  late final Stream<String> output = Stream.multi((listener) {
    for (final chunk in _history) {
      listener.add(chunk);
    }
    final subscription = _output.stream.listen(
      listener.add,
      onDone: listener.close,
    );
    listener.onCancel = subscription.cancel;
  }, isBroadcast: true);

  @override
  Stream<SessionTerminalPhase> get phases => _phases.stream;

  void _setPhase(SessionTerminalPhase next, {int? exitCode}) {
    if (_disposed) return;
    final changed = _phase != next || _exitCode != exitCode;
    _phase = next;
    if (next == SessionTerminalPhase.exited) _clearHistory();
    if (exitCode != null) _exitCode = exitCode;
    if (changed && !_phases.isClosed) {
      _phases.add(next);
    }
  }

  Future<void> attach() async {
    if (_disposed) return;
    final epoch = ++_attachEpoch;
    _detachedByUser = false;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    await _closeSocketOnly();
    if (_disposed || epoch != _attachEpoch) return;
    if (!lane._usable) {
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
      if (_disposed || cancel.isCancelled || epoch != _attachEpoch) return;
      if (error.failure == OpenCodePtyFailure.notFound) {
        await lane._forgetPtyId(directory, id);
        _setPhase(SessionTerminalPhase.exited);
      } else if (error.failure == OpenCodePtyFailure.refused) {
        _setPhase(SessionTerminalPhase.refused);
      } else if (error.failure == OpenCodePtyFailure.unavailable &&
          lane._usable) {
        // Browser WebSockets cannot surface HTTP 404 on upgrade failure: probe
        // GET /api/pty/:id so a deleted/exited PTY transitions to exited instead
        // of retrying a dead ID forever.
        final gone = await _probePtyGone(cancel);
        if (_disposed || cancel.isCancelled || epoch != _attachEpoch) return;
        if (gone) {
          await lane._forgetPtyId(directory, id);
          _setPhase(SessionTerminalPhase.exited);
          throw const SessionTerminalException(SessionTerminalFailure.notFound);
        }
        _setPhase(SessionTerminalPhase.unavailable);
      } else {
        _setPhase(SessionTerminalPhase.unavailable);
      }
      throw OpenCodeTerminalLane._mapError(error);
    }
    if (_disposed || cancel.isCancelled || epoch != _attachEpoch) {
      await socket.close();
      return;
    }
    _socket = socket;
    _requestedCursor = cursorToSend;
    _assembler = PtyCursorAssembler(initialCursor: cursorToSend ?? 0);
    _clearReplayBuffer();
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

  Future<bool> _probePtyGone(RequestCancellation cancel) async {
    try {
      final info = await lane._client.get(
        directory: directory,
        ptyId: id,
        cancellation: cancel,
      );
      return !info.running;
    } on OpenCodePtyException catch (error) {
      return error.failure == OpenCodePtyFailure.notFound;
    } on Object {
      return false;
    }
  }

  void _clearReplayBuffer() {
    _replayBuffer.clear();
    _replayBufferChars = 0;
  }

  void _deliverOutput(String text) {
    if (_disposed || _output.isClosed || text.isEmpty) return;
    if (_phase != SessionTerminalPhase.exited) {
      _history.add(text);
      _historyChars += text.length;
      while (_historyChars > _maxBufferChars && _history.length > 1) {
        _historyChars -= _history.removeFirst().length;
      }
    }
    _output.add(text);
  }

  void _clearHistory() {
    _history.clear();
    _historyChars = 0;
  }

  void _flushReplayBuffer() {
    if (_replayBuffer.isEmpty) return;
    for (final chunk in _replayBuffer) {
      _deliverOutput(chunk);
    }
    _replayBuffer.clear();
    _replayBufferChars = 0;
  }

  void _onMessage(WebSocketMessage message) {
    if (_disposed) return;
    final event = _assembler.handle(message);
    switch (event) {
      case PtyOutputFrame(:final text):
        if (text.isEmpty) return;
        if (!_assembler.replayComplete) {
          // Stage pre-0x00 replay chunks until PtyCursorSynced so a drop mid-
          // replay never duplicates partial history on retry.
          _replayBuffer.add(text);
          _replayBufferChars += text.length;
          while (_replayBufferChars > _maxBufferChars &&
              _replayBuffer.length > 1) {
            _replayBufferChars -= _replayBuffer.removeFirst().length;
          }
        } else {
          _deliverOutput(text);
        }
      case PtyCursorSynced():
        _flushReplayBuffer();
      case PtyProtocolError():
        _clearReplayBuffer();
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
    _clearReplayBuffer();
    if (_detachedByUser) {
      _setPhase(SessionTerminalPhase.idle);
      return;
    }
    final code = socket.closeCode;
    if (code == 1000 || code == 4404) {
      unawaited(lane._forgetPtyId(directory, id));
      _setPhase(SessionTerminalPhase.exited);
      return;
    }
    if (!lane._usable) {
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
      while (!_disposed && lane._usable) {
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
            await lane._forgetPtyId(directory, id);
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
    _attachEpoch++;
    _detachedByUser = true;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _connectCancel?.cancel();
    _clearReplayBuffer();
    if (!_disposed && _phase != SessionTerminalPhase.exited) {
      _setPhase(SessionTerminalPhase.idle);
    }
    await _closeSocketOnly();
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
    _setPhase(SessionTerminalPhase.stale);
    _disposed = true;
    _attachEpoch++;
    _detachedByUser = true;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _connectCancel?.cancel();
    _clearReplayBuffer();
    _clearHistory();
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
