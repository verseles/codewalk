import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:xterm/xterm.dart';

import '../../shared/sessions/session_terminal.dart';

/// Special keys offered by the mobile soft-keyboard extra-key bar (#122).
enum TerminalExtraKey {
  escape,
  tab,
  up,
  down,
  left,
  right,
  home,
  end,
  pageUp,
  pageDown,
  slash,
  minus,
  pipe,
}

/// Encodes an ASCII character with optional one-shot Ctrl / Alt modifiers for
/// mobile soft-keyboard interception (`TerminalView.onRawTextInput`, #122).
String? encodeModifiedTerminalText(
  String text, {
  required bool ctrl,
  required bool alt,
}) {
  if (!ctrl && !alt) return null;
  if (text.isEmpty) return null;
  if (ctrl) {
    final code = text.codeUnitAt(0);
    int? controlCode;
    if (code >= 0x61 && code <= 0x7A) {
      controlCode = code - 0x60; // a-z -> 0x01..0x1A
    } else if (code >= 0x40 && code <= 0x5F) {
      controlCode = code - 0x40; // @, A-Z, [ \ ] ^ _ -> 0x00..0x1F
    } else if (code == 0x3F) {
      controlCode = 0x7F; // ? -> DEL
    } else if (code == 0x20) {
      controlCode = 0x00; // Space -> NUL
    }
    if (controlCode != null) {
      final ctrlChar = String.fromCharCode(controlCode);
      final rest = text.length > 1 ? text.substring(1) : '';
      return alt ? '\x1b$ctrlChar$rest' : '$ctrlChar$rest';
    }
  }
  return alt ? '\x1b$text' : text;
}

/// Encodes a special extra-key press with optional Ctrl / Alt modifiers.
String encodeTerminalExtraKey(
  TerminalExtraKey key, {
  required bool ctrl,
  required bool alt,
  bool applicationCursor = false,
}) {
  switch (key) {
    case TerminalExtraKey.escape:
      return '\x1b';
    case TerminalExtraKey.tab:
      return alt ? '\x1b\t' : '\t';
    case TerminalExtraKey.up:
      return _arrow('A', ctrl: ctrl, alt: alt, application: applicationCursor);
    case TerminalExtraKey.down:
      return _arrow('B', ctrl: ctrl, alt: alt, application: applicationCursor);
    case TerminalExtraKey.right:
      return _arrow('C', ctrl: ctrl, alt: alt, application: applicationCursor);
    case TerminalExtraKey.left:
      return _arrow('D', ctrl: ctrl, alt: alt, application: applicationCursor);
    case TerminalExtraKey.home:
      return _arrow('H', ctrl: ctrl, alt: alt, application: applicationCursor);
    case TerminalExtraKey.end:
      return _arrow('F', ctrl: ctrl, alt: alt, application: applicationCursor);
    case TerminalExtraKey.pageUp:
      return '\x1b[5${_modifier(ctrl: ctrl, alt: alt)}~';
    case TerminalExtraKey.pageDown:
      return '\x1b[6${_modifier(ctrl: ctrl, alt: alt)}~';
    case TerminalExtraKey.slash:
      return _typed('/', ctrl: ctrl, alt: alt);
    case TerminalExtraKey.minus:
      return _typed('-', ctrl: ctrl, alt: alt);
    case TerminalExtraKey.pipe:
      return _typed('|', ctrl: ctrl, alt: alt);
  }
}

String _typed(String text, {required bool ctrl, required bool alt}) =>
    encodeModifiedTerminalText(text, ctrl: ctrl, alt: alt) ?? text;

String _modifier({required bool ctrl, required bool alt}) =>
    ctrl || alt ? ';${1 + (alt ? 2 : 0) + (ctrl ? 4 : 0)}' : '';

/// [application]: the program asked for the other form of the plain arrows, as
/// vim, less and nano do.
String _arrow(
  String letter, {
  required bool ctrl,
  required bool alt,
  required bool application,
}) {
  if (!ctrl && !alt) return application ? '\x1bO$letter' : '\x1b[$letter';
  return '\x1b[1${_modifier(ctrl: ctrl, alt: alt)}$letter';
}

