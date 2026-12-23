import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_net/codewalk_net.dart';

import 'json_reads.dart';
import 'session_reader.dart';

/// Reads the provider logins OpenCode stores, through its documented
/// `GET /api/credential` route (ADR-066), for the asked services only, and
/// which services hold one, through `GET /api/integration`, and whether
/// OpenCode Go runs on the OpenCode account, through its provider record.
///
/// The route lists every stored secret; whatever was not asked for is dropped
/// while parsing and never leaves this call. Nothing is refreshed or written.
final class OpenCodeCredentialClient {
  OpenCodeCredentialClient(
    this.transport, {
    this.deadline = const Duration(seconds: 10),
    this.accountDeadline = const Duration(seconds: 5),
    this.maxBodyBytes = 512 * 1024,
    this.maxEntries = 128,
    this.maxSecretChars = 16 * 1024,
  }) {
    if (deadline <= Duration.zero ||
        accountDeadline <= Duration.zero ||
        maxBodyBytes <= 0 ||
        maxEntries <= 0 ||
        maxSecretChars <= 0) {
      throw ArgumentError('Credential read limits must be positive.');
    }
  }

  final EndpointHttpTransport transport;
  final Duration deadline;

  /// What the check of the account's Go may add to [detect].
  final Duration accountDeadline;
  final int maxBodyBytes;
  final int maxEntries;
  final int maxSecretChars;
  late final _reads = OpenCodeJsonReads(
    transport,
    deadline: deadline,
    maxBodyBytes: maxBodyBytes,
    checkOpen: _checkOpen,
  );
  late final _accountReads = OpenCodeJsonReads(
    transport,
    deadline: accountDeadline,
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
    _accountReads.dispose();
  }

  /// The logins of [wanted]. A cancelled read throws
  /// [OpenCodeSessionReadException]; every other failure is an availability.
  Future<ProviderLogins> read(
    Set<QuotaProvider> wanted, {
    RequestCancellation? cancellation,
  }) async {
    _checkOpen();
    if (wanted.isEmpty) {
      return ProviderLogins(availability: ProviderLoginAvailability.available);
    }
    try {
      return await _reads.read(
        'api/credential',
        (value) => _project(value, wanted),
        cancellation,
      );
    } on OpenCodeSessionReadException catch (error) {
      return ProviderLogins(availability: _availability(error));
    }
  }

  /// The services with a stored login, from `GET /api/integration`, which
  /// lists connections without their secrets. A login read from the
  /// environment is not stored, so it is not counted.
  ///
  /// OpenCode Go also counts for an OpenCode account whose Go models run on
  /// that account, which hands out no Go key (#681).
  Future<ProviderDetection> detect({RequestCancellation? cancellation}) async {
    _checkOpen();
    try {
      final detection = await _reads.read(
        'api/integration',
        _connected,
        cancellation,
      );
      final connected = detection.connected;
      if (!connected.contains(QuotaProvider.openCodeZen) ||
          connected.contains(QuotaProvider.openCodeGo)) {
        return detection;
      }
      final serves = await _accountServesGo(cancellation);
      return ProviderDetection(
        availability: detection.availability,
        connected: [...connected, if (serves == true) QuotaProvider.openCodeGo],
        undetermined: [if (serves == null) QuotaProvider.openCodeGo],
      );
    } on OpenCodeSessionReadException catch (error) {
      return ProviderDetection(availability: _availability(error));
    }
  }

  /// Whether the server runs the Go models on the OpenCode account: Console's
  /// configuration, for a workspace with Go, binds their provider to the
  /// account's integration instead of its own. Null when the server could not
  /// tell. The record also carries settings and headers: nothing else of it is
  /// read.
  Future<bool?> _accountServesGo(RequestCancellation? cancellation) async {
    try {
      return await _accountReads.read(
        'api/provider/${openCodeQuotaIntegrations[QuotaProvider.openCodeGo]}',
        (value) => switch (value) {
          {'data': final Map<Object?, Object?> provider} =>
            provider['integrationID'] ==
                openCodeQuotaIntegrations[QuotaProvider.openCodeZen],
          _ => throw const FormatException('provider'),
        },
        cancellation,
      );
    } on OpenCodeSessionReadException catch (error) {
      _availability(error); // Rethrows a cancelled or closed read.
      final missing =
          error.failure == OpenCodeSessionReadFailure.notFound ||
          (error.failure == OpenCodeSessionReadFailure.incompatibleResponse &&
              error.statusCode == 200);
      return missing ? false : null;
    }
  }

