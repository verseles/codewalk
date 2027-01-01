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
import '../sessions/codex/windows_codex.dart';
import '../sessions/omp/omp_servers.dart';
import 'local_host_io.dart';
import 'local_opencode_io.dart';
import 'ssh_harness.dart';

typedef LocalHostOpener = Future<HostConnection> Function({bool refresh});

/// What answers on this computer (#763).
///
/// Fresh checks read the login environment again. Connection checks can start
/// a service; installation checks opt out with [startServices].
EndpointProber? createLocalProber({
  bool fresh = false,
  bool startServices = true,
  LocalHostOpener? open,
  LocalOpenCode? openCode,
  WindowsCodex? Function() windowsCodex = WindowsCodex.here,
}) => _LocalProber(
  fresh,
  fresh && startServices,
  open ?? openLocalHost,
  open ?? openLocalClaudeHost,
  openCode ?? LocalOpenCode.shared,
  windowsCodex,
);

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
  const _LocalProber(
    this._fresh,
    this._starts,
    this._open,
    this._openClaude,
    this._openCode,
    this._windowsCodex,
  );

  final bool _fresh;
  final bool _starts;

  /// Only sees what is installed: its connection is its own, and closing the
  /// one a conversation uses would end it.
  bool get _looks => _fresh && !_starts;
  final LocalHostOpener _open;
  final LocalHostOpener _openClaude;
  final LocalOpenCode _openCode;

  /// Codex where there is no POSIX shell; null elsewhere.
  final WindowsCodex? Function() _windowsCodex;

  @override
  EndpointProbeTask start(
    Uri endpoint,
    String secret, {
    Duration? connectionTimeout,
    String? harnessKind,
  }) => _Task(
    (cancelled) => switch (sshHarnessOf(harnessKind ?? 'opencode')) {
      null when (harnessKind ?? 'opencode') == 'opencode' => switch ((
        _fresh,
        _starts,
      )) {
        (true, true) => _openCode.ensure(asked: true),
        (true, false) => _openCode.checkInstallation(),
        _ => _openCode.discover(),
      },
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
    if (!_starts) {
      if (!_fresh) {
        if (servers.known(endpoint, secret) case final known?) return known;
      }
      final result = await _askCodex();
      if (result.exitCode == 127) {
        return const EndpointAssessment(EndpointStatus.harnessMissing);
      }
      final output = utf8.decode(result.stdout, allowMalformed: true);
      if (_fresh) {
        return codexAssessment(
          result.exitCode == 0 ? codexCliVersion(output) : null,
        );
      }
      final running = codexRunningVersion(output);
      return running == null ? _stopped : codexAssessment(running);
    }
    final found = await CodexEndpointProber(
      clientVersion: '2',
      connector: (_, _) async => switch (_windowsCodex()) {
        final windows? => CodexSsh.on(windows),
        null => CodexSsh.fromConnection(
          await _open(refresh: true),
          startCommand: CodexSsh.localDaemonStart,
        ),
      },
    ).start(endpoint, secret).result;
    if (found.canUse) servers.recovered(endpoint, secret);
    return found;
  }

  /// The version of the installed CLI when [_fresh], else of the running
  /// daemon; neither starts anything.
  Future<SshRunResult> _askCodex() async {
    const timeout = Duration(seconds: 15);
    if (_windowsCodex() case final windows?) {
      return windows.run(
        _fresh ? WindowsCodex.cliVersion : WindowsCodex.daemonStatus,
        timeout: timeout,
      );
    }
    final host = await _open(refresh: _fresh);
    try {
      return await host.run(
        _fresh ? CodexSsh.localCliVersion : CodexSsh.localDaemonStatus,
        timeout: timeout,
      );
    } finally {
      await host.close();
    }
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
      connector: (_, _) => _openClaude(refresh: _fresh),
      adopt: _looks
          ? null
          : (connection, _, probe) {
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
      adopt: _looks
          ? null
          : (connection, _, probe) {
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
      adopt: _looks
          ? null
          : (connection, _, probe) {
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
