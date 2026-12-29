import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_ssh/codewalk_ssh.dart';
import 'package:harness_antigravity/harness_antigravity.dart';
import 'package:harness_claude/harness_claude.dart';
import 'package:harness_codex/harness_codex.dart';
import 'package:harness_omp/harness_omp.dart';

import '../../shared/diagnostics/diagnostics_controller.dart';
import '../sessions/antigravity/antigravity_servers.dart';
import '../sessions/claude/claude_servers.dart';
import '../sessions/codex/codex_servers.dart';
import '../sessions/omp/omp_servers.dart';
import '../ssh/ssh_diagnostics_bridge.dart';
import 'ssh_harness.dart';

/// What answers over SSH: Claude Code, Antigravity or Codex (ADR-072,
/// ADR-073, ADR-074).
///
/// When [fresh] is true (manual Add/Edit/Renew verification), bypasses cached
/// `known()` assessments and the connection pool so a stale transport never
/// hides a rejected credential or changed host key.
///
/// Fresh checks can start the service a harness keeps on its server; a look at
/// what is installed opts out with [startServices].
EndpointProber? createSshProber({
  bool fresh = false,
  bool startServices = true,
  DiagnosticsController? diagnostics,
}) => _SshProber(
  fresh: fresh,
  startServices: startServices,
  diagnostics: diagnostics,
);

final class _SshProber implements EndpointProber {
  const _SshProber({
    required this.fresh,
    required this.startServices,
    this.diagnostics,
  });

