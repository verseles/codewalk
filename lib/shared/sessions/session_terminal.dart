import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';

/// Lifecycle phase of one interactive session terminal (#291).
enum SessionTerminalPhase {
  idle,
  connecting,
  live,
  reconnecting,
  exited,
  refused,
  stale,
  unavailable,
}

/// Finite failure categories surfaced by a harness-neutral terminal port.
enum SessionTerminalFailure {
  notFound,
  refused,
  authRequired,
  unavailable,
  stale,
  cancelled,
}

/// Safe exception that never leaks endpoint URLs, tickets, or server text.
final class SessionTerminalException implements Exception {
  const SessionTerminalException(this.failure);
  final SessionTerminalFailure failure;

  @override
  String toString() => 'SessionTerminalException(${failure.name})';
}

/// A piece of terminal output.
final class SessionTerminalOutput {
  const SessionTerminalOutput(this.text, {this.seen = false});
  final String text;

  /// Whether a view had it before: it is only drawn again, and the program
  /// that asked something in it (`ESC[6n`) got its answer then (#772).
  final bool seen;

  @override
  String toString() => text;
}

/// One live handle to a harness-hosted or connection-scoped interactive PTY.
abstract interface class SessionTerminalSession {
  /// Opaque harness terminal identifier.
  String get id;

  /// Current output cursor in UTF-16 code units (for reconnect resume).
  int get cursor;

  /// Current terminal lifecycle phase.
  SessionTerminalPhase get phase;

  /// Process exit code once [phase] reaches [SessionTerminalPhase.exited].
  int? get exitCode;

  /// Broadcast stream of terminal output. New listeners may receive retained
  /// history before live chunks.
  Stream<SessionTerminalOutput> get output;

  /// Broadcast stream fired whenever [phase] or [exitCode] changes.
  Stream<SessionTerminalPhase> get phases;

  /// Sends user keyboard input to the remote PTY (never auto-replayed).
  Future<void> sendText(String text);

  /// Sends raw input bytes to the remote PTY.
  Future<void> sendBytes(List<int> bytes);

  /// Updates the remote PTY viewport dimensions.
  Future<void> resize({required int cols, required int rows});

  /// Re-attaches (or re-creates if exited/gone) using the saved cursor when
  /// applicable.
  Future<void> reconnect();

  /// Closes the local transport connection only, leaving a persistent remote
  /// PTY running on the server.
  Future<void> detach();
}

/// Harness-neutral interactive terminal port scoped to one live session (#291).
abstract interface class SessionTerminalPort {
  /// Whether this session can open an interactive terminal right now.
  bool get canOpen;

  /// True when the remote PTY survives client detach/minimize (`terminal.persistent`);
  /// false for connection-scoped terminals that must confirm before leaving.
  bool get persistent;

  /// Canonical project directory rooted by the terminal, when known.
  String? get directory;

  /// Currently attached terminal session for this directory, if any.
  SessionTerminalSession? get current;

  /// Opens or re-attaches the CodeWalk-owned terminal for [directory].
  /// Single-flight per directory so rapid taps never spawn duplicate PTYs (#125).
  Future<SessionTerminalSession> open({int cols = 80, int rows = 24});

  /// Explicitly terminates and removes the remote PTY session (`DELETE`).
  Future<void> closeTerminal();
}

/// Implemented by live session handles that expose interactive terminals.
abstract interface class SessionTerminalSource {
  Map<String, Capability> get terminalCapabilities;
  SessionTerminalPort? terminalFor(String root);
}

/// Finite outcome of one composer `!` one-shot shell command (#291).
enum SessionShellRunOutcome {
  accepted,
  notFound,
  rejected,
  unavailable,
  uncertain,
  authRequired,
  cancelled,
}

/// Harness-neutral one-shot composer `!` shell runner, separate from
/// `PromptOutbox` and `SessionShellPort` observe/stop (#291).
abstract interface class SessionShellRunPort {
  bool get canRun;
  Future<SessionShellRunOutcome> run(String command);
}

/// Implemented by live session handles that support composer `!` shell mode.
abstract interface class SessionShellRunSource {
  SessionShellRunPort? get shellRun;
}
