import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_net/codewalk_net.dart';

import 'error_projection.dart';
import 'goal_projection.dart';
import 'json_reads.dart';
import 'session_reader.dart';

/// What the server told of the account's OpenCode Go allowance; without a
/// number unless [status] is ok.
typedef OpenCodeGoUsage = ({
  ProviderQuotaStatus status,
  List<ProviderQuotaWindow> windows,
});

/// Reads the OpenCode Go allowance of the OpenCode account the server is
/// signed in to, through its experimental `GET /api/experimental/usage/limits`
/// (since 2.2.0, ADR-066): the server asks Console itself, so no token leaves
/// it.
///
/// The same answer names the workspace, its usage page and its budgets; only
/// the Go windows are taken, and nothing is kept or logged.
final class OpenCodeUsageLimitsClient {
  OpenCodeUsageLimitsClient(
    this.transport, {
    // The server gives Console 15 s before it answers 503.
    this.deadline = const Duration(seconds: 20),
    // The budgets beside Go list their models.
    this.maxBodyBytes = 1024 * 1024,
  });

  final EndpointHttpTransport transport;
  final Duration deadline;
  final int maxBodyBytes;
  late final _reads = OpenCodeJsonReads(
    transport,
    deadline: deadline,
    maxBodyBytes: maxBodyBytes,
    checkOpen: _checkOpen,
  );
  bool _disposed = false;

  void _checkOpen() {
    if (_disposed) {
      throw const OpenCodeSessionReadException(
        OpenCodeSessionReadFailure.closed,
      );
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _reads.dispose();
  }

  /// The Go windows, or why there are none: `notConnected` only when the
  /// server says that the account has no Go, or lacks the route. A cancelled
  /// or closed read throws [OpenCodeSessionReadException]; every other failure
  /// is a status.
  Future<OpenCodeGoUsage> readGo({RequestCancellation? cancellation}) async {
    _checkOpen();
    try {
      return await _reads.read(
        'api/experimental/usage/limits',
        _project,
        cancellation,
      );
    } on OpenCodeSessionReadException catch (error) {
      return _none(switch (error.failure) {
        OpenCodeSessionReadFailure.cancelled ||
        OpenCodeSessionReadFailure.closed => throw error,
        OpenCodeSessionReadFailure.notFound => ProviderQuotaStatus.notConnected,
        // A page where the route would be: the server has no such route.
        OpenCodeSessionReadFailure.incompatibleResponse
            when error.statusCode == 200 =>
          ProviderQuotaStatus.notConnected,
        OpenCodeSessionReadFailure.unavailable =>
          ProviderQuotaStatus.providerError,
        OpenCodeSessionReadFailure.timeout ||
        OpenCodeSessionReadFailure.connection => ProviderQuotaStatus.network,
        OpenCodeSessionReadFailure.rateLimited =>
          ProviderQuotaStatus.rateLimited,
        OpenCodeSessionReadFailure.authenticationRequired =>
          ProviderQuotaStatus.accessDenied,
        _ => ProviderQuotaStatus.unknownAnswer,
      });
    }
  }

  static OpenCodeGoUsage _none(ProviderQuotaStatus status) =>
      (status: status, windows: const []);

  static OpenCodeGoUsage _project(Object? value) {
    if (value is! Map || !value.containsKey('data')) {
      return _none(ProviderQuotaStatus.unknownAnswer);
    }
    final data = value['data'];
    // Not signed in to an account, or one without an organization.
    if (data == null) return _none(ProviderQuotaStatus.notConnected);
    if (data is! Map) return _none(ProviderQuotaStatus.unknownAnswer);
    if (!data.containsKey('go')) return _none(ProviderQuotaStatus.notConnected);
    final go = data['go'];
    if (go is! Map) return _none(ProviderQuotaStatus.unknownAnswer);
    final windows = [
      ?_window(
        go['rolling'],
        QuotaWindowKind.rolling,
        length: const Duration(hours: 5),
      ),
      ?_window(go['weekly'], QuotaWindowKind.weekly),
      ?_window(go['monthly'], QuotaWindowKind.monthly),
    ];
    return windows.isEmpty
        ? _none(ProviderQuotaStatus.unknownAnswer)
        : (status: ProviderQuotaStatus.ok, windows: windows);
  }

  /// One window, or null when it is garbled: the others still show.
  static ProviderQuotaWindow? _window(
    Object? value,
    QuotaWindowKind kind, {
    Duration? length,
  }) {
    final percent = value is Map ? value['percent'] : null;
    if (percent is! num || !percent.isFinite || percent < 0) return null;
    final resetsAt = (value as Map)['resetsAt'];
    return ProviderQuotaWindow(
      kind: kind,
      length: length,
      usedPercent: percent,
      resetsAt: openCodeInstant(resetsAt) ?? openCodeZonedInstant(resetsAt),
    );
  }
}
