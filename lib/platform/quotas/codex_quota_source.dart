import 'dart:async';
import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_codex/harness_codex.dart';

import '../../shared/quotas/provider_quota_source.dart';
import '../sessions/codex/codex_servers.dart';
import 'provider_quota_readers.dart';

/// The limits of the ChatGPT account a Codex server is signed in to, as Codex
/// itself tells them: no login leaves the server.
final class CodexQuotaSource implements ProviderQuotaSource {
  CodexQuotaSource(
    EndpointProfile profile,
    EndpointCredential credential, {
    CodexServers? servers,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now {
    try {
      _lease = (servers ?? CodexServers.shared).acquire(profile, credential);
    } on FormatException {
      _lease = null;
    }
  }

  late final CodexLease? _lease;
  final DateTime Function() _now;
  bool _closed = false;

  static ProviderLoginAvailability _availability(CodexCallFailure failure) =>
      switch (failure) {
        CodexCallFailure.unsupported => ProviderLoginAvailability.notOffered,
        CodexCallFailure.refused => ProviderLoginAvailability.invalidAnswer,
        _ => ProviderLoginAvailability.unreachable,
      };

  @override
  Future<ProviderDetection> detect() async {
    final lease = _lease;
    if (_closed || lease == null) throw const ProviderQuotaCancelled();
    try {
      final answer = await lease.server.link.call('account/read', const {});
      return ProviderDetection(
        availability: ProviderLoginAvailability.available,
        connected: [
          if (jsonObject(answer['account'])?['type'] == 'chatgpt')
            QuotaProvider.chatGpt,
        ],
      );
    } on CodexCallException catch (error) {
      return ProviderDetection(availability: _availability(error.failure));
    }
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
      provider: QuotaProvider.chatGpt,
      status: status,
      observedAt: _now(),
      windows: windows,
      modelProviderIds: const [codexProvider],
      accountSource: ProviderQuotaAccountSource.codexCli,
    );
    if (!enabled.contains(QuotaProvider.chatGpt)) return fetch();
    if (stillEnabled != null) {
      final still = await stillEnabled(QuotaProvider.chatGpt);
      if (still == null) {
        return fetch([report(ProviderQuotaStatus.consentUnavailable)]);
      }
      if (!still) return fetch();
    }
    try {
      final answer = await lease.server.link.call(
        'account/rateLimits/read',
        const {},
      );
      final read = readCodexUsage(jsonEncode({'id': 1, 'result': answer}), 0);
      return fetch([report(read.status, read.windows)]);
    } on CodexCallException catch (error) {
      return switch (error.failure) {
        // Codex refuses an account without such limits, such as an API key.
        CodexCallFailure.refused => fetch([
          report(ProviderQuotaStatus.unsupportedLogin),
        ]),
        CodexCallFailure.unsupported => fetch(
          const [],
          ProviderLoginAvailability.notOffered,
        ),
        _ => fetch([report(ProviderQuotaStatus.network)]),
      };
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
