import 'dart:async';
import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_net/codewalk_net.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:harness_opencode/harness_opencode.dart';

import '../../shared/quotas/provider_quota_source.dart';
import '../endpoints/connect_options.dart';
import '../endpoints/endpoint_transport.dart';
import '../endpoints/opencode_transport.dart';
import '../endpoints/ssh_harness.dart';
import '../sessions/antigravity/antigravity_entry.dart';
import '../sessions/claude/claude_entry.dart';
import '../sessions/codex/codex_entry.dart';
import '../sessions/omp/omp_entry.dart';
import 'provider_quota_readers.dart';

typedef QuotaTransportFactory =
    EndpointHttpTransport Function(Uri origin, EndpointHeaders headers);

bool _handsOutLogins(EndpointProfile profile) =>
    profile.harnessKind == null || profile.harnessKind == 'opencode';

/// Whether [profile]'s server tells of quotas: OpenCode (also the profiles
/// saved before a harness was chosen) by its provider logins, the
/// harnesses that run on the machine by themselves.
bool providerQuotaSupported(EndpointProfile profile) =>
    !(profile.isLocal && !isLocalHarnessAllowed(profile.harnessKind)) &&
    (_handsOutLogins(profile) ||
        (!kIsWeb &&
            runsOnHost(profile) &&
            switch (sshHarnessOf(profile.harnessKind)) {
              SshHarness.codex ||
              SshHarness.claude ||
              SshHarness.antigravity => true,
              SshHarness.omp || null => false,
            }));

/// Null for a server that tells nothing of them. The source of an OpenCode
/// server reads its stored logins through the credential route, then asks each
/// service from this device (ADR-066); OpenCode Go is first asked of the
/// server, which tells it for the OpenCode account it is signed in to (#681).
ProviderQuotaSource? createProviderQuotaSource(
  EndpointProfile profile,
  EndpointCredential credential,
) => profile.isLocal && !isLocalHarnessAllowed(profile.harnessKind)
    ? null
    : runsOnHost(profile)
    ? switch (sshHarnessOf(profile.harnessKind)) {
        SshHarness.claude => claudeQuotaSource(profile, credential),
        SshHarness.antigravity => antigravityQuotaSource(profile, credential),
        SshHarness.omp => ompQuotaSource(profile, credential),
        SshHarness.codex => codexQuotaSource(profile, credential),
        null => null,
      }
    : !_handsOutLogins(profile)
    ? null
    : OpenCodeProviderQuotaSource(
        createOpenCodeTransport(
          endpoint: profile.endpoint,
          secret: () => credential.secret,
        ),
      );

/// The model providers a report without a login speaks for: Anthropic's
/// also covers Claude Agent's models.
List<String> _modelProviders(QuotaProvider provider) => [
  ?openCodeQuotaIntegrations[provider],
  if (provider == QuotaProvider.anthropic) openCodeClaudeAgentIntegration,
];

final class OpenCodeProviderQuotaSource implements ProviderQuotaSource {
  OpenCodeProviderQuotaSource(
    this._server, {
    QuotaTransportFactory? providerTransport,
    DateTime Function()? now,
    this.browser = kIsWeb,
    this.requestDeadline = const Duration(seconds: 15),
    this.maxBodyBytes = 128 * 1024,
  }) : _providerTransport = providerTransport ?? _defaultTransport,
       _now = now ?? DateTime.now {
    _credentials = OpenCodeCredentialClient(_server);
    _limits = OpenCodeUsageLimitsClient(_server);
  }

  final EndpointHttpTransport _server;
  final QuotaTransportFactory _providerTransport;
  final DateTime Function() _now;
  final bool browser;
  final Duration requestDeadline;
  final int maxBodyBytes;
  late final OpenCodeCredentialClient _credentials;
  late final OpenCodeUsageLimitsClient _limits;
  bool _closed = false;

  /// Cancels the Claude usage runs still going when the source closes.
  final _closing = RequestCancellation();

  /// Those runs, which remove themselves from the server before the
  /// connection to it closes.
  final _shellRuns = <Future<void>>{};

