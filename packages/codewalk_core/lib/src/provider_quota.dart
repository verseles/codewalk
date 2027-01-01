/// Remaining quota of the AI services a user connected to a harness, read by
/// the app from a stored login (ADR-066). Harness-neutral: a harness adapter
/// supplies the logins, the app asks each service, and these types carry the
/// answer to the screens.
library;

/// A service whose remaining quota the app can read. The names shown are
/// those of the plans measured: "Codex" and "Claude Code" are also harnesses,
/// but nothing depends on the one that hands out the login.
enum QuotaProvider {
  chatGpt,
  githubCopilot,
  openRouter,
  deepSeek,
  anthropic,

  /// OpenCode Go: the subscription's rolling, weekly and monthly usage.
  openCodeGo,

  /// OpenCode Zen: the pay-as-you-go balance of the Console organization.
  openCodeZen,

  /// Google's Gemini models in an Antigravity plan.
  gemini,
}

/// What the app knows about a service before asking it.
final class ProviderQuotaDescriptor {
  const ProviderQuotaDescriptor({
    required this.provider,
    required this.brandName,
    required this.official,
    required this.browserReadable,
    this.serverReadable = false,
    this.hasPercentWindows = true,
  });

  final QuotaProvider provider;

  /// The service's own name, shown untranslated.
  final String brandName;

  /// Whether the usage endpoint is documented by the service.
  final bool official;

  /// Whether the endpoint answers a page of another site (CORS preflight
  /// checked from https://codewalk.verseles.com on 2026-11-29 and, for the
  /// OpenCode services, on 2026-12-01).
  final bool browserReadable;

  /// Whether the service's own program, where the harness's machine has it,
  /// can tell the usage there, with no token leaving that machine. It is how
  /// a browser reads a service that does not answer it (#565).
  final bool serverReadable;

  /// Whether the service can report percentage allowance windows (balance-only
  /// services offer no toolbar quota ring, #764).
  final bool hasPercentWindows;

  bool get readableInBrowser => browserReadable || serverReadable;
}

const providerQuotaDescriptors = <QuotaProvider, ProviderQuotaDescriptor>{
  QuotaProvider.chatGpt: ProviderQuotaDescriptor(
    provider: QuotaProvider.chatGpt,
    brandName: 'Codex',
    official: false,
    browserReadable: false,
    serverReadable: true,
  ),
  QuotaProvider.githubCopilot: ProviderQuotaDescriptor(
    provider: QuotaProvider.githubCopilot,
    brandName: 'GitHub Copilot',
    official: false,
    browserReadable: true,
  ),
  QuotaProvider.openRouter: ProviderQuotaDescriptor(
    provider: QuotaProvider.openRouter,
    brandName: 'OpenRouter',
    official: true,
    browserReadable: true,
  ),
  QuotaProvider.deepSeek: ProviderQuotaDescriptor(
    provider: QuotaProvider.deepSeek,
    brandName: 'DeepSeek',
    official: true,
    browserReadable: true,
    hasPercentWindows: false,
  ),
  QuotaProvider.anthropic: ProviderQuotaDescriptor(
    provider: QuotaProvider.anthropic,
    brandName: 'Claude Code',
    official: false,
    browserReadable: false,
    serverReadable: true,
  ),
  QuotaProvider.openCodeGo: ProviderQuotaDescriptor(
    provider: QuotaProvider.openCodeGo,
    brandName: 'OpenCode Go',
    official: true,
    browserReadable: true,
  ),
  QuotaProvider.openCodeZen: ProviderQuotaDescriptor(
    provider: QuotaProvider.openCodeZen,
    brandName: 'OpenCode Zen',
    official: false,
    browserReadable: false,
    hasPercentWindows: false,
  ),
  QuotaProvider.gemini: ProviderQuotaDescriptor(
    provider: QuotaProvider.gemini,
    brandName: 'Gemini',
    official: true,
    browserReadable: false,
    serverReadable: true,
  ),
};

/// One service's answer; every state but [ok] carries no number.
enum ProviderQuotaStatus {
  ok,

  /// The server holds no active login for the service.
  notConnected,

  /// The login is of a kind the service's usage endpoint does not take.
  unsupportedLogin,

  /// More than one active login; the app never picks one blindly.
  ambiguousLogin,

  /// The login expired or the service refused it.
  loginExpired,
  accessDenied,

  /// The endpoint moved, redirected or is gone.
  endpointChanged,

  /// The answer did not have the expected shape.
  unknownAnswer,
  rateLimited,
  providerError,
  network,

  /// The service does not answer pages of another site; nothing was sent.
  unavailableInBrowser,

  /// A browser request failed; the browser hides why.
  failedInBrowser,

  /// The user's stored choice for the service could not be read, so it was
  /// not asked.
  consentUnavailable,
}

enum QuotaWindowKind {
  /// A rolling window of [ProviderQuotaWindow.length].
  rolling,
  weekly,

  /// A monthly allowance, such as premium requests.
  monthly,

  /// Money or credits left, without a window.
  balance,
}

