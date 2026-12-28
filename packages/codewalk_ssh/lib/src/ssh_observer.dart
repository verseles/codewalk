/// Content-free, typed SSH telemetry events.
///
/// No field holds a host, user, port, path, command, error string, credential,
/// or session identifier, so sensitive data cannot cross this boundary.
library;

enum SshEventOutcome { success, failure, cancelled }

enum SshEventSeverity { info, warning, error }

enum SshChannelKind { exec, start, shell, sftp, forward }

enum SshPoolAction {
  dialed,
  joined,
  reused,
  overflow,
  expired,
  verifyOk,
  verifyFailed,
  evicted,
}

enum SshRefusalStage { open, request, unknown }

enum SshDropKind {
  remoteClosed,
  verifyFailed,
  background,
  invalidated,
  trustChanged,
  expired,
}

sealed class SshEvent {
  const SshEvent({
    required this.outcome,
    required this.severity,
    this.elapsedMs,
    this.count,
    this.link,
  });

  final SshEventOutcome outcome;
  final SshEventSeverity severity;
  final int? elapsedMs;
  final int? count;
  final int? link;
}

final class SshKeyParseEvent extends SshEvent {
  const SshKeyParseEvent({
    required super.outcome,
    required super.severity,
    super.elapsedMs,
  });
}

final class SshConnectEvent extends SshEvent {
  const SshConnectEvent({
    required super.outcome,
    required super.severity,
    super.elapsedMs,
    super.link,
  });
}

final class SshHandshakeEvent extends SshEvent {
  const SshHandshakeEvent({
    required super.outcome,
    required super.severity,
    super.elapsedMs,
    super.link,
  });
}

final class SshPoolEvent extends SshEvent {
  const SshPoolEvent({
    required this.action,
    required super.outcome,
    required super.severity,
    super.elapsedMs,
    super.count,
    super.link,
  });

  final SshPoolAction action;
}

final class SshChannelOpenEvent extends SshEvent {
  const SshChannelOpenEvent({
    required this.kind,
    this.refusalStage,
    required super.outcome,
    required super.severity,
    super.elapsedMs,
    super.count,
    super.link,
  });

  final SshChannelKind kind;
  final SshRefusalStage? refusalStage;
}

final class SshExecEvent extends SshEvent {
  const SshExecEvent({
    this.timedOut = false,
    this.disconnected = false,
    required super.outcome,
    required super.severity,
    super.elapsedMs,
    super.count,
    super.link,
  });

  final bool timedOut;
  final bool disconnected;
}

final class SshDropEvent extends SshEvent {
  const SshDropEvent({
    required this.kind,
    this.holders,
    required super.outcome,
    required super.severity,
    super.count,
    super.link,
  });

  final SshDropKind kind;
  final int? holders;
}

/// Optional observer installed only while app diagnostics are enabled.
/// Callers check `observer != null && observer.enabled` before creating a
/// [Stopwatch] or event object.
abstract interface class SshObserver {
  bool get enabled;
  int get generation;
  int nextLink();
  void onEvent(SshEvent event);
}