  final bool fresh;
  final bool startServices;
  final DiagnosticsController? diagnostics;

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
    SshHarness.omp => _startOmp(endpoint, secret, connectionTimeout),
    SshHarness.codex when fresh && !startServices => CodexInstallationLook(
      endpoint,
      secret,
      timeout: connectionTimeout ?? const Duration(seconds: 15),
    ),
    SshHarness.codex => _startCodex(
      endpoint,
      secret,
      connectionTimeout,
      harnessKind,
    ),
    null => const _Known(EndpointAssessment(EndpointStatus.unrecognized)),
  };

  EndpointProbeTask _startCodex(
    Uri endpoint,
    String secret,
    Duration? connectionTimeout,
    String? harnessKind,
  ) {
    if (!fresh) {
      final known = CodexServers.shared.known(endpoint, secret);
      if (known != null) return _Known(known);
    }
    final watch = _startWatch(diagnostics);
    final probe =
        CodexEndpointProber(
          clientVersion: '2',
          connector: (uri, access) => CodexSsh.connect(
            host: uri.host,
            port: uri.hasPort ? uri.port : 22,
            login: access!,
            timeout: connectionTimeout ?? const Duration(seconds: 15),
            open:
                ({
                  required host,
                  required port,
                  required login,
                  required timeout,
                }) => fresh
                ? SshConnection.connect(
                    host: host,
                    port: port,
                    login: login,
                    timeout: timeout,
                    observer: SshConnectionPool.shared.observer,
                  )
                : SshConnectionPool.shared.connect(
                    host: host,
                    port: port,
                    login: login,
                    timeout: timeout,
                    probe: true,
                  ),
          ),
        ).start(
          endpoint,
          secret,
          connectionTimeout: connectionTimeout,
          harnessKind: harnessKind,
        );
    return _Check(
      endpoint,
      secret,
      probe,
      fresh: fresh,
      diagnostics: diagnostics,
      watch: watch,
    );
  }

  EndpointProbeTask _startAntigravity(
    Uri endpoint,
    String secret,
    Duration? connectionTimeout,
  ) {
    if (!fresh) {
      final known = AntigravityServers.shared.known(endpoint, secret);
      if (known != null) return _Known(known);
    }
    final watch = _startWatch(diagnostics);
    HostConnection? connection;
    AntigravityProbe? details;
    final probe = AntigravityEndpointProber(
      connector: (uri, access) => fresh
          ? SshConnection.connect(
              host: uri.host,
              port: uri.hasPort ? uri.port : 22,
              login: access!,
              timeout: connectionTimeout ?? const Duration(seconds: 15),
              observer: SshConnectionPool.shared.observer,
            )
          : SshConnectionPool.shared.connect(
              host: uri.host,
              port: uri.hasPort ? uri.port : 22,
              login: access!,
              timeout: connectionTimeout ?? const Duration(seconds: 15),
              probe: true,
            ),
      adopt: fresh
          ? null
          : (ssh, assessment, found) {
              connection = ssh;
              details = found;
            },
    ).start(endpoint, secret, connectionTimeout: connectionTimeout);
    return _CheckAntigravity(
      endpoint,
      secret,
      probe,
      fresh: fresh,
      diagnostics: diagnostics,
      watch: watch,
      connection: () => connection,
      details: () => details,
    );
  }

  EndpointProbeTask _startClaude(
    Uri endpoint,
    String secret,
    Duration? connectionTimeout,
  ) {
    if (!fresh) {
      final known = ClaudeServers.shared.known(endpoint, secret);
      if (known != null) return _Known(known);
    }
    final watch = _startWatch(diagnostics);
    HostConnection? connection;
    ClaudeProbe? details;
    final probe = ClaudeEndpointProber(
      connector: (uri, access) => fresh
          ? SshConnection.connect(
              host: uri.host,
              port: uri.hasPort ? uri.port : 22,
              login: access!,
              timeout: connectionTimeout ?? const Duration(seconds: 15),
              observer: SshConnectionPool.shared.observer,
            )
          : SshConnectionPool.shared.connect(
              host: uri.host,
              port: uri.hasPort ? uri.port : 22,
              login: access!,
              timeout: connectionTimeout ?? const Duration(seconds: 15),
              probe: true,
            ),
      adopt: fresh
          ? null
          : (ssh, assessment, found) {
              connection = ssh;
              details = found;
            },
    ).start(endpoint, secret, connectionTimeout: connectionTimeout);
    return _CheckClaude(
      endpoint,
      secret,
      probe,
      fresh: fresh,
      diagnostics: diagnostics,
      watch: watch,
      connection: () => connection,
      details: () => details,
    );
  }

  EndpointProbeTask _startOmp(
    Uri endpoint,
    String secret,
    Duration? connectionTimeout,
  ) {
    if (!fresh) {
      final known = OmpServers.shared.known(endpoint, secret);
      if (known != null) return _Known(known);
    }
    final watch = _startWatch(diagnostics);
    HostConnection? connection;
    OmpProbe? details;
    final probe = OmpEndpointProber(
      connector: (uri, access) => fresh
          ? SshConnection.connect(
              host: uri.host,
              port: uri.hasPort ? uri.port : 22,
              login: access!,
              timeout: connectionTimeout ?? const Duration(seconds: 15),
              observer: SshConnectionPool.shared.observer,
            )
          : SshConnectionPool.shared.connect(
              host: uri.host,
              port: uri.hasPort ? uri.port : 22,
              login: access!,
              timeout: connectionTimeout ?? const Duration(seconds: 15),
              probe: true,
            ),
      adopt: fresh
          ? null
          : (ssh, assessment, found) {
              connection = ssh;
              details = found;
            },
    ).start(endpoint, secret, connectionTimeout: connectionTimeout);
    return _CheckOmp(
      endpoint,
      secret,
      probe,
      fresh: fresh,
      diagnostics: diagnostics,
      watch: watch,
      connection: () => connection,
      details: () => details,
    );
  }
}

/// Looks at the installed Codex alone: its own check starts the daemon.
final class CodexInstallationLook implements EndpointProbeTask {
  /// [open] is replaceable so tests can stand in for the server.
  CodexInstallationLook(
    Uri endpoint,
    String secret, {
    Duration timeout = const Duration(seconds: 15),
    this.open = _connect,
  }) {
    result = _look(endpoint, secret, timeout).then((found) {
      _evictIfIdentityChanged(endpoint, found);
      return found;
    });
  }

  final Future<HostConnection> Function({
    required String host,
    required int port,
    required SshAccess login,
    required Duration timeout,
  })
  open;

  static Future<HostConnection> _connect({
    required String host,
    required int port,
    required SshAccess login,
    required Duration timeout,
  }) => SshConnection.connect(
    host: host,
    port: port,
    login: login,
    timeout: timeout,
    observer: SshConnectionPool.shared.observer,
  );

  HostConnection? _connection;
  bool _cancelled = false;

  @override
  late final Future<EndpointAssessment> result;