/// One limit of a service. [usedPercent] may pass 100; amounts keep their
/// unit and are never converted.
final class ProviderQuotaWindow {
  ProviderQuotaWindow({
    required this.kind,
    this.length,
    this.scope,
    this.usedPercent,
    this.resetsAt,
    this.remaining,
    this.limit,
    this.currency,
    this.unlimited = false,
    this.ownService = true,
  }) {
    _nonNegative(usedPercent, 'usedPercent');
    _nonNegative(remaining, 'remaining');
    _nonNegative(limit, 'limit');
    if (length != null && length! <= Duration.zero) {
      throw ArgumentError.value(length, 'length', 'Must be positive');
    }
    if (scope != null && scope!.isEmpty) {
      throw ArgumentError.value(scope, 'scope', 'Must not be empty');
    }
    if (currency != null && currency!.isEmpty) {
      throw ArgumentError.value(currency, 'currency', 'Must not be empty');
    }
  }

  final QuotaWindowKind kind;
  final Duration? length;

  /// What the limit covers beyond the service (a model family or a request
  /// kind), as the service names it.
  final String? scope;
  final num? usedPercent;
  final DateTime? resetsAt;
  final num? remaining;
  final num? limit;

  /// ISO 4217 code of [remaining] and [limit]; null for credits or counts.
  final String? currency;
  final bool unlimited;

  /// Whether this window belongs to the service itself rather than a shared
  /// third-party group (such as Antigravity's Claude/GPT bucket). Readers
  /// classify groups; widgets read only this flag (#764).
  final bool ownService;
}

/// Picks the most-used percentage window from [windows] (#764).
///
/// Unlimited and percent-less windows are skipped. With [ownServiceOnly],
/// shared third-party groups are excluded. Past-reset windows stay eligible
/// so an unconfirmed reset never hides a higher reported limit behind a lower
/// window; the UI marks a past-reset winner stale until refreshed.
///
/// Ties break by: known `resetsAt` over null, later `resetsAt`, longer
/// `length`, then first in iteration order.
ProviderQuotaWindow? selectTightestQuotaWindow(
  Iterable<ProviderQuotaWindow> windows, {
  bool ownServiceOnly = true,
}) {
  ProviderQuotaWindow? best;
  for (final candidate in windows) {
    final used = candidate.usedPercent;
    if (used == null || !used.isFinite || candidate.unlimited) continue;
    if (ownServiceOnly && !candidate.ownService) continue;
    if (best == null || _outranksQuotaWindow(candidate, best)) {
      best = candidate;
    }
  }
  return best;
}

/// What an arc of a quota ring stands for (#781).
enum QuotaRingSlot { short, weekly, monthly }

/// The windows that one ring shows at once: the most used of each slot, as
/// [selectTightestQuotaWindow] picks it, from the shortest to the longest.
///
/// A spending cap or a balance with a percentage shares the monthly slot. A
/// rolling window of unknown length shows only without one of known length.
Map<QuotaRingSlot, ProviderQuotaWindow> selectQuotaRingWindows(
  Iterable<ProviderQuotaWindow> windows, {
  bool ownServiceOnly = true,
}) {
  ProviderQuotaWindow? tightest(bool Function(ProviderQuotaWindow) test) =>
      selectTightestQuotaWindow(
        windows.where(test),
        ownServiceOnly: ownServiceOnly,
      );
  return {
    for (final slot in QuotaRingSlot.values)
      slot:
          ?tightest(
            (window) =>
                _quotaRingSlot(window) == slot && !_lengthUnknown(window),
          ) ??
          (slot == QuotaRingSlot.short ? tightest(_lengthUnknown) : null),
  };
}

bool _lengthUnknown(ProviderQuotaWindow window) =>
    window.kind == QuotaWindowKind.rolling && window.length == null;

QuotaRingSlot _quotaRingSlot(ProviderQuotaWindow window) =>
    switch (window.kind) {
      QuotaWindowKind.weekly => QuotaRingSlot.weekly,
      QuotaWindowKind.monthly ||
      QuotaWindowKind.balance => QuotaRingSlot.monthly,
      // Some services tell only how long the window is.
      QuotaWindowKind.rolling => switch (window.length?.inDays ?? 0) {
        >= 28 => QuotaRingSlot.monthly,
        >= 7 => QuotaRingSlot.weekly,
        _ => QuotaRingSlot.short,
      },
    };

bool _outranksQuotaWindow(
  ProviderQuotaWindow candidate,
  ProviderQuotaWindow best,
) {
  final usedCmp = candidate.usedPercent!.compareTo(best.usedPercent!);
  if (usedCmp != 0) return usedCmp > 0;
  final (cReset, bReset) = (candidate.resetsAt, best.resetsAt);
  if (cReset != null && bReset == null) return true;
  if (cReset == null && bReset != null) return false;
  if (cReset != null && bReset != null) {
    final resetCmp = cReset.compareTo(bReset);
    if (resetCmp != 0) return resetCmp > 0;
  }
  final (cLen, bLen) = (candidate.length, best.length);
  if (cLen != null && bLen == null) return true;
  if (cLen == null && bLen != null) return false;
  if (cLen != null && bLen != null) {
    final lenCmp = cLen.compareTo(bLen);
    if (lenCmp != 0) return lenCmp > 0;
  }
  return false;
}

