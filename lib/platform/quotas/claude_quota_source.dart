import 'dart:async';
import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_claude/harness_claude.dart'
    show claudeUsageCommand, claudeUsageRequest;

import '../../shared/quotas/provider_quota_source.dart';
import '../sessions/claude/claude_models.dart';
import '../sessions/claude/claude_servers.dart';
import 'provider_quota_readers.dart';

/// The plan limits of the account a Claude Code server is signed in to, as
/// that Claude Code itself tells them over the server's connection: no login
/// leaves the server.
final class ClaudeQuotaSource implements LiveProviderQuotaSource {
  ClaudeQuotaSource(
    EndpointProfile profile,
    EndpointCredential credential, {
    ClaudeServers? servers,
    DateTime Function()? now,
    this.deadline = const Duration(seconds: 30),
  }) : _now = now ?? DateTime.now {
    try {
      _lease = (servers ?? ClaudeServers.shared).acquire(profile, credential);
    } on FormatException {
      _lease = null;
    }
  }

  /// What answers [claudeUsageRequest] on its input, started from the Claude
  /// Code the probe found, in the home directory.
  static final script = () {
    const command = claudeUsageCommand;
    assert(command.startsWith('claude '));
    return 'cd "\$HOME" 2>/dev/null || cd /; '
        'exec "\$1" ${command.substring('claude '.length)}';
  }();

  late final ClaudeLease? _lease;
  final DateTime Function() _now;
  final Duration deadline;
  bool _closed = false;

  static ProviderQuotaReport _report(
    ProviderQuotaStatus status,
    DateTime at,
    List<ProviderQuotaWindow> windows,
  ) => ProviderQuotaReport(
    provider: QuotaProvider.anthropic,
    status: status,
    observedAt: at,
    windows: windows,
    modelProviderIds: const [claudeProvider],
    accountSource: ProviderQuotaAccountSource.claudeCode,
  );

  /// What the conversations followed here hear as they work.
  @override
  Stream<ProviderQuotaReport> get live =>
      _lease?.server.data.limits.stream.map((event) {
        final (:session, :week) = event.limits;
        return _report(ProviderQuotaStatus.ok, _now(), [
          if (session != null)
            ProviderQuotaWindow(
              kind: QuotaWindowKind.rolling,
              length: const Duration(hours: 5),
              usedPercent: session.usedPercent,
              resetsAt: session.resetsAt,
            ),
          if (week != null)
            ProviderQuotaWindow(
              kind: QuotaWindowKind.weekly,
              usedPercent: week.usedPercent,
              resetsAt: week.resetsAt,
            ),
        ]);
      }) ??
      const Stream.empty();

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
    final probe = lease.server.probe;
    if (lease.server.claudePath == null) {
      return ProviderDetection(
        availability: ProviderLoginAvailability.notOffered,
      );
    }
    return ProviderDetection(
      availability: ProviderLoginAvailability.available,
      connected: [if (probe?.auth.loggedIn ?? false) QuotaProvider.anthropic],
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
    ]) => _report(status, _now(), windows);
    if (!enabled.contains(QuotaProvider.anthropic)) return fetch();
    if (stillEnabled != null) {
      final still = await stillEnabled(QuotaProvider.anthropic);
      if (still == null) {
        return fetch([report(ProviderQuotaStatus.consentUnavailable)]);
      }
      if (!still) return fetch();
    }
    if (_closed) throw const ProviderQuotaCancelled();
    final String claude;
    try {
      await lease.server.ready();
      final path = lease.server.claudePath;
      if (path == null) {
        return fetch(const [], ProviderLoginAvailability.notOffered);
      }
      claude = path;
    } on Object {
      if (_closed) throw const ProviderQuotaCancelled();
      return fetch([report(ProviderQuotaStatus.network)]);
    }
    try {
      final run = await lease.server.runs.shell.run(
        script,
        [claude],
        stdin: utf8.encode('$claudeUsageRequest\n'),
        timeout: deadline,
      );
      if (_closed) throw const ProviderQuotaCancelled();
      final read = readClaudeUsage(run.stdoutText, run.exitCode);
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