  Future<EndpointAssessment> _look(
    Uri endpoint,
    String secret,
    Duration timeout,
  ) async {
    const cancelled = EndpointAssessment(EndpointStatus.cancelled);
    var signedIn = false;
    try {
      final connection = _connection = await open(
        host: endpoint.host,
        port: endpoint.hasPort ? endpoint.port : 22,
        login: SshAccess.decode(secret),
        timeout: timeout,
      );
      signedIn = true;
      if (_cancelled) return cancelled;
      final answer = await connection.run(
        CodexSsh.cliVersion,
        timeout: timeout,
      );
      if (_cancelled) return cancelled;
      if (answer.exitCode == 127) {
        return const EndpointAssessment(EndpointStatus.harnessMissing);
      }
      return codexAssessment(
        answer.exitCode == 0
            ? codexCliVersion(utf8.decode(answer.stdout, allowMalformed: true))
            : null,
      );
    } on SshException catch (error) {
      return _cancelled
          ? cancelled
          : signedIn
          ? const EndpointAssessment(EndpointStatus.unrecognized)
          : sshAssessment(error);
    } on FormatException {
      return EndpointAssessment(
        signedIn
            ? EndpointStatus.unrecognized
            : EndpointStatus.credentialUnusable,
      );
    } on Object {
      // Past the sign-in only this harness failed to answer.
      return _cancelled
          ? cancelled
          : EndpointAssessment(
              signedIn
                  ? EndpointStatus.unrecognized
                  : EndpointStatus.unreachable,
            );
    } finally {
      await _connection?.close();
    }
  }

  @override
  void cancel() {
    _cancelled = true;
    _connection?.close().ignore();
  }
}

Stopwatch? _startWatch(DiagnosticsController? diagnostics) =>
    diagnostics != null && diagnostics.enabled ? (Stopwatch()..start()) : null;

void _finishWatch(
  Stopwatch? watch,
  DiagnosticsController? diagnostics,
  EndpointAssessment found,
) {
  if (watch == null) return;
  watch.stop();
  recordServerProbe(
    diagnostics,
    ok: found.canUse,
    cancelled: found.status == EndpointStatus.cancelled,
    elapsedMs: watch.elapsedMilliseconds,
  );
}

void _evictIfIdentityChanged(Uri endpoint, EndpointAssessment found) {
  if (found.status != EndpointStatus.identityChanged) return;
  SshConnectionPool.shared.evictHostPort(
    endpoint.host,
    endpoint.hasPort ? endpoint.port : 22,
  );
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
  _Check(
    Uri endpoint,
    String secret,
    this._probe, {
    required bool fresh,
    DiagnosticsController? diagnostics,
    Stopwatch? watch,
  }) : result = _probe.result.then((found) {
         _finishWatch(watch, diagnostics, found);
         if (fresh) _evictIfIdentityChanged(endpoint, found);
         if (!fresh && found.canUse) {
           CodexServers.shared.recovered(endpoint, secret);
         }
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
    required bool fresh,
    DiagnosticsController? diagnostics,
    Stopwatch? watch,
    required HostConnection? Function() connection,
    required ClaudeProbe? Function() details,
  }) {
    result = _probe.result.then((found) {
      _finishWatch(watch, diagnostics, found);
      if (fresh) _evictIfIdentityChanged(endpoint, found);
      final ssh = connection();
      if (!fresh && found.canUse && ssh != null) {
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
    required bool fresh,
    DiagnosticsController? diagnostics,
    Stopwatch? watch,
    required HostConnection? Function() connection,
    required AntigravityProbe? Function() details,
  }) {
    result = _probe.result.then((found) {
      _finishWatch(watch, diagnostics, found);
      if (fresh) _evictIfIdentityChanged(endpoint, found);
      final ssh = connection();
      if (!fresh && found.canUse && ssh != null) {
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

/// An OMP probe that hands its compatible connection to the pool.
final class _CheckOmp implements EndpointProbeTask {
  _CheckOmp(
    Uri endpoint,
    String secret,
    this._probe, {
    required bool fresh,
    DiagnosticsController? diagnostics,
    Stopwatch? watch,
    required HostConnection? Function() connection,
    required OmpProbe? Function() details,
  }) {
    result = _probe.result.then((found) {
      _finishWatch(watch, diagnostics, found);
      if (fresh) _evictIfIdentityChanged(endpoint, found);
      final ssh = connection();
      if (!fresh && found.canUse && ssh != null) {
        OmpServers.shared.recovered(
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