/// Owns ONE `xterm` [Terminal] instance and UI lifecycle for a live session's
/// interactive terminal panel (#291).
///
/// Maximizing lifts the same [terminal] and [viewController] into a root
/// overlay without reconnecting (#63). Minimize keeps persistent remote PTYs
/// running; only [closeTerminal] sends `DELETE`.
final class SessionTerminalController extends ChangeNotifier {
  SessionTerminalController({
    required SessionTerminalPort? Function() portProvider,
    this.startupLimit = const Duration(seconds: 10),
  }) : _portProvider = portProvider {
    terminal.onOutput = (data) {
      if (_redrawing) return;
      _drawing ? _answer(data) : _send(data);
    };
    terminal.onResize = _onTerminalResize;
  }

  final SessionTerminalPort? Function() _portProvider;

  /// How long a shell that never tells when it reads a line counts as
  /// starting.
  final Duration startupLimit;

  final Terminal terminal = Terminal(maxLines: 1000);
  final TerminalController viewController = TerminalController();
  final FocusNode focusNode = FocusNode(debugLabel: 'session-terminal');

  SessionTerminalPort? _attachedPort;
  SessionTerminalSession? _session;
  StreamSubscription<SessionTerminalOutput>? _outputSub;
  StreamSubscription<SessionTerminalPhase>? _phaseSub;

  bool _panelOpen = false;
  bool _maximized = false;
  bool _opening = false;
  SessionTerminalPhase _phase = SessionTerminalPhase.idle;
  SessionTerminalFailure? _lastFailure;
  bool _closeFailed = false;
  bool _ctrlArmed = false;
  bool _altArmed = false;

  /// Held down, Ctrl or Alt stays on until it is tapped (#773).
  bool _ctrlLocked = false;
  bool _altLocked = false;
  int _cols = 80;
  int _rows = 24;

  /// The size the current PTY was last told, once it was.
  (int, int)? _toldSize;
  int _openGeneration = 0;
  Future<void>? _pendingDetach;
  bool _disposed = false;

  /// While old output is drawn again, the terminal answers nothing: the shell
  /// would take a second answer for typing (#772).
  bool _redrawing = false;

  /// While output is drawn, what the terminal sends is an answer, not typing.
  bool _drawing = false;

  /// Until the shell first reads a line, or for [startupLimit], a cursor
  /// position waits in [_heldPosition]: a startup script that asked for it may
  /// have given up, and its prompt would take the answer for typing, as an
  /// `R`. The user can type ahead of all that, so typing ends nothing.
  Stopwatch? _starting;
  bool get _shellStarting => switch (_starting) {
    final since? => since.elapsed < startupLimit,
    null => false,
  };
  String? _heldPosition;
  Timer? _heldTimer;
  static const _positionHold = Duration(seconds: 1);
  static final _position = RegExp(r'^\x1b\[\d+;\d+R$');

  bool get panelOpen => _panelOpen;

  /// The shell that takes input on the screen now, or null.
  Object? get liveShell =>
      !_disposed && _panelOpen && _phase == SessionTerminalPhase.live
      ? _session
      : null;
  bool get maximized => _maximized;
  bool get opening => _opening;
  SessionTerminalPhase get phase => _phase;
  SessionTerminalFailure? get lastFailure => _lastFailure;
  bool get closeFailed => _closeFailed;
  bool get dismissFailedClose =>
      _closeFailed && _lastFailure == SessionTerminalFailure.stale && !canOpen;
  bool get ctrlArmed => _ctrlArmed;
  bool get altArmed => _altArmed;
  bool get ctrlLocked => _ctrlLocked;
  bool get altLocked => _altLocked;
  SessionTerminalSession? get session => _session;

  bool get canOpen => _portProvider()?.canOpen ?? false;

  bool get isLiveOrConnecting =>
      _session != null &&
      const {
        SessionTerminalPhase.connecting,
        SessionTerminalPhase.live,
        SessionTerminalPhase.reconnecting,
      }.contains(_phase);

  /// Connection-scoped (non-persistent) harnesses must confirm before leaving
  /// an active terminal so the user does not accidentally kill running work.
  bool get requiresLeaveConfirmation {
    final port = _attachedPort ?? _portProvider();
    return port != null &&
        !port.persistent &&
        (_opening || isLiveOrConnecting || _closeFailed);
  }

