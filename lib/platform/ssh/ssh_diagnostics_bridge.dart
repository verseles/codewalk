import 'package:codewalk_ssh/codewalk_ssh.dart';

import '../../shared/diagnostics/diagnostics_controller.dart';

/// Adapts content-free [SshEvent] emissions onto [DiagnosticsController].
/// While logging is disabled, detaches itself from [SshConnectionPool] so the
/// pool's observer field stays `null` (zero allocations on the hot path).
final class SshDiagnosticsBridge implements SshObserver {
  SshDiagnosticsBridge({required this.diagnostics, required this.pool}) {
    diagnostics.addListener(_sync);
    _sync();
  }

  final DiagnosticsController diagnostics;
  final SshConnectionPool pool;
  bool _disposed = false;

  @override
  bool get enabled => !_disposed && diagnostics.enabled;

  @override
  int get generation => diagnostics.generation;

  @override
  int nextLink() => diagnostics.nextLink();

  void _sync() {
    if (_disposed) return;
    pool.setObserver(diagnostics.enabled ? this : null);
  }

  @override
  void onEvent(SshEvent event) {
    if (!enabled) return;
    final outcome = switch (event.outcome) {
      SshEventOutcome.success => DiagnosticOutcome.success,
      SshEventOutcome.failure => DiagnosticOutcome.failure,
      SshEventOutcome.cancelled => DiagnosticOutcome.cancelled,
    };
    final severity = switch (event.severity) {
      SshEventSeverity.info => DiagnosticSeverity.info,
      SshEventSeverity.warning => DiagnosticSeverity.warning,
      SshEventSeverity.error => DiagnosticSeverity.error,
    };
    switch (event) {
      case SshKeyParseEvent():
        diagnostics.record(
          DiagnosticOperation.sshKeyParse,
          outcome,
          severity: severity,
          elapsedMs: event.elapsedMs,
        );
      case SshConnectEvent():
        diagnostics.record(
          DiagnosticOperation.sshConnect,
          outcome,
          severity: severity,
          elapsedMs: event.elapsedMs,
          link: event.link,
        );
      case SshHandshakeEvent():
        diagnostics.record(
          DiagnosticOperation.sshHandshake,
          outcome,
          severity: severity,
          elapsedMs: event.elapsedMs,
          link: event.link,
        );
      case SshPoolEvent(:final action):
        diagnostics.record(
          DiagnosticOperation.sshPool,
          outcome,
          severity: severity,
          elapsedMs: event.elapsedMs,
          detail: switch (action) {
            SshPoolAction.dialed => DiagnosticDetail.dialed,
            SshPoolAction.joined => DiagnosticDetail.joined,
            SshPoolAction.reused => DiagnosticDetail.reused,
            SshPoolAction.overflow => DiagnosticDetail.overflow,
            SshPoolAction.expired => DiagnosticDetail.expired,
            SshPoolAction.verifyOk => DiagnosticDetail.verifyOk,
            SshPoolAction.verifyFailed => DiagnosticDetail.verifyFailed,
            SshPoolAction.evicted => DiagnosticDetail.evicted,
          },
          count: event.count,
          link: event.link,
        );
      case SshChannelOpenEvent(:final kind, :final refusalStage):
        diagnostics.record(
          DiagnosticOperation.sshChannelOpen,
          outcome,
          severity: severity,
          elapsedMs: event.elapsedMs,
          detail: switch (refusalStage) {
            SshRefusalStage.open => DiagnosticDetail.openRefused,
            SshRefusalStage.request => DiagnosticDetail.requestRefused,
            SshRefusalStage.unknown => DiagnosticDetail.channelRefused,
            null => switch (kind) {
              SshChannelKind.exec => DiagnosticDetail.exec,
              SshChannelKind.start => DiagnosticDetail.start,
              SshChannelKind.shell => DiagnosticDetail.shell,
              SshChannelKind.sftp => DiagnosticDetail.sftp,
              SshChannelKind.forward => DiagnosticDetail.forward,
            },
          },
          count: event.count,
          link: event.link,
        );
      case SshExecEvent(:final timedOut, :final disconnected):
        diagnostics.record(
          DiagnosticOperation.sshExec,
          outcome,
          severity: severity,
          elapsedMs: event.elapsedMs,
          detail: timedOut
              ? DiagnosticDetail.timeout
              : disconnected
              ? DiagnosticDetail.disconnected
              : DiagnosticDetail.exec,
          count: event.count,
          link: event.link,
        );
      case SshDropEvent(:final kind, :final holders):
        diagnostics.record(
          DiagnosticOperation.sshDrop,
          outcome,
          severity: severity,
          detail: switch (kind) {
            SshDropKind.remoteClosed => DiagnosticDetail.remoteClosed,
            SshDropKind.verifyFailed => DiagnosticDetail.verifyFailed,
            SshDropKind.background => DiagnosticDetail.background,
            SshDropKind.invalidated => DiagnosticDetail.invalidated,
            SshDropKind.trustChanged => DiagnosticDetail.trustChanged,
            SshDropKind.expired => DiagnosticDetail.expired,
          },
          count: holders ?? event.count,
          link: event.link,
        );
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    diagnostics.removeListener(_sync);
    pool.setObserver(null);
  }
}

/// Convenience helper for recording server-probe durations without harness names.
void recordServerProbe(
  DiagnosticsController? diagnostics, {
  required bool ok,
  required bool cancelled,
  required int elapsedMs,
}) {
  if (diagnostics == null || !diagnostics.enabled) return;
  diagnostics.record(
    DiagnosticOperation.serverProbe,
    cancelled
        ? DiagnosticOutcome.cancelled
        : ok
        ? DiagnosticOutcome.success
        : DiagnosticOutcome.failure,
    severity: ok || cancelled
        ? DiagnosticSeverity.info
        : DiagnosticSeverity.warning,
    elapsedMs: elapsedMs,
  );
}