  ProviderDetection _connected(Object? value) {
    if (value is! Map || value['data'] is! List) {
      throw const FormatException('integration list');
    }
    final data = value['data'] as List;
    if (data.length > maxEntries) {
      throw const FormatException('too many integrations');
    }
    final connected = <QuotaProvider>{};
    for (final raw in data) {
      if (raw is! Map || raw['id'] is! String || raw['connections'] is! List) {
        throw const FormatException('integration');
      }
      final provider = _providers[raw['id']];
      if (provider == null) continue;
      for (final connection in raw['connections'] as List) {
        // Only a kind of login the service's usage endpoint takes turns the
        // service on; any other still can be turned on by hand.
        if (connection is Map &&
            connection['type'] == 'credential' &&
            (connection['method'] == _readableMethods[provider] ||
                // Claude Agent's login is read on the server (#616).
                (raw['id'] == _claudeAgent &&
                    connection['method'] == 'external'))) {
          connected.add(provider);
        }
      }
    }
    return ProviderDetection(
      availability: ProviderLoginAvailability.available,
      connected: connected,
    );
  }

  /// A cancelled or closed read is rethrown; every other failure is an
  /// availability.
  static ProviderLoginAvailability _availability(
    OpenCodeSessionReadException error,
  ) => switch (error.failure) {
    OpenCodeSessionReadFailure.cancelled ||
    OpenCodeSessionReadFailure.closed => throw error,
    OpenCodeSessionReadFailure.authenticationRequired =>
      ProviderLoginAvailability.unauthorized,
    OpenCodeSessionReadFailure.notFound => ProviderLoginAvailability.notOffered,
    OpenCodeSessionReadFailure.incompatibleResponse ||
    OpenCodeSessionReadFailure.invalidRequest ||
    OpenCodeSessionReadFailure.bodyTooLarge ||
    OpenCodeSessionReadFailure.projectionBudget ||
    OpenCodeSessionReadFailure.unsupportedQuery ||
    OpenCodeSessionReadFailure.invalidScope ||
    OpenCodeSessionReadFailure.invalidCursor =>
      ProviderLoginAvailability.invalidAnswer,
    _ => ProviderLoginAvailability.unreachable,
  };

  ProviderLogins _project(Object? value, Set<QuotaProvider> wanted) {
    if (value is! Map || value['data'] is! List) {
      throw const FormatException('credential list');
    }
    final data = value['data'] as List;
    if (data.length > maxEntries) {
      throw const FormatException('too many credentials');
    }
    final found = <QuotaProvider, List<_Candidate>>{};
    for (final raw in data) {
      final candidate = _candidate(raw, wanted);
      if (candidate != null) {
        (found[candidate.provider] ??= []).add(candidate);
      }
    }
    final logins = <ProviderLogin>[];
    final skipped = <QuotaProvider, ProviderQuotaStatus>{};
    final onServer = <QuotaProvider>{};
    for (final provider in wanted) {
      final active = [
        for (final candidate in found[provider] ?? const <_Candidate>[])
          if (candidate.active) candidate,
      ];
      // Only logins the usage endpoint takes compete; an unusable one beside
      // a usable one is ignored. A login on the server competes too: beside
      // a token, the two may be different accounts.
      final usable = [for (final candidate in active) ?candidate.login];
      final server = active.where((candidate) => candidate.onServer).length;
      if (active.isEmpty) {
        skipped[provider] = ProviderQuotaStatus.notConnected;
      } else if (usable.length + server > 1) {
        skipped[provider] = ProviderQuotaStatus.ambiguousLogin;
      } else if (usable.length == 1) {
        logins.add(usable.single);
      } else if (server == 1) {
        onServer.add(provider);
      } else {
        skipped[provider] = ProviderQuotaStatus.unsupportedLogin;
      }
    }
    return ProviderLogins(
      availability: ProviderLoginAvailability.available,
      logins: logins,
      skipped: skipped,
      onServer: onServer,
    );
  }