  void toggle() {
    if (_disposed) return;
    if (_panelOpen) {
      minimize();
    } else {
      unawaited(open());
    }
  }

  /// Opens the panel synchronously into its loading/active state (#125) and
  /// attaches (or re-attaches) the session's terminal port.
  Future<void> open() async {
    if (_disposed) return;
    _closeFailed = false;
    final port = _portProvider();
    if (port == null || !port.canOpen) {
      _panelOpen = true;
      _opening = false;
      _phase = SessionTerminalPhase.unavailable;
      _lastFailure = SessionTerminalFailure.unavailable;
      _notify();
      return;
    }
    _panelOpen = true;
    _lastFailure = null;
    if (_pendingDetach == null &&
        _session != null &&
        identical(_attachedPort, port) &&
        _phase == SessionTerminalPhase.live &&
        _session!.phase == SessionTerminalPhase.live) {
      _notify();
      return;
    }
    _opening = true;
    _phase = SessionTerminalPhase.connecting;
    _notify();
    await _attachFromPort(port);
  }

  Future<void> reconnect() async {
    if (_disposed) return;
    _closeFailed = false;
    final port = _portProvider();
    if (port == null || !port.canOpen) {
      _opening = false;
      _phase = SessionTerminalPhase.unavailable;
      _lastFailure = SessionTerminalFailure.unavailable;
      _notify();
      return;
    }
    _panelOpen = true;
    _opening = true;
    _lastFailure = null;
    _phase = SessionTerminalPhase.reconnecting;
    _notify();

    final current = _session;
    if (current != null &&
        identical(_attachedPort, port) &&
        current.phase != SessionTerminalPhase.exited &&
        current.phase != SessionTerminalPhase.stale) {
      final generation = ++_openGeneration;
      try {
        await current.reconnect();
        if (_disposed || generation != _openGeneration) return;
        _opening = false;
        _phase = current.phase;
        _notify();
        return;
      } on SessionTerminalException catch (error) {
        if (_disposed || generation != _openGeneration) return;
        if (error.failure != SessionTerminalFailure.notFound) {
          _opening = false;
          _lastFailure = error.failure;
          _phase = current.phase;
          _notify();
          return;
        }
        // PTY exited on server while detached: fall through and open a fresh one.
      } on Object {
        if (_disposed || generation != _openGeneration) return;
        _opening = false;
        _lastFailure = SessionTerminalFailure.unavailable;
        _phase = SessionTerminalPhase.unavailable;
        _notify();
        return;
      }
    }
    await _attachFromPort(port);
  }

  Future<void> _attachFromPort(SessionTerminalPort port) async {
    final generation = ++_openGeneration;
    final pendingDetach = _pendingDetach;
    if (pendingDetach != null) {
      try {
        await pendingDetach;
      } on Object {
        // Ignore teardown errors before re-attaching.
      }
      if (_disposed || generation != _openGeneration) return;
    }
    try {
      final session = await port.open(cols: _cols, rows: _rows);
      if (_disposed || generation != _openGeneration) {
        if (_disposed || (!_panelOpen && port.persistent)) {
          await _detach(session);
        }
        return;
      }
      _bindSession(port, session);
      _opening = false;
      _lastFailure = null;
      _phase = session.phase;
      _tellSize();
      _notify();
    } on SessionTerminalException catch (error) {
      if (_disposed || generation != _openGeneration) return;
      _opening = false;
      _lastFailure = error.failure;
      _phase = switch (error.failure) {
        SessionTerminalFailure.notFound => SessionTerminalPhase.exited,
        SessionTerminalFailure.refused => SessionTerminalPhase.refused,
        SessionTerminalFailure.stale => SessionTerminalPhase.stale,
        SessionTerminalFailure.authRequired ||
        SessionTerminalFailure.unavailable ||
        SessionTerminalFailure.cancelled => SessionTerminalPhase.unavailable,
      };
      _notify();
    } on Object {
      if (_disposed || generation != _openGeneration) return;
      _opening = false;
      _lastFailure = SessionTerminalFailure.unavailable;
      _phase = SessionTerminalPhase.unavailable;
      _notify();
    }
  }