/// Which login produced a quota report. The numbers of one source never stand
/// in for another's; the model picker names a secondary source.
enum ProviderQuotaAccountSource {
  connectedLogin(null),
  codexCli('Codex CLI'),
  claudeCode('Claude Code'),
  antigravityCli('Antigravity CLI');

  const ProviderQuotaAccountSource(this.programName);

  /// The program that told the reading, shown untranslated.
  final String? programName;
}

final class ProviderQuotaReport {
  ProviderQuotaReport({
    required this.provider,
    required this.status,
    required this.observedAt,
    Iterable<ProviderQuotaWindow> windows = const [],
    Iterable<String> modelProviderIds = const [],
    this.accountSource = ProviderQuotaAccountSource.connectedLogin,
    this.retryAfter,
  }) : windows = status == ProviderQuotaStatus.ok
           ? List.unmodifiable(windows)
           : const [],
       modelProviderIds = Set.unmodifiable(modelProviderIds);

  final QuotaProvider provider;
  final ProviderQuotaStatus status;
  final DateTime observedAt;
  final List<ProviderQuotaWindow> windows;

  /// The model providers of the harness's catalog this service backs, so a
  /// model picker can place the service's quota by its provider group.
  final Set<String> modelProviderIds;

  /// The account that produced the reading, when it is not the connected one.
  final ProviderQuotaAccountSource accountSource;

  /// When a service that asked to wait, at its limit or failing, may be asked
  /// again.
  final DateTime? retryAfter;
}

/// A provider secret that never shows itself in text.
final class ProviderSecret {
  ProviderSecret(this._value) {
    if (_value.isEmpty) throw ArgumentError('Empty provider secret.');
  }
  final String _value;

  String reveal() => _value;

  @override
  String toString() => 'ProviderSecret(redacted)';
}

/// A stored login of one service, for one read.
final class ProviderLogin {
  ProviderLogin({
    required this.provider,
    required this.secret,
    Iterable<String> modelProviderIds = const [],
    this.accountId,
    this.expiresAt,
  }) : modelProviderIds = Set.unmodifiable(modelProviderIds);

  final QuotaProvider provider;
  final ProviderSecret secret;
  final Set<String> modelProviderIds;
  final String? accountId;
  final DateTime? expiresAt;

  @override
  String toString() => 'ProviderLogin(${provider.name}, redacted)';
}

/// Whether the harness handed out its stored logins.
enum ProviderLoginAvailability {
  available,

  /// The harness does not offer its logins (an older server, another harness).
  notOffered,

  /// The server refused this app's credentials.
  unauthorized,
  unreachable,
  invalidAnswer,
}

/// The services a harness holds an active login for, read without any
/// secret, so the app can turn them on before asking for a token.
final class ProviderDetection {
  ProviderDetection({
    required this.availability,
    Iterable<QuotaProvider> connected = const [],
    Iterable<QuotaProvider> undetermined = const [],
  }) : connected = Set.unmodifiable(connected),
       undetermined = Set.unmodifiable(undetermined);

  final ProviderLoginAvailability availability;

  /// Empty unless [availability] is available.
  final Set<QuotaProvider> connected;

  /// The services whose own check could not tell, so whether they are
  /// connected is as it was before: such a check never revokes. None of them
  /// is in [connected].
  final Set<QuotaProvider> undetermined;
}

/// The logins of the asked services, and why the others have none.
final class ProviderLogins {
  ProviderLogins({
    required this.availability,
    Iterable<ProviderLogin> logins = const [],
    Map<QuotaProvider, ProviderQuotaStatus> skipped = const {},
    Iterable<QuotaProvider> onServer = const [],
  }) : logins = List.unmodifiable(logins),
       skipped = Map.unmodifiable(skipped),
       onServer = Set.unmodifiable(onServer);

  final ProviderLoginAvailability availability;
  final List<ProviderLogin> logins;
  final Map<QuotaProvider, ProviderQuotaStatus> skipped;

  /// Services whose login stays on the server, with no token to hand out:
  /// the harness asks their usage there itself (#616), or they stay
  /// unsupported where it cannot.
  final Set<QuotaProvider> onServer;
}

/// One read of the enabled services of a server.
final class ProviderQuotaFetch {
  ProviderQuotaFetch({
    required this.availability,
    required this.fetchedAt,
    Iterable<ProviderQuotaReport> reports = const [],
  }) : reports = List.unmodifiable(reports);

  final ProviderLoginAvailability availability;
  final DateTime fetchedAt;
  final List<ProviderQuotaReport> reports;
}

void _nonNegative(num? value, String field) {
  if (value != null && (!value.isFinite || value < 0)) {
    throw ArgumentError.value(value, field, 'Must be finite and nonnegative');
  }
}
