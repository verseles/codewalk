import 'dart:async';
import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_ssh/codewalk_ssh.dart';
import 'package:harness_antigravity/harness_antigravity.dart';
import 'package:harness_claude/harness_claude.dart';
import 'package:harness_codex/harness_codex.dart';
import 'package:harness_omp/harness_omp.dart';

import '../sessions/antigravity/antigravity_servers.dart';
import '../sessions/claude/claude_servers.dart';
import '../sessions/codex/codex_servers.dart';
import '../sessions/omp/omp_servers.dart';
import 'local_host_io.dart';
import 'local_opencode_io.dart';
import 'ssh_harness.dart';

typedef LocalHostOpener = Future<HostConnection> Function({bool refresh});

/// What answers on this computer (#763).
///
/// When [fresh] is true (adding a server, or a check the user asked for), the
/// login environment is read again, as after an installation, and a service
/// that does not run is started. Any other check only looks.
EndpointProber? createLocalProber({
  bool fresh = false,
  LocalHostOpener open = openLocalHost,
  LocalOpenCode? openCode,
}) => _LocalProber(fresh, open, openCode ?? LocalOpenCode.shared);

/// Starts a local harness's background service on an explicit user open,
/// respecting failure pauses and never touching other harnesses.
Future<EndpointAssessment?> prepareLocalEndpoint(
  EndpointProfile profile, {
  LocalOpenCode? openCode,
}) async {
  if (!profile.isLocal) return null;
  final kind = profile.harnessKind ?? 'opencode';
  if (sshHarnessOf(kind) == null && kind == 'opencode') {
    return (openCode ?? LocalOpenCode.shared).ensure();
  }
  return null;
}

final class _LocalProber implements EndpointProber {
  const _LocalProber(this._fresh, this._open, this._openCode);

  final bool _fresh;
  final LocalHostOpener _open;
  final LocalOpenCode _openCode;

  @override
  EndpointProbeTask start(
    Uri endpoint,
    String secret, {
    Duration? connectionTimeout,
    String? harnessKind,
  }) => _Task(
    (cancelled) => switch (sshHarnessOf(harnessKind ?? 'opencode')) {
      null when (harnessKind ?? 'opencode') == 'opencode' =>
        _fresh ? _openCode.ensure(asked: true) : _openCode.discover(),
      SshHarness.codex => _codex(endpoint, secret),
      SshHarness.claude => _claude(endpoint, secret, cancelled),
      SshHarness.antigravity => _antigravity(endpoint, secret, cancelled),
      SshHarness.omp => _omp(endpoint, secret, cancelled),
      null => Future.value(
        const EndpointAssessment(EndpointStatus.unrecognized),
      ),
    },
  );

  Future<EndpointAssessment> _codex(Uri endpoint, String secret) async {
    final servers = CodexServers.shared;
    if (!_fresh) {
      if (servers.known(endpoint, secret) case final known?) return known;
      final host = await _open();
      try {
        final result = await host.run(
          CodexSsh.localDaemonStatus,
          timeout: const Duration(seconds: 15),
        );
        if (result.exitCode == 127) {
          return const EndpointAssessment(EndpointStatus.harnessMissing);
        }
        final version = codexRunningVersion(
          utf8.decode(result.stdout, allowMalformed: true),
        );
        return version == null ? _stopped : codexAssessment(version);
      } finally {
        await host.close();
      }
    }
    final found = await CodexEndpointProber(
      clientVersion: '2',
      connector: (_, _) async => CodexSsh.fromConnection(
        await _open(refresh: true),
        startCommand: CodexSsh.localDaemonStart,
      ),
    ).start(endpoint, secret).result;
    if (found.canUse) servers.recovered(endpoint, secret);
    return found;
  }

  /// Claude Code and Antigravity have no service: looking at them starts nothing that stays.
  Future<EndpointAssessment> _claude(
    Uri endpoint,
    String secret,
    bool Function() cancelled,
  ) async {
    final servers = ClaudeServers.shared;
    if (!_fresh) {
      if (servers.known(endpoint, secret) case final known?) return known;
    }
    HostConnection? host;
    ClaudeProbe? details;
    final found = await ClaudeEndpointProber(
      connector: (_, _) => _open(refresh: _fresh),
      adopt: (connection, _, probe) {
        host = connection;
        details = probe;
      },
    ).start(endpoint, secret).result;
    if (host case final host?) {
      if (cancelled()) {
        await host.close();
      } else {
        servers.recovered(endpoint, secret, host, found, probe: details);
      }
    }
    return found;
  }

  Future<EndpointAssessment> _antigravity(
    Uri endpoint,
    String secret,
    bool Function() cancelled,
  ) async {
    final servers = AntigravityServers.shared;
    if (!_fresh) {
      if (servers.known(endpoint, secret) case final known?) return known;
    }
    HostConnection? host;
    AntigravityProbe? details;
    final found = await AntigravityEndpointProber(
      connector: (_, _) => _open(refresh: _fresh),
      adopt: (connection, _, probe) {
        host = connection;
        details = probe;
      },
    ).start(endpoint, secret).result;
    if (host case final host?) {
      if (cancelled()) {
        await host.close();
      } else {
        servers.recovered(endpoint, secret, host, found, probe: details);
      }
    }
    return found;
  }

  Future<EndpointAssessment> _omp(
    Uri endpoint,
    String secret,
    bool Function() cancelled,
  ) async {
    final servers = OmpServers.shared;
    if (!_fresh) {
      if (servers.known(endpoint, secret) case final known?) return known;
    }
    HostConnection? host;
    OmpProbe? details;
    final found = await OmpEndpointProber(
      connector: (_, _) => _open(refresh: _fresh),
      adopt: (connection, _, probe) {
        host = connection;
        details = probe;
      },
    ).start(endpoint, secret).result;
    if (host case final host?) {
      if (cancelled()) {
        await host.close();
      } else {
        servers.recovered(endpoint, secret, host, found, probe: details);
      }
    }
    return found;
  }

  static const _stopped = EndpointAssessment(
    EndpointStatus.serviceUnavailable,
    detail: EndpointDetail.notStarted,
  );
}

final class _Task implements EndpointProbeTask {
  _Task(Future<EndpointAssessment> Function(bool Function() cancelled) run) {
    unawaited(
      run(() => _result.isCompleted).then(
        _finish,
        onError: (Object _) =>
            _finish(const EndpointAssessment(EndpointStatus.unreachable)),
      ),
    );
  }

  final _result = Completer<EndpointAssessment>();

  void _finish(EndpointAssessment found) {
    if (!_result.isCompleted) _result.complete(found);
  }

  @override
  Future<EndpointAssessment> get result => _result.future;

  /// What was started goes on by itself: only its answer is dropped.
  @override
  void cancel() => _finish(const EndpointAssessment(EndpointStatus.cancelled));
}