  void _bindSession(SessionTerminalPort port, SessionTerminalSession session) {
    final previous = _session;
    _attachedPort = port;
    if (identical(previous, session)) return;
    // The same shell draws its output again; another one starts below the text
    // of the last, without the modes a program left on.
    if (previous?.id == session.id) {
      terminal.reset();
    } else {
      terminal.resetModes();
    }
    _toldSize = null;
    _dropPosition();
    _starting = Stopwatch()..start();
    unawaited(_outputSub?.cancel());
    unawaited(_phaseSub?.cancel());
    _session = session;
    _outputSub = session.output.listen((chunk) {
      if (!_disposed && identical(_session, session)) {
        _redrawing = chunk.seen;
        _drawing = true;
        try {
          terminal.write(chunk.text);
        } finally {
          _redrawing = _drawing = false;
        }
        // The shell reads a line: nobody waits for the answer any more.
        if (terminal.bracketedPasteMode) {
          _starting = null;
          _dropPosition();
        }
      }
    });
    _phaseSub = session.phases.listen((next) {
      if (_disposed || !identical(_session, session)) return;
      _phase = next;
      // A new connection may still have an older size.
      if (next != SessionTerminalPhase.live) _toldSize = null;
      if (next == SessionTerminalPhase.live) {
        _opening = false;
        _lastFailure = null;
        _tellSize();
      } else if (next == SessionTerminalPhase.refused) {
        _lastFailure = SessionTerminalFailure.refused;
      } else if (next == SessionTerminalPhase.stale) {
        _lastFailure = SessionTerminalFailure.stale;
      }
      _notify();
    });
  }

  /// Hides the terminal panel without deleting the remote PTY (#291).
  /// For persistent harnesses, detaches the local socket cleanly; for
  /// connection-scoped harnesses, keeps the connection alive while hidden.
  void minimize() {
    if (_disposed) return;
    final port = _attachedPort ?? _portProvider();
    if (port?.persistent != false) {
      _openGeneration++;
      _opening = false;
    }
    _panelOpen = false;
    _maximized = false;
    _ctrlArmed = _ctrlLocked = false;
    _altArmed = _altLocked = false;
    final session = _session;
    if (port != null && port.persistent && session != null) {
      if (_phase != SessionTerminalPhase.exited) {
        _phase = SessionTerminalPhase.idle;
      }
      unawaited(_detach(session));
    }
    _notify();
  }

  Future<void> _detach(SessionTerminalSession session) async {
    final detach = session.detach();
    _pendingDetach = detach;
    try {
      await detach;
    } on Object {
      // A failed transport teardown cannot prevent the next attachment.
    } finally {
      if (identical(_pendingDetach, detach)) _pendingDetach = null;
    }
  }

  /// Explicitly closes and removes the remote PTY (`DELETE /api/pty/:id`).
  Future<void> closeTerminal() async {
    if (_disposed) return;
    final generation = ++_openGeneration;
    final currentPort = _portProvider();
    final port =
        currentPort?.canOpen == true &&
            identical(currentPort?.current, _session)
        ? currentPort
        : _attachedPort ?? currentPort;
    final dismissStale = dismissFailedClose;
    final outSub = _outputSub;
    final phaseSub = _phaseSub;
    _outputSub = null;
    _phaseSub = null;
    _session = null;
    _attachedPort = null;
    _dropPosition();
    // Synchronously collapse the panel so first-tap Close immediately updates
    // layout without waiting for async stream/network teardown (#189).
    _panelOpen = false;
    _maximized = false;
    _opening = false;
    _ctrlArmed = _ctrlLocked = false;
    _altArmed = _altLocked = false;
    _phase = SessionTerminalPhase.idle;
    _lastFailure = null;
    _closeFailed = false;
    terminal.reset();
    _notify();
    if (outSub != null) unawaited(outSub.cancel());
    if (phaseSub != null) unawaited(phaseSub.cancel());
    try {
      if (!dismissStale) await port?.closeTerminal();
    } on Object catch (error) {
      if (_disposed || generation != _openGeneration) return;
      _panelOpen = true;
      _closeFailed = true;
      _lastFailure = error is SessionTerminalException
          ? error.failure
          : SessionTerminalFailure.unavailable;
      _phase = SessionTerminalPhase.unavailable;
      _notify();
    }
  }

