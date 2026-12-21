import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_ssh/codewalk_ssh.dart';
import 'package:harness_antigravity/harness_antigravity.dart';
import 'package:harness_claude/harness_claude.dart';
import 'package:harness_codex/harness_codex.dart';

import '../sessions/antigravity/antigravity_servers.dart';
import '../sessions/claude/claude_servers.dart';
import '../sessions/codex/codex_servers.dart';
import 'ssh_harness.dart';

/// What answers over SSH: Claude Code, Antigravity or Codex (ADR-072,
/// ADR-073, ADR-074).
EndpointProber? createSshProber() => const _SshProber();

final class _SshProber implements EndpointProber {
  const _SshProber();

  @override
  EndpointProbeTask start(
    Uri endpoint,
    String secret, {
    Duration? connectionTimeout,
    String? harnessKind,
  }) => switch (sshHarnessOf(harnessKind)) {
    SshHarness.claude => _startClaude(endpoint, secret, connectionTimeout),
    SshHarness.antigravity => _startAntigravity(
      endpoint,
      secret,
      connectionTimeout,
    ),
    SshHarness.codex => switch (CodexServers.shared.known(endpoint, secret)) {
      // The open connection already tells.
      final known? => _Known(known),
      null => _Check(
        endpoint,
        secret,
        CodexEndpointProber(clientVersion: '2').start(
          endpoint,
          secret,
          connectionTimeout: connectionTimeout,
          harnessKind: harnessKind,
        ),
      ),
    },
    null => const _Known(EndpointAssessment(EndpointStatus.unrecognized)),
  };

  EndpointProbeTask _startAntigravity(
    Uri endpoint,
    String secret,
    Duration? connectionTimeout,
  ) {
    final known = AntigravityServers.shared.known(endpoint, secret);
    if (known != null) return _Known(known);
    SshConnection? connection;
    AntigravityProbe? details;
    final probe = AntigravityEndpointProber(
      adopt: (ssh, assessment, found) {
        connection = ssh;
        details = found;
      },
    ).start(endpoint, secret, connectionTimeout: connectionTimeout);
    return _CheckAntigravity(
      endpoint,
      secret,
      probe,
      connection: () => connection,
      details: () => details,
    );
  }

  EndpointProbeTask _startClaude(
    Uri endpoint,
    String secret,
    Duration? connectionTimeout,
  ) {
    final known = ClaudeServers.shared.known(endpoint, secret);
    if (known != null) return _Known(known);
    SshConnection? connection;
    ClaudeProbe? details;
    final probe = ClaudeEndpointProber(
      adopt: (ssh, assessment, found) {
        connection = ssh;
        details = found;
      },
    ).start(endpoint, secret, connectionTimeout: connectionTimeout);
    return _CheckClaude(
      endpoint,
      secret,
      probe,
      connection: () => connection,
      details: () => details,
    );
  }
}

final class _Known implements EndpointProbeTask {
  const _Known(this._assessment);
  final EndpointAssessment _assessment;
  @override
  Future<EndpointAssessment> get result => Future.value(_assessment);
  @override
  void cancel() {}
}

/// A check that also brings back the connection it found the way for.
final class _Check implements EndpointProbeTask {
  _Check(Uri endpoint, String secret, this._probe)
    : result = _probe.result.then((found) {
        if (found.canUse) CodexServers.shared.recovered(endpoint, secret);
        return found;
      });
  final EndpointProbeTask _probe;
  @override
  final Future<EndpointAssessment> result;
  @override
  void cancel() => _probe.cancel();
}

/// A Claude probe that hands its compatible connection to the pool.
final class _CheckClaude implements EndpointProbeTask {
  _CheckClaude(
    Uri endpoint,
    String secret,
    this._probe, {
    required SshConnection? Function() connection,
    required ClaudeProbe? Function() details,
  }) {
    result = _probe.result.then((found) {
      final ssh = connection();
      if (found.canUse && ssh != null) {
        ClaudeServers.shared.recovered(
          endpoint,
          secret,
          ssh,
          found,
          probe: details(),
        );
      }
      return found;
    });
  }

  final EndpointProbeTask _probe;
  @override
  late final Future<EndpointAssessment> result;
  @override
  void cancel() => _probe.cancel();
}

/// An Antigravity probe that hands its compatible connection to the pool.
final class _CheckAntigravity implements EndpointProbeTask {
  _CheckAntigravity(
    Uri endpoint,
    String secret,
    this._probe, {
    required SshConnection? Function() connection,
    required AntigravityProbe? Function() details,
  }) {
    result = _probe.result.then((found) {
      final ssh = connection();
      if (found.canUse && ssh != null) {
        AntigravityServers.shared.recovered(
          endpoint,
          secret,
          ssh,
          found,
          probe: details(),
        );
      }
      return found;
    });
  }

  final EndpointProbeTask _probe;
  @override
  late final Future<EndpointAssessment> result;
  @override
  void cancel() => _probe.cancel();
}
