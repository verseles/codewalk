import 'dart:async';
import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_ssh/codewalk_ssh.dart';

import 'claude_probe.dart';
import 'claude_scripts.dart';
import 'claude_shell.dart';

typedef ClaudeSshConnector =
    Future<HostConnection> Function(Uri endpoint, SshAccess? access);

Future<SshConnection> connectClaudeSsh(
  Uri endpoint,
  SshAccess access, {
  Duration timeout = const Duration(seconds: 15),
}) => SshConnection.connect(
  host: endpoint.host,
  port: endpoint.port,
  login: access,
  timeout: timeout,
);

/// A compatible probe connection handed to the pool instead of closed.
typedef ClaudeProbeAdopt =
    void Function(
      HostConnection connection,
      EndpointAssessment assessment,
      ClaudeProbe probe,
    );

/// Runs the `probe` script and reads its reduced answer.
Future<ClaudeProbe> runClaudeProbe(ClaudeShell shell) async {
  final result = await shell.run(
    claudeProbeScript,
    const [],
    timeout: const Duration(seconds: 20),
  );
  if (result.exitCode != 0) {
    throw FormatException('probe failed: exit ${result.exitCode}');
  }
  final text = result.stdoutText.trim();
  if (text.isEmpty) throw const FormatException('probe returned nothing');
  final decoded = jsonDecode(text);
  if (decoded is! Map) {
    throw const FormatException('probe returned a non-object');
  }
  return ClaudeProbe.fromJson(Map<String, Object?>.from(decoded));
}

/// Checks that a Claude Code the app can use answers at an address.
final class ClaudeEndpointProber implements EndpointProber {
  ClaudeEndpointProber({this.connector, this.shell, this.adopt});

  final ClaudeSshConnector? connector;

  /// Runs the probe script locally instead of opening SSH; for tests.
  final ClaudeShell? shell;

  /// Receives the connection of a compatible probe, which then is not closed.
  final ClaudeProbeAdopt? adopt;

  @override
  EndpointProbeTask start(
    Uri endpoint,
    String secret, {
    Duration? connectionTimeout,
    String? harnessKind,
  }) {
    final local = shell;
    return _Probe(
      endpoint,
      secret,
      local,
      local == null
          ? connector ??
                (endpoint, access) => connectClaudeSsh(
                  endpoint,
                  access!,
                  timeout: connectionTimeout ?? const Duration(seconds: 15),
                )
          : null,
      adopt,
    );
  }
}

final class _Probe implements EndpointProbeTask {
  _Probe(
    this._endpoint,
    this._secret,
    this._localShell,
    this._connect,
    this._adopt,
  ) {
    unawaited(
      _run().then((found) {
        if (!_result.isCompleted) _result.complete(found);
      }),
    );
  }

  final Uri _endpoint;
  final String _secret;
  final ClaudeShell? _localShell;
  final ClaudeSshConnector? _connect;
  final ClaudeProbeAdopt? _adopt;
  final _result = Completer<EndpointAssessment>();
  HostConnection? _ssh;

  @override
  Future<EndpointAssessment> get result => _result.future;

  @override
  void cancel() {
    if (_result.isCompleted) return;
    _result.complete(const EndpointAssessment(EndpointStatus.cancelled));
    _hangUp();
  }

  void _hangUp() {
    final ssh = _ssh;
    _ssh = null;
    if (ssh != null) {
      unawaited(ssh.close().then((_) {}, onError: (Object _) {}));
    }
  }

  Future<EndpointAssessment> _run() async {
    final SshAccess? access;
    try {
      access = SshAccess.forEndpoint(_endpoint, _secret);
    } on FormatException {
      return const EndpointAssessment(EndpointStatus.credentialUnusable);
    }
    try {
      final ClaudeShell shell;
      HostConnection? ssh;
      if (_localShell case final local?) {
        shell = local;
      } else {
        ssh = _ssh = await _connect!(_endpoint, access);
        if (_result.isCompleted) {
          return const EndpointAssessment(EndpointStatus.cancelled);
        }
        shell = SshClaudeShell(ssh);
      }
      final probe = await runClaudeProbe(shell);
      final found = claudeAssessment(probe);
      final adopt = _adopt;
      if (ssh != null && found.canUse && adopt != null) {
        adopt(ssh, found, probe);
        _ssh = null;
      }
      return found;
    } on SshException catch (error) {
      return claudeSshAssessment(error);
    } on TimeoutException {
      return const EndpointAssessment(EndpointStatus.unreachable);
    } on FormatException {
      return const EndpointAssessment(EndpointStatus.unrecognized);
    } on Object {
      return const EndpointAssessment(EndpointStatus.unrecognized);
    } finally {
      // The result never waits for the goodbye.
      _hangUp();
    }
  }
}