  /// One stored entry of an asked service: its login, or null when the
  /// service's usage endpoint does not take this kind of login.
  _Candidate? _candidate(Object? raw, Set<QuotaProvider> wanted) {
    if (raw is! Map) throw const FormatException('credential entry');
    final integration = raw['integrationID'];
    final active = raw['active'];
    final value = raw['value'];
    if (integration is! String || active is! bool || value is! Map) {
      throw const FormatException('credential entry');
    }
    final provider = _providers[integration];
    if (provider == null || !wanted.contains(provider)) return null;
    final type = value['type'];
    final methodID = value['methodID'];
    final metadata = value['metadata'];
    ProviderLogin? login(
      String? secret, {
      DateTime? expiresAt,
      String? account,
    }) {
      final checked = _secret(secret);
      if (checked == null) return null;
      return ProviderLogin(
        provider: provider,
        secret: checked,
        modelProviderIds: [integration],
        accountId: account,
        expiresAt: expiresAt,
      );
    }

    final ProviderLogin? result = switch ((provider, type)) {
      (QuotaProvider.openRouter || QuotaProvider.deepSeek, 'key') => login(
        _string(value['key']),
      ),
      (QuotaProvider.chatGpt, 'oauth')
          when methodID == 'chatgpt-browser' ||
              methodID == 'chatgpt-headless' =>
        login(
          _string(value['access']),
          expiresAt: _expires(value['expires']),
          account: _account(metadata),
        ),
      // OpenCode keeps the GitHub token in `refresh` for its own logins and
      // for the ones imported from v1, whose `access` was a short Copilot
      // token; an Enterprise account answers on another host.
      (QuotaProvider.githubCopilot, 'oauth')
          when !(metadata is Map && metadata['enterpriseUrl'] is String) =>
        login(_string(value['refresh'])),
      (QuotaProvider.anthropic, 'oauth') => login(
        _string(value['access']),
        expiresAt: _expires(value['expires']),
      ),
      (QuotaProvider.openCodeGo, 'key') => login(_string(value['key'])),
      // The Console balance needs the organization; an API key or a login
      // without one cannot read it.
      (QuotaProvider.openCodeZen, 'oauth') when _org(metadata) != null => login(
        _string(value['access']),
        expiresAt: _expires(value['expires']),
        account: _org(metadata),
      ),
      _ => null,
    };
    // Claude Agent keeps its login with Claude Code on the server. ChatGPT's
    // token-sharing sign-in has no app-readable usage endpoint, so its quota
    // is read by the server's own Codex CLI instead (#637, ADR-066 amendment).
    // Neither login hands a token to the app.
    final onServer =
        (integration == _claudeAgent &&
            type == 'external' &&
            value['methodID'] == 'claude-login') ||
        (integration == 'openai' &&
            type == 'oauth' &&
            methodID == 'chatgpt-token-sharing');
    return _Candidate(provider, active, result, onServer: onServer);
  }

  ProviderSecret? _secret(String? value) {
    // Only a token a bearer header can carry counts as a login.
    if (value == null ||
        value.length > maxSecretChars ||
        !isBearerToken(value)) {
      return null;
    }
    return ProviderSecret(value);
  }
}

/// The OpenCode integration, and model provider, each service is stored as.
const openCodeQuotaIntegrations = <QuotaProvider, String>{
  QuotaProvider.chatGpt: 'openai',
  QuotaProvider.githubCopilot: 'github-copilot',
  QuotaProvider.openRouter: 'openrouter',
  QuotaProvider.deepSeek: 'deepseek',
  QuotaProvider.anthropic: 'anthropic',
  QuotaProvider.openCodeGo: 'opencode-go',
  QuotaProvider.openCodeZen: 'opencode',
  QuotaProvider.gemini: 'google',
};

/// OpenCode's Claude Agent integration: a Claude plan through Claude Code,
/// and the model provider of its models.
const openCodeClaudeAgentIntegration = 'claude-agent';
const _claudeAgent = openCodeClaudeAgentIntegration;

const _providers = <String, QuotaProvider>{
  'openai': QuotaProvider.chatGpt,
  _claudeAgent: QuotaProvider.anthropic,
  'github-copilot': QuotaProvider.githubCopilot,
  'openrouter': QuotaProvider.openRouter,
  'deepseek': QuotaProvider.deepSeek,
  'anthropic': QuotaProvider.anthropic,
  'opencode-go': QuotaProvider.openCodeGo,
  'opencode': QuotaProvider.openCodeZen,
  'google': QuotaProvider.gemini,
};

/// The stored login kind each service's usage endpoint takes.
const _readableMethods = <QuotaProvider, String>{
  QuotaProvider.chatGpt: 'oauth',
  QuotaProvider.githubCopilot: 'oauth',
  QuotaProvider.openRouter: 'key',
  QuotaProvider.deepSeek: 'key',
  QuotaProvider.anthropic: 'oauth',
  QuotaProvider.openCodeGo: 'key',
  QuotaProvider.openCodeZen: 'oauth',
  // An API key has no plan to tell of.
  QuotaProvider.gemini: 'oauth',
};

final _accountPattern = RegExp(r'^[A-Za-z0-9_-]{1,128}$');

/// Year 10000 in epoch milliseconds; later values are not instants.
const _maxEpochMilliseconds = 253402300800000;

String? _string(Object? value) => value is String ? value : null;

String? _account(Object? metadata) {
  if (metadata is! Map) return null;
  final account = metadata['accountID'];
  return account is String && _accountPattern.hasMatch(account)
      ? account
      : null;
}

String? _org(Object? metadata) {
  if (metadata is! Map) return null;
  final org = metadata['orgID'];
  return org is String && _accountPattern.hasMatch(org) ? org : null;
}

/// OpenCode stores OAuth expiry in epoch milliseconds; zero means none.
DateTime? _expires(Object? value) {
  if (value is! int || value <= 0 || value > _maxEpochMilliseconds) {
    return null;
  }
  return DateTime.fromMillisecondsSinceEpoch(value, isUtc: true);
}

final class _Candidate {
  _Candidate(this.provider, this.active, this.login, {this.onServer = false});
  final QuotaProvider provider;
  final bool active;
  final ProviderLogin? login;
  final bool onServer;
}