  void setMaximized(bool value) {
    if (_disposed || !_panelOpen || _maximized == value) return;
    _maximized = value;
    _notify();
  }

  void toggleMaximized() => setMaximized(!_maximized);

  void toggleCtrl() {
    if (_disposed) return;
    _ctrlArmed = !_ctrlArmed;
    _ctrlLocked = false;
    _notify();
  }

  void toggleAlt() {
    if (_disposed) return;
    _altArmed = !_altArmed;
    _altLocked = false;
    _notify();
  }

  void lockCtrl() {
    if (_disposed) return;
    _ctrlArmed = _ctrlLocked = true;
    _notify();
  }

  void lockAlt() {
    if (_disposed) return;
    _altArmed = _altLocked = true;
    _notify();
  }

  /// Intercepts committed soft-keyboard text when one-shot Ctrl/Alt is armed.
  bool handleRawTextInput(String text) {
    if (_disposed || (!_ctrlArmed && !_altArmed)) return false;
    // Several characters at once are a word or a paste: the key is yet to come.
    if (text.length > 1) return false;
    final encoded = encodeModifiedTerminalText(
      text,
      ctrl: _ctrlArmed,
      alt: _altArmed,
    );
    _ctrlArmed = _ctrlLocked;
    _altArmed = _altLocked;
    _notify();
    if (encoded == null) return false;
    _send(encoded);
    return true;
  }

  /// Sends a key from the mobile extra-key strip while keeping terminal focus.
  void sendExtraKey(TerminalExtraKey key) {
    if (_disposed) return;
    final ctrl = _ctrlArmed;
    final alt = _altArmed;
    if (ctrl || alt) {
      _ctrlArmed = _ctrlLocked;
      _altArmed = _altLocked;
      _notify();
    }
    final sequence = encodeTerminalExtraKey(
      key,
      ctrl: ctrl,
      alt: alt,
      applicationCursor: terminal.cursorKeysMode,
    );
    _send(sequence);
  }

  void _send(String data) {
    final session = _session;
    if (_disposed || session == null || data.isEmpty) return;
    unawaited(session.sendText(data));
  }

  void _answer(String data) {
    if (!_shellStarting ||
        terminal.bracketedPasteMode ||
        !_position.hasMatch(data)) {
      _send(data);
      return;
    }
    _heldPosition = '${_heldPosition ?? ''}$data';
    _heldTimer ??= Timer(_positionHold, () {
      final held = _heldPosition;
      _dropPosition();
      if (held != null) _send(held);
    });
  }

  void _dropPosition() {
    _heldTimer?.cancel();
    _heldTimer = null;
    _heldPosition = null;
  }

  void _onTerminalResize(int cols, int rows, int pixelWidth, int pixelHeight) {
    if (_disposed || cols < 1 || rows < 1) return;
    _cols = cols;
    _rows = rows;
    _tellSize();
  }

  /// The screen is measured after the PTY was asked for, and can change while
  /// it connects: the program has to know the size it is drawn in (#774).
  void _tellSize() {
    final session = _session, size = (_cols, _rows);
    if (session == null ||
        _phase != SessionTerminalPhase.live ||
        _toldSize == size) {
      return;
    }
    _toldSize = size;
    unawaited(session.resize(cols: size.$1, rows: size.$2));
  }

  Future<void> _unbindSession() async {
    final outSub = _outputSub;
    final phaseSub = _phaseSub;
    _outputSub = null;
    _phaseSub = null;
    _session = null;
    _attachedPort = null;
    await outSub?.cancel();
    await phaseSub?.cancel();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _openGeneration++;
    _dropPosition();
    final session = _session;
    unawaited(_unbindSession());
    // Disposing the screen detaches local sockets only — never DELETEs remote PTYs.
    if (session != null) {
      unawaited(session.detach());
    }
    terminal.onOutput = null;
    terminal.onResize = null;
    viewController.dispose();
    focusNode.dispose();
    super.dispose();
  }
}