  static EndpointHttpTransport _defaultTransport(
    Uri origin,
    EndpointHeaders headers,
  ) => createEndpointTransport(
    endpoint: origin,
    headers: headers,
    connectionTimeout: const Duration(seconds: 10),
    headerTimeout: const Duration(seconds: 10),
  );

  @override
  ProviderQuotaTask read(
    Set<QuotaProvider> enabled, {
    Future<bool?> Function(QuotaProvider provider)? stillEnabled,
  }) => _Task(this, enabled, stillEnabled);

  @override
  Future<ProviderDetection> detect() async {
    if (_closed) throw const ProviderQuotaCancelled();
    final ProviderDetection detection;
    try {
      detection = await _credentials.detect();
    } on OpenCodeSessionReadException {
      throw const ProviderQuotaCancelled();
    }
    if (!browser) return detection;
    // A service this browser cannot ask is not turned on by itself.
    return ProviderDetection(
      availability: detection.availability,
      connected: [
        for (final provider in detection.connected)
          if (providerQuotaDescriptors[provider]!.readableInBrowser) provider,
      ],
      undetermined: detection.undetermined,
    );
  }

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    _credentials.dispose();
    _limits.dispose();
    _closing.cancel();
    if (_shellRuns.isEmpty) {
      _server.close();
      return;
    }
    unawaited(
      // As long as a read and its removal can take: the switch does not
      // wait, only the old connection stays meanwhile.
      Future.wait(_shellRuns)
          .timeout(const Duration(seconds: 40), onTimeout: () => const [])
          .whenComplete(_server.close),
    );
  }

  Future<ProviderQuotaFetch> _fetch(
    Set<QuotaProvider> enabled,
    RequestCancellation cancellation,
    Future<bool?> Function(QuotaProvider provider)? stillEnabled,
    void Function(ProviderQuotaReport report) publish,
  ) async {
    if (_closed) throw const ProviderQuotaCancelled();
    final reports = <ProviderQuotaReport>[];
    final runnable = <QuotaProvider>{};
    final onServer = <QuotaProvider>{};
    for (final provider in enabled) {
      final descriptor = providerQuotaDescriptors[provider]!;
      // The Antigravity CLI has its own login: no stored one is needed.
      if (provider == QuotaProvider.gemini ||
          (browser &&
              !descriptor.browserReadable &&
              descriptor.serverReadable)) {
        onServer.add(provider);
      } else if (browser && !descriptor.browserReadable) {
        reports.add(
          ProviderQuotaReport(
            provider: provider,
            status: ProviderQuotaStatus.unavailableInBrowser,
            observedAt: _now(),
            modelProviderIds: _modelProviders(provider),
          ),
        );
      } else {
        runnable.add(provider);
      }
    }
    // Nothing to ask: the route that lists every secret is not called.
    if (runnable.isEmpty && onServer.isEmpty) {
      return ProviderQuotaFetch(
        availability: ProviderLoginAvailability.available,
        fetchedAt: _now(),
        reports: reports,
      );
    }
    // Started first: they need no secret, and wait for no list of them.
    final served = [
      for (final provider in onServer)
        _askOnServer(provider, cancellation, stillEnabled),
    ];
    // Never fails, so it may be left unawaited by a cancelled read.
    final go = runnable.contains(QuotaProvider.openCodeGo)
        ? _askAccountGo(cancellation, stillEnabled)
        : null;
    // Alone and told by the server, Go needs no login, so the route that lists
    // every secret is not called. Beside any other read nothing waits for it
    // (#660).
    final goAlone = go != null && runnable.length == 1 && served.isEmpty;
    if (goAlone) {
      // Known without the server: they wait for no slow Console.
      reports.forEach(publish);
      if (_settled(await go)) runnable.clear();
    }
    final ProviderLogins logins;
    try {
      logins = runnable.isEmpty
          ? ProviderLogins(availability: ProviderLoginAvailability.available)
          : await _credentials.read(runnable, cancellation: cancellation);
    } on OpenCodeSessionReadException {
      throw const ProviderQuotaCancelled();
    }
    if (cancellation.isCancelled) throw const ProviderQuotaCancelled();
    if (logins.availability != ProviderLoginAvailability.available) {
      reports.addAll((await Future.wait([...served, ?go])).nonNulls);
      if (cancellation.isCancelled) throw const ProviderQuotaCancelled();
      return ProviderQuotaFetch(
        availability: logins.availability,
        fetchedAt: _now(),
        reports: reports,
      );
    }
    // The server answers: from here each service is told as it is known, and
    // none waits for another.
    if (!goAlone) reports.forEach(publish);
    void tell(ProviderQuotaReport? report) {
      if (report == null) return;
      reports.add(report);
      if (!cancellation.isCancelled && !_closed) publish(report);
    }

    for (final MapEntry(key: provider, value: status)
        in logins.skipped.entries) {
      if (provider == QuotaProvider.openCodeGo) continue;
      tell(
        ProviderQuotaReport(
          provider: provider,
          status: status,
          observedAt: _now(),
          modelProviderIds: _modelProviders(provider),
        ),
      );
    }
    await Future.wait([
      for (final read in [
        ...served,
        if (go != null) _goOrKey(go, logins, cancellation, stillEnabled),
        for (final login in logins.logins)
          if (login.provider != QuotaProvider.openCodeGo)
            _ask(login, cancellation, stillEnabled),
        for (final provider in logins.onServer)
          _askOnServer(provider, cancellation, stillEnabled),
      ])
        read.then(tell),
    ]);
    // A source closed meanwhile is a cancelled read, not one missing a
    // service.
    if (cancellation.isCancelled || _closed) {
      throw const ProviderQuotaCancelled();
    }
    reports.sort((a, b) => a.provider.index - b.provider.index);
    return ProviderQuotaFetch(
      availability: ProviderLoginAvailability.available,
      fetchedAt: _now(),
      reports: reports,
    );
  }

  ProviderQuotaReport _goReport(
    ProviderQuotaStatus status, [
    List<ProviderQuotaWindow> windows = const [],
  ]) => ProviderQuotaReport(
    provider: QuotaProvider.openCodeGo,
    status: status,
    observedAt: _now(),
    windows: windows,
    modelProviderIds: _modelProviders(QuotaProvider.openCodeGo),
  );

  /// OpenCode Go as the server tells it for the account it is signed in to;
  /// null when the read was cancelled or the service turned off. Never throws.
  Future<ProviderQuotaReport?> _askAccountGo(
    RequestCancellation cancellation,
    Future<bool?> Function(QuotaProvider provider)? stillEnabled,
  ) async {
    try {
      if (stillEnabled != null) {
        final still = await stillEnabled(QuotaProvider.openCodeGo);
        if (still == null) {
          return _goReport(ProviderQuotaStatus.consentUnavailable);
        }
        if (!still) return null;
      }
      if (cancellation.isCancelled) return null;
      final told = await _limits.readGo(cancellation: cancellation);
      return _goReport(told.status, told.windows);
    } on OpenCodeSessionReadException {
      return null;
    } on Object {
      return _goReport(ProviderQuotaStatus.unknownAnswer);
    }
  }

  /// Whether what the server told of Go stands without a stored key.
  static bool _settled(ProviderQuotaReport? told) =>
      told == null ||
      told.status == ProviderQuotaStatus.ok ||
      told.status == ProviderQuotaStatus.consentUnavailable;

  /// The account's Go, which the server runs its models on; otherwise what a
  /// stored key tells. With neither, why the server could not tell it.
  Future<ProviderQuotaReport?> _goOrKey(
    Future<ProviderQuotaReport?> go,
    ProviderLogins logins,
    RequestCancellation cancellation,
    Future<bool?> Function(QuotaProvider provider)? stillEnabled,
  ) async {
    final told = await go;
    if (_settled(told)) return told;
    for (final login in logins.logins) {
      if (login.provider == QuotaProvider.openCodeGo) {
        return _ask(login, cancellation, stillEnabled);
      }
    }
    final skipped = logins.skipped[QuotaProvider.openCodeGo];
    return skipped == null || skipped == ProviderQuotaStatus.notConnected
        ? told
        : _goReport(skipped);
  }

  Future<ProviderQuotaReport?> _ask(
    ProviderLogin login,
    RequestCancellation cancellation,
    Future<bool?> Function(QuotaProvider provider)? stillEnabled,
  ) async {
    ProviderQuotaReport report(
      ProviderQuotaStatus status, {
      List<ProviderQuotaWindow> windows = const [],
      DateTime? retryAfter,
    }) => ProviderQuotaReport(
      provider: login.provider,
      status: status,
      observedAt: _now(),
      windows: windows,
      modelProviderIds: login.modelProviderIds,
      retryAfter: retryAfter,
    );

    final expires = login.expiresAt;
    if (expires != null &&
        !expires.isAfter(_now().add(const Duration(seconds: 30)))) {
      return report(ProviderQuotaStatus.loginExpired);
    }
    // A token a bearer header cannot carry is never sent.
    if (!isBearerToken(login.secret.reveal())) {
      return report(ProviderQuotaStatus.unsupportedLogin);
    }
    final reader = providerQuotaReaders[login.provider]!;
    var plan = reader.plan(login);
    var fromFallback = false;
    while (true) {
      // A read cancelled, or a service turned off (perhaps in another tab),
      // before this request starts sends no token and reports nothing. A
      // change during the connection itself is not seen.
      if (cancellation.isCancelled) return null;
      if (stillEnabled != null) {
        final still = await stillEnabled(login.provider);
        if (still == null) {
          return report(ProviderQuotaStatus.consentUnavailable);
        }
        if (!still || cancellation.isCancelled) return null;
      }
      final _Answer answer;
      try {
        answer = await _send(plan, login, cancellation);
      } on TransportException catch (error) {
        if (error.failure == TransportFailure.cancelled ||
            cancellation.isCancelled) {
          return report(ProviderQuotaStatus.network);
        }
        return report(switch (error.failure) {
          TransportFailure.bodyTooLarge ||
          TransportFailure.invalidResponse ||
          TransportFailure.unsupportedContentType =>
            ProviderQuotaStatus.unknownAnswer,
          TransportFailure.invalidRequest =>
            ProviderQuotaStatus.unsupportedLogin,
          _ when browser => ProviderQuotaStatus.failedInBrowser,
          _ => ProviderQuotaStatus.network,
        });
      } on TimeoutException {
        return report(
          browser
              ? ProviderQuotaStatus.failedInBrowser
              : ProviderQuotaStatus.network,
        );
      } on Object {
        // Whatever else goes wrong is this service's alone.
        return report(ProviderQuotaStatus.unknownAnswer);
      }
      final status = answer.status;
      final asksToWait = status == 429 || status == 503;
      if (status == 200) {
        try {
          final empty = reader.emptyStatus(
            answer.json,
            fromFallback: fromFallback,
          );
          if (empty != null) return report(empty);
          return report(
            ProviderQuotaStatus.ok,
            windows: reader.parse(answer.json, fromFallback: fromFallback),
          );
        } on Object {
          // Any answer the reader cannot take is this service's alone.
          return report(ProviderQuotaStatus.unknownAnswer);
        }
      }
      final next = fromFallback ? null : reader.fallback(status, login);
      if (next != null) {
        plan = next;
        fromFallback = true;
        continue;
      }
      final override = providerQuotaStatusOverrides[login.provider]?[status];
      if (override != null) return report(override);
      return report(switch (status) {
        // ChatGPT refuses a login whose usage only shows on its website.
        401 when _errorType(answer.json) == 'rejected_by_access_enforcement' =>
          ProviderQuotaStatus.unsupportedLogin,
        401 => ProviderQuotaStatus.loginExpired,
        403 => ProviderQuotaStatus.accessDenied,
        429 => ProviderQuotaStatus.rateLimited,
        >= 300 && < 400 ||
        404 ||
        405 ||
        410 => ProviderQuotaStatus.endpointChanged,
        >= 500 => ProviderQuotaStatus.providerError,
        _ => ProviderQuotaStatus.unknownAnswer,
      }, retryAfter: asksToWait ? _retryAfter(answer.retryAfter) : null);
    }
  }

  /// A login the server keeps (#616, #637, #566), or a service a browser
  /// cannot ask (#565): its own program on the server reports the usage
  /// through one fixed command, so no token leaves the server. A program that
  /// may hold another account than the connected one is named in the report.
  Future<ProviderQuotaReport?> _askOnServer(
    QuotaProvider provider,
    RequestCancellation cancellation,
    Future<bool?> Function(QuotaProvider provider)? stillEnabled,
  ) async {
    ProviderQuotaReport report(
      ProviderQuotaStatus status, {
      List<ProviderQuotaWindow> windows = const [],
    }) => ProviderQuotaReport(
      provider: provider,
      status: status,
      observedAt: _now(),
      windows: windows,
      // On a device only Claude Agent's login is read this way; the others
      // are asked with their own token.
      modelProviderIds: provider == QuotaProvider.anthropic && !browser
          ? const [openCodeClaudeAgentIntegration]
          : _modelProviders(provider),
      accountSource: switch (provider) {
        QuotaProvider.chatGpt => ProviderQuotaAccountSource.codexCli,
        QuotaProvider.gemini => ProviderQuotaAccountSource.antigravityCli,
        _ when browser => ProviderQuotaAccountSource.claudeCode,
        _ => ProviderQuotaAccountSource.connectedLogin,
      },
    );
    // Without the program, a browser is back to a service it cannot ask.
    ProviderQuotaReport missing() => report(
      browser
          ? ProviderQuotaStatus.unavailableInBrowser
          : ProviderQuotaStatus.unsupportedLogin,
    );

    if (cancellation.isCancelled) return null;
    if (stillEnabled != null) {
      final still = await stillEnabled(provider);
      if (still == null) return report(ProviderQuotaStatus.consentUnavailable);
      if (!still || cancellation.isCancelled) return null;
    }
    if (_closed) return null;
    final local = RequestCancellation();
    final parent = cancellation.onCancel.listen((_) => local.cancel());
    final closing = _closing.onCancel.listen((_) => local.cancel());
    final running = switch (provider) {
      QuotaProvider.chatGpt => OpenCodeCodexUsageClient(
        _server,
      ).run(cancellation: local),
      QuotaProvider.gemini => OpenCodeAntigravityUsageClient(
        _server,
      ).run(cancellation: local),
      _ => OpenCodeClaudeUsageClient(_server).run(cancellation: local),
    };
    final settled = running.then<void>((_) {}, onError: (Object _) {});
    _shellRuns.add(settled);
    ProviderQuotaReport? failure(OpenCodeFixedShellFailure failure) =>
        switch (failure) {
          OpenCodeFixedShellFailure.cancelled => null,
          OpenCodeFixedShellFailure.notOffered => missing(),
          OpenCodeFixedShellFailure.unauthorized => report(
            ProviderQuotaStatus.accessDenied,
          ),
          OpenCodeFixedShellFailure.timedOut ||
          OpenCodeFixedShellFailure.unreachable => report(
            ProviderQuotaStatus.network,
          ),
          OpenCodeFixedShellFailure.tooLarge => report(
            ProviderQuotaStatus.unknownAnswer,
          ),
          OpenCodeFixedShellFailure.failed => report(
            ProviderQuotaStatus.providerError,
          ),
        };
    try {
      final run = await running;
      // What a shell answers for a command it does not have.
      if (run.exit == 127) return missing();
      final read = switch (provider) {
        QuotaProvider.chatGpt => readCodexUsage(run.output, run.exit),
        QuotaProvider.gemini => readAntigravityUsage(run.output, run.exit),
        _ => readClaudeUsage(run.output, run.exit),
      };
      return report(read.status, windows: read.windows);
    } on OpenCodeFixedShellException catch (error) {
      return failure(error.failure);
    } on OpenCodeClaudeUsageException catch (error) {
      return failure(error.failure);
    } on Object {
      return report(ProviderQuotaStatus.unknownAnswer);
    } finally {
      _shellRuns.remove(settled);
      await parent.cancel();
      await closing.cancel();
    }
  }

  /// One bounded request; the token is a header of [QuotaRequestPlan.origin]
  /// only and lives no longer than this call.
  Future<_Answer> _send(
    QuotaRequestPlan plan,
    ProviderLogin login,
    RequestCancellation cancellation,
  ) async {
    final transport = _providerTransport(
      plan.origin,
      bearerEndpointHeaders(
        endpoint: plan.origin,
        token: () => login.secret.reveal(),
      ),
    );
    final local = RequestCancellation();
    final parent = cancellation.onCancel.listen((_) => local.cancel());
    TransportResponse? response;
    try {
      return await () async {
        response = await transport.send(
          TransportRequest(
            method: 'GET',
            path: plan.path,
            headers: plan.headers,
          ),
          cancellation: local,
        );
        final current = response!;
        // A refused login says why in a short body (#585).
        final readsBody =
            current.statusCode == 200 || current.statusCode == 401;
        if (!readsBody) {
          return _Answer(
            current.statusCode,
            null,
            current.header('retry-after'),
          );
        }
        Object? json;
        final refused = current.statusCode == 401;
        try {
          final read = current.readBytes(
            maxBytes: refused ? 16 * 1024 : maxBodyBytes,
            inactivityTimeout: requestDeadline,
          );
          // A refusal whose reason does not come in time stays a refusal.
          final bytes = refused
              ? await read.timeout(const Duration(seconds: 3))
              : await read;
          json = jsonDecode(utf8.decode(bytes));
        } on FormatException {
          json = null;
        } on TimeoutException {
          json = null;
        } on TransportException {
          if (!refused) rethrow;
          json = null;
        }
        return _Answer(current.statusCode, json, null);
      }().timeout(requestDeadline);
    } on TimeoutException {
      // A refusal whose headers came in time stays a refusal.
      if (response?.statusCode == 401) return _Answer(401, null, null);
      rethrow;
    } finally {
      local.cancel();
      try {
        response?.cancel();
      } on Object {
        // The answer is already read or abandoned.
      }
      await parent.cancel();
      transport.close();
    }
  }

  static String? _errorType(Object? json) => switch (json) {
    {'error': {'type': final String type}} => type,
    _ => null,
  };

  /// When a service that asked to wait may be asked again, a day at most.
  DateTime? _retryAfter(String? header) {
    final now = _now();
    final hint = RetryAfterHint.parse(header, now);
    return hint.deferred ? now.add(const Duration(days: 1)) : hint.at;
  }
}

final class _Answer {
  _Answer(this.status, this.json, this.retryAfter);
  final int status;
  final Object? json;
  final String? retryAfter;
}

final class _Task implements ProviderQuotaTask {
  _Task(
    OpenCodeProviderQuotaSource source,
    Set<QuotaProvider> enabled,
    Future<bool?> Function(QuotaProvider provider)? stillEnabled,
  ) {
    result = source
        ._fetch(Set.of(enabled), _cancellation, stillEnabled, (report) {
          if (!_reports.isClosed) _reports.add(report);
        })
        .then((fetch) {
          if (_cancellation.isCancelled) throw const ProviderQuotaCancelled();
          return fetch;
        })
        // Not awaited: without a listener, close() never completes.
        .whenComplete(() {
          unawaited(_reports.close());
        });
  }
  final _cancellation = RequestCancellation();
  final _reports = StreamController<ProviderQuotaReport>();
  @override
  Stream<ProviderQuotaReport> get reports => _reports.stream;
  @override
  late final Future<ProviderQuotaFetch> result;
  @override
  void cancel() => _cancellation.cancel();
}