/// Maps the probe answer to what the add-server flow and health check show.
EndpointAssessment claudeAssessment(ClaudeProbe probe) {
  if (probe.claudePath == null) {
    return const EndpointAssessment(EndpointStatus.harnessMissing);
  }
  final rawVersion = probe.version;
  if (rawVersion == null) {
    return const EndpointAssessment(EndpointStatus.unrecognized);
  }
  final parsed = _parseClaudeVersion(rawVersion);
  // Another program may have the same name on Windows, and a version too.
  if (parsed == null ||
      probe.isLocalWindows && !rawVersion.contains('Claude Code')) {
    return const EndpointAssessment(EndpointStatus.unrecognized);
  }
  final minimum = _parseClaudeVersion(claudeMinimumVersion)!;
  if (_compareClaudeVersions(parsed, minimum) < 0) {
    return EndpointAssessment(
      EndpointStatus.belowMinimum,
      version: parsed.canonical,
    );
  }
  final os = probe.os?.toLowerCase();
  if (os != 'linux' && os != 'darwin' && !probe.isLocalWindows) {
    return EndpointAssessment(
      EndpointStatus.unsupportedPlatform,
      version: parsed.canonical,
      detail: EndpointDetail.unsupportedSystem,
    );
  }
  if (!probe.canDetach) {
    return EndpointAssessment(
      EndpointStatus.unsupportedPlatform,
      version: parsed.canonical,
      detail: EndpointDetail.cannotKeepRunning,
    );
  }
  if (!probe.auth.loggedIn) {
    return EndpointAssessment(
      EndpointStatus.harnessSignedOut,
      version: parsed.canonical,
    );
  }
  return EndpointAssessment(
    EndpointStatus.compatible,
    version: parsed.canonical,
  );
}

EndpointAssessment claudeSshAssessment(SshException error) {
  final identity = switch (error) {
    SshException(:final hostKey?, :final fingerprint?) => EndpointIdentity(
      fingerprint: fingerprint,
      proof: '$hostKey',
    ),
    _ => null,
  };
  return EndpointAssessment(switch (error.failure) {
    SshFailure.unreachable ||
    SshFailure.disconnected => EndpointStatus.unreachable,
    SshFailure.unknownHostKey => EndpointStatus.identityUnconfirmed,
    SshFailure.changedHostKey => EndpointStatus.identityChanged,
    SshFailure.invalidPrivateKey ||
    SshFailure.passphraseNeeded => EndpointStatus.credentialUnusable,
    SshFailure.refusedLogin => EndpointStatus.authenticationRequired,
    SshFailure.channelRefused => EndpointStatus.serviceUnavailable,
  }, identity: identity);
}

final class _ClaudeVersion {
  const _ClaudeVersion(
    this.major,
    this.minor,
    this.patch,
    this.prerelease,
    this.canonical,
  );
  final int major;
  final int minor;
  final int patch;
  final String? prerelease;
  final String canonical;
}

final _claudeVersionPattern = RegExp(
  r'^\s*v?(\d+)\.(\d+)\.(\d+)(-[0-9A-Za-z.-]+)?',
);

_ClaudeVersion? _parseClaudeVersion(String text) {
  final match = _claudeVersionPattern.firstMatch(text);
  if (match == null) return null;
  final major = int.tryParse(match.group(1)!);
  final minor = int.tryParse(match.group(2)!);
  final patch = int.tryParse(match.group(3)!);
  if (major == null || minor == null || patch == null) return null;
  final prerelease = match.group(4);
  return _ClaudeVersion(
    major,
    minor,
    patch,
    prerelease,
    '$major.$minor.$patch${prerelease ?? ''}',
  );
}

int _compareClaudeVersions(_ClaudeVersion a, _ClaudeVersion b) {
  if (a.major != b.major) return a.major.compareTo(b.major);
  if (a.minor != b.minor) return a.minor.compareTo(b.minor);
  if (a.patch != b.patch) return a.patch.compareTo(b.patch);
  if (a.prerelease == b.prerelease) return 0;
  if (a.prerelease == null) return 1;
  if (b.prerelease == null) return -1;
  return a.prerelease!.compareTo(b.prerelease!);
}
