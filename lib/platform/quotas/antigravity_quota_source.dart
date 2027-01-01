import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_antigravity/harness_antigravity.dart'
    show antigravityUsageCommand;

import '../../shared/quotas/provider_quota_source.dart';
import '../sessions/antigravity/antigravity_models.dart';
import '../sessions/antigravity/antigravity_servers.dart';
import 'provider_quota_readers.dart';

/// The plan limits of the account an Antigravity server is signed in to, as
/// that server's own `agy usage --json` tells them over its connection: no
/// login leaves the server.
final class AntigravityQuotaSource implements ProviderQuotaSource {
  AntigravityQuotaSource(
    EndpointProfile profile,
    EndpointCredential credential, {
    AntigravityServers? servers,
    DateTime Function()? now,
    this.deadline = const Duration(seconds: 30),
  }) : _now = now ?? DateTime.now {
    try {
      _lease = (servers ?? AntigravityServers.shared).acquire(
        profile,
        credential,
      );
    } on FormatException {
      _lease = null;
    }
  }

  /// The CLI's own usage command, started from the `agy` the probe found, in
  /// the home directory and without input. When `agy usage` fails while an
  /// API-key login is in the environment (which has no usage and prints the
  /// same sign-in message as when signed out), it adds the shared marker.
  ///
  /// Unlike the read through OpenCode (#782), it never gives the CLI an
  /// `SSH_CONNECTION`: over SSH there is a real one, and on this computer the
  /// conversations run without it too, so a login that only it would find is
  /// not the one they use.
  static final script = () {
    const command = antigravityUsageCommand;
    assert(command.startsWith('agy '));
    final args = command.substring('agy '.length);
    return 'cd "\$HOME" 2>/dev/null || cd /; '
        '"\$1" $args </dev/null || '
        '{ s=\$?; '
        '[ -n "\${GEMINI_API_KEY:-}\${GOOGLE_API_KEY:-}'
        '\${GOOGLE_GENAI_USE_VERTEXAI:-}" ] '
        '&& echo $antigravityApiKeyMarker; exit \$s; }';
  }();

  late final AntigravityLease? _lease;
  final DateTime Function() _now;
  final Duration deadline;
  bool _closed = false;

  @override
  Future<ProviderDetection> detect() async {
    final lease = _lease;
    if (_closed || lease == null) throw const ProviderQuotaCancelled();
    try {
      await lease.server.ready();
    } on Object {
      if (_closed) throw const ProviderQuotaCancelled();
      return ProviderDetection(
        availability: ProviderLoginAvailability.unreachable,
      );
    }
    if (_closed) throw const ProviderQuotaCancelled();
    if (lease.server.agyPath == null) {
      return ProviderDetection(
        availability: ProviderLoginAvailability.notOffered,
      );
    }
    return ProviderDetection(
      availability: ProviderLoginAvailability.available,
      connected: const [QuotaProvider.gemini],
    );
  }

  Future<ProviderQuotaFetch> _read(
    Set<QuotaProvider> enabled,
    Future<bool?> Function(QuotaProvider provider)? stillEnabled,
  ) async {
    final lease = _lease;
    if (_closed || lease == null) throw const ProviderQuotaCancelled();
    ProviderQuotaFetch fetch([
      List<ProviderQuotaReport> reports = const [],
      ProviderLoginAvailability availability =
          ProviderLoginAvailability.available,
    ]) => ProviderQuotaFetch(
      availability: availability,
      fetchedAt: _now(),
      reports: reports,
    );
    ProviderQuotaReport report(
      ProviderQuotaStatus status, [
      List<ProviderQuotaWindow> windows = const [],
    ]) => ProviderQuotaReport(
      provider: QuotaProvider.gemini,
      status: status,
      observedAt: _now(),
      windows: windows,
      modelProviderIds: const [antigravityProvider],
      accountSource: ProviderQuotaAccountSource.antigravityCli,
    );
    if (!enabled.contains(QuotaProvider.gemini)) return fetch();
    if (stillEnabled != null) {
      final still = await stillEnabled(QuotaProvider.gemini);
      if (still == null) {
        return fetch([report(ProviderQuotaStatus.consentUnavailable)]);
      }
      if (!still) return fetch();
    }
    if (_closed) throw const ProviderQuotaCancelled();
    final String agy;
    try {
      await lease.server.ready();
      final path = lease.server.agyPath;
      if (path == null) {
        return fetch(const [], ProviderLoginAvailability.notOffered);
      }
      agy = path;
    } on Object {
      if (_closed) throw const ProviderQuotaCancelled();
      return fetch([report(ProviderQuotaStatus.network)]);
    }
    try {
      final run = await lease.server.runs.shell.run(script, [
        agy,
      ], timeout: deadline);
      if (_closed) throw const ProviderQuotaCancelled();
      final read = readAntigravityUsage(run.stdoutText, run.exitCode);
      return fetch([report(read.status, read.windows)]);
    } on ProviderQuotaCancelled {
      rethrow;
    } on Object {
      if (_closed) throw const ProviderQuotaCancelled();
      return fetch([report(ProviderQuotaStatus.network)]);
    }
  }

  @override
  ProviderQuotaTask read(
    Set<QuotaProvider> enabled, {
    Future<bool?> Function(QuotaProvider provider)? stillEnabled,
  }) => _Task(_read(Set.of(enabled), stillEnabled));

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    _lease?.release();
  }
}

final class _Task implements ProviderQuotaTask {
  _Task(Future<ProviderQuotaFetch> read) {
    unawaited(
      read.then(
        (fetch) {
          if (!_done.isCompleted) _done.complete(fetch);
        },
        onError: (Object error) {
          if (!_done.isCompleted) _done.completeError(error);
        },
      ),
    );
  }
  final _done = Completer<ProviderQuotaFetch>();
  @override
  Future<ProviderQuotaFetch> get result => _done.future;
  @override
  Stream<ProviderQuotaReport> get reports => const Stream.empty();
  @override
  void cancel() {
    if (!_done.isCompleted) _done.completeError(const ProviderQuotaCancelled());
  }
}
