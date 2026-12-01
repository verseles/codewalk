import 'package:codewalk_core/codewalk_core.dart';

/// Builds the quota source of a server, or null when its harness does not
/// hand out provider logins: the screens then show no provider quotas.
typedef ProviderQuotaSourceFactory =
    ProviderQuotaSource? Function(
      EndpointProfile profile,
      EndpointCredential credential,
    );

/// Reads the remaining quota of a server's connected services (ADR-066).
abstract interface class ProviderQuotaSource {
  /// Asks the [enabled] services once. Services this platform cannot ask are
  /// reported without contacting the server or the service. Before a
  /// service's token is sent, [stillEnabled] confirms the user still wants
  /// it: a service it refuses is not asked and not reported, and one whose
  /// choice could not be checked (null) is not asked and reports so.
  ProviderQuotaTask read(
    Set<QuotaProvider> enabled, {
    Future<bool?> Function(QuotaProvider provider)? stillEnabled,
  });

  /// Which services hold a login, read without any secret. Throws
  /// [ProviderQuotaCancelled] once closed.
  Future<ProviderDetection> detect();

  void close();
}

abstract interface class ProviderQuotaTask {
  /// Completes with the fetch, or with [ProviderQuotaCancelled] after
  /// [cancel].
  Future<ProviderQuotaFetch> get result;

  void cancel();
}

final class ProviderQuotaCancelled implements Exception {
  const ProviderQuotaCancelled();
  @override
  String toString() => 'ProviderQuotaCancelled';
}
