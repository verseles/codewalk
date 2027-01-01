import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';

/// One request to a service's usage endpoint. The login travels only as the
/// bearer token of [origin]; [headers] hold no secret.
final class QuotaRequestPlan {
  const QuotaRequestPlan({
    required this.origin,
    required this.path,
    this.headers = const {},
  });

  final Uri origin;
  final String path;
  final Map<String, String> headers;
}

/// How one service is asked and how its answer becomes windows. Pure: the
/// executor owns transports, limits and status codes.
abstract interface class ProviderQuotaReader {
  QuotaProvider get provider;

  QuotaRequestPlan plan(ProviderLogin login);

  /// A second request after [status], or null. OpenRouter answers 403 to a
  /// key that may not read the account and still tells that key's budget.
  QuotaRequestPlan? fallback(int status, ProviderLogin login);

  /// The windows of a 200 answer; throws [FormatException] for any other
  /// shape. [fromFallback] tells which request answered.
  List<ProviderQuotaWindow> parse(Object? json, {bool fromFallback = false});

  /// The state of a 200 answer that holds no usable number, or null.
  ProviderQuotaStatus? emptyStatus(Object? json, {bool fromFallback = false});
}

final providerQuotaReaders = <QuotaProvider, ProviderQuotaReader>{
  QuotaProvider.chatGpt: const _ChatGptReader(),
  QuotaProvider.githubCopilot: const _CopilotReader(),
  QuotaProvider.openRouter: const _OpenRouterReader(),
  QuotaProvider.deepSeek: const _DeepSeekReader(),
  QuotaProvider.anthropic: const _AnthropicReader(),
  QuotaProvider.openCodeGo: const _OpenCodeGoReader(),
  QuotaProvider.openCodeZen: const _OpenCodeZenReader(),
};

/// HTTP answers that mean something else for one service than for the rest.
const providerQuotaStatusOverrides =
    <QuotaProvider, Map<int, ProviderQuotaStatus>>{
      // The Console refuses a login that cannot read the organization's
      // billing, such as an API key's.
      QuotaProvider.openCodeZen: {403: ProviderQuotaStatus.unsupportedLogin},
    };

const _week = Duration(days: 7);

/// ChatGPT's Codex usage (unofficial): a short and a weekly window, and an
/// optional credit balance.
final class _ChatGptReader implements ProviderQuotaReader {
  const _ChatGptReader();
  @override
  QuotaProvider get provider => QuotaProvider.chatGpt;
  @override
  QuotaRequestPlan plan(ProviderLogin login) => QuotaRequestPlan(
    origin: Uri.parse('https://chatgpt.com/'),
    path: 'backend-api/wham/usage',
    headers: {
      'Accept': 'application/json',
      'ChatGPT-Account-Id': ?login.accountId,
    },
  );
  @override
  QuotaRequestPlan? fallback(int status, ProviderLogin login) => null;

  /// Each part of the answer stands alone (#585): a window or block it
  /// cannot read is left out and the rest still shows; only an answer with
  /// nothing readable is unknown.
  @override
  List<ProviderQuotaWindow> parse(Object? json, {bool fromFallback = false}) {
    final body = _map(json);
    final limits = body['rate_limit'];
    final windows = <ProviderQuotaWindow>[];
    // A part that is there but cannot be read: with nothing else to show, the
    // answer is unknown, not "no limits".
    var unread = false;
    if (limits is Map) {
      for (final key in const ['primary_window', 'secondary_window']) {
        final window = limits[key];
        if (window == null) continue;
        if (window is! Map) {
          unread = true;
          continue;
        }
        final used = _percent(window['used_percent']);
        final seconds = _count(window['limit_window_seconds']);
        // A length past a year is not a window this app can show.
        if (used == null ||
            seconds == null ||
            seconds < 1 ||
            seconds > 366 * 24 * 3600) {
          unread = true;
          continue;
        }
        final length = Duration(seconds: seconds.toInt());
        windows.add(
          ProviderQuotaWindow(
            kind: length == _week
                ? QuotaWindowKind.weekly
                : QuotaWindowKind.rolling,
            length: length == _week ? null : length,
            usedPercent: used,
            resetsAt: _epochSeconds(window['reset_at']),
          ),
        );
      }
    }
    // A spending cap the workspace set for this member.
    final spend = body['spend_control'];
    if (spend is Map && spend['individual_limit'] is Map) {
      final cap = spend['individual_limit'] as Map;
      final used = _decimal(cap['used']);
      final limit = _decimal(cap['limit']);
      final percent =
          _percent(cap['used_percent']) ??
          (used != null && limit != null && limit > 0
              ? _percent(used / limit * 100)
              : null);
      final unit = cap['unit'];
      if (percent == null) unread = true;
      if (percent != null) {
        windows.add(
          ProviderQuotaWindow(
            kind: QuotaWindowKind.balance,
            scope: 'spend',
            usedPercent: percent,
            remaining: used != null && limit != null
                ? (limit - used).clamp(0, limit)
                : null,
            limit: used != null ? limit : null,
            // An ISO currency code; any other unit shows no symbol.
            currency: unit is String && RegExp(r'^[A-Za-z]{3}$').hasMatch(unit)
                ? unit.toUpperCase()
                : null,
          ),
        );
      }
    }
    final credits = body['credits'];
    if (credits is Map) {
      if (credits['unlimited'] == true) {
        windows.add(
          ProviderQuotaWindow(
            kind: QuotaWindowKind.balance,
            scope: 'credits',
            unlimited: true,
          ),
        );
      } else if (_decimal(credits['balance']) case final balance?
          when balance > 0) {
        windows.add(
          ProviderQuotaWindow(
            kind: QuotaWindowKind.balance,
            scope: 'credits',
            remaining: balance,
          ),
        );
      }
    }
    // A well-formed answer with nothing to show yet is No limits; only an
    // answer with none of its parts is unknown.
    if (windows.isEmpty &&
        (unread || (limits is! Map && spend is! Map && credits is! Map))) {
      throw const FormatException('usage');
    }
    return windows;
  }

  @override
  ProviderQuotaStatus? emptyStatus(Object? json, {bool fromFallback = false}) =>
      null;
}

/// GitHub Copilot's own account endpoint (unofficial): monthly allowances
/// per kind of request.
final class _CopilotReader implements ProviderQuotaReader {
  const _CopilotReader();
  @override
  QuotaProvider get provider => QuotaProvider.githubCopilot;
  @override
  QuotaRequestPlan plan(ProviderLogin login) => QuotaRequestPlan(
    origin: Uri.parse('https://api.github.com/'),
    path: 'copilot_internal/user',
    headers: const {
      'Accept': 'application/json',
      'X-GitHub-Api-Version': '2025-04-01',
    },
  );
  @override
  QuotaRequestPlan? fallback(int status, ProviderLogin login) => null;
  @override
  List<ProviderQuotaWindow> parse(Object? json, {bool fromFallback = false}) {
    final body = _map(json);
    final snapshots = body['quota_snapshots'];
    if (snapshots is! Map) throw const FormatException('quota_snapshots');
    final reset =
        _instant(body['quota_reset_date_utc']) ??
        _date(body['quota_reset_date']);
    final windows = <ProviderQuotaWindow>[];
    for (final scope in const ['premium_interactions', 'chat', 'completions']) {
      final snapshot = snapshots[scope];
      if (snapshot == null) continue;
      if (snapshot is! Map) throw const FormatException('snapshot');
      final label = scope == 'premium_interactions' ? 'premium' : scope;
      final resetsAt = _instant(snapshot['quota_reset_at']) ?? reset;
      if (snapshot['unlimited'] == true) {
        windows.add(
          ProviderQuotaWindow(
            kind: QuotaWindowKind.monthly,
            scope: label,
            unlimited: true,
            resetsAt: resetsAt,
          ),
        );
        continue;
      }
      final entitlement = _count(snapshot['entitlement']);
      // A placeholder without an allowance tells nothing.
      if (entitlement == null || entitlement <= 0) continue;
      final remaining = _count(snapshot['remaining']);
      final percentLeft = _percent(snapshot['percent_remaining']);
      final used = percentLeft != null
          ? (100 - percentLeft).clamp(0, double.infinity)
          : remaining != null
          ? ((1 - remaining / entitlement) * 100).clamp(0, double.infinity)
          : null;
      windows.add(
        ProviderQuotaWindow(
          kind: QuotaWindowKind.monthly,
          scope: label,
          usedPercent: used,
          remaining: remaining == null || remaining < 0 ? null : remaining,
          limit: entitlement,
          resetsAt: resetsAt,
        ),
      );
    }
    return windows;
  }

  @override
  ProviderQuotaStatus? emptyStatus(Object? json, {bool fromFallback = false}) =>
      null;
}

/// OpenRouter (official): the account's credits, or the stored key's own
/// budget when the key may not read the account.
final class _OpenRouterReader implements ProviderQuotaReader {
  const _OpenRouterReader();
  static final _origin = Uri.parse('https://openrouter.ai/');
  @override
  QuotaProvider get provider => QuotaProvider.openRouter;
  @override
  QuotaRequestPlan plan(ProviderLogin login) => QuotaRequestPlan(
    origin: _origin,
    path: 'api/v1/credits',
    headers: const {'Accept': 'application/json'},
  );
  @override
  QuotaRequestPlan? fallback(int status, ProviderLogin login) => status == 403
      ? QuotaRequestPlan(
          origin: _origin,
          path: 'api/v1/key',
          headers: const {'Accept': 'application/json'},
        )
      : null;
  @override
  List<ProviderQuotaWindow> parse(Object? json, {bool fromFallback = false}) {
    final data = _map(_map(json)['data']);
    if (fromFallback) {
      if (data['limit'] == null) return const [];
      final limit = _count(data['limit']);
      // A key past its budget reports a negative remainder.
      final remainder = data['limit_remaining'];
      final left = remainder is num && remainder.isFinite ? remainder : null;
      if (limit == null || left == null) throw const FormatException('limit');
      return [
        ProviderQuotaWindow(
          kind: QuotaWindowKind.balance,
          scope: 'key',
          remaining: left < 0 ? 0 : left,
          limit: limit,
          currency: 'USD',
          usedPercent: limit > 0
              ? ((limit - left) / limit * 100).clamp(0, double.infinity)
              : null,
        ),
      ];
    }
    final credits = _count(data['total_credits']);
    final usage = _count(data['total_usage']);
    if (credits == null || usage == null) {
      throw const FormatException('credits');
    }
    final left = credits - usage;
    return [
      ProviderQuotaWindow(
        kind: QuotaWindowKind.balance,
        remaining: left < 0 ? 0 : left,
        limit: credits,
        currency: 'USD',
        usedPercent: credits > 0 ? usage / credits * 100 : null,
      ),
    ];
  }

  /// A key without a budget of its own cannot tell the account's credits.
  @override
  ProviderQuotaStatus? emptyStatus(Object? json, {bool fromFallback = false}) =>
      fromFallback && _map(_map(json)['data'])['limit'] == null
      ? ProviderQuotaStatus.accessDenied
      : null;
}

/// DeepSeek (official): the balance in each currency the account holds.
final class _DeepSeekReader implements ProviderQuotaReader {
  const _DeepSeekReader();
  @override
  QuotaProvider get provider => QuotaProvider.deepSeek;
  @override
  QuotaRequestPlan plan(ProviderLogin login) => QuotaRequestPlan(
    origin: Uri.parse('https://api.deepseek.com/'),
    path: 'user/balance',
    headers: const {'Accept': 'application/json'},
  );
  @override
  QuotaRequestPlan? fallback(int status, ProviderLogin login) => null;
  @override
  List<ProviderQuotaWindow> parse(Object? json, {bool fromFallback = false}) {
    final infos = _map(json)['balance_infos'];
    if (infos is! List) throw const FormatException('balance_infos');
    final windows = <ProviderQuotaWindow>[];
    for (final info in infos) {
      if (info is! Map) throw const FormatException('balance');
      final currency = info['currency'];
      final total = _decimal(info['total_balance']);
      if (currency is! String ||
          !RegExp(r'^[A-Z]{3}$').hasMatch(currency) ||
          total == null) {
        throw const FormatException('balance fields');
      }
      windows.add(
        ProviderQuotaWindow(
          kind: QuotaWindowKind.balance,
          remaining: total,
          currency: currency,
        ),
      );
    }
    windows.sort(
      (a, b) => (a.currency == 'USD' ? 0 : 1) - (b.currency == 'USD' ? 0 : 1),
    );
    return windows;
  }

  @override
  ProviderQuotaStatus? emptyStatus(Object? json, {bool fromFallback = false}) =>
      null;
}

/// Anthropic's subscription usage (unofficial): a five-hour
/// window and weekly windows, overall and per model family.
final class _AnthropicReader implements ProviderQuotaReader {
  const _AnthropicReader();
  @override
  QuotaProvider get provider => QuotaProvider.anthropic;
  @override
  QuotaRequestPlan plan(ProviderLogin login) => QuotaRequestPlan(
    origin: Uri.parse('https://api.anthropic.com/'),
    path: 'api/oauth/usage',
    headers: const {
      'Accept': 'application/json',
      'anthropic-beta': 'oauth-2025-04-20',
    },
  );
  @override
  QuotaRequestPlan? fallback(int status, ProviderLogin login) => null;
  @override
  List<ProviderQuotaWindow> parse(Object? json, {bool fromFallback = false}) {
    final body = _map(json);
    if (!const [
      'five_hour',
      'seven_day',
      'seven_day_opus',
      'seven_day_sonnet',
    ].any((key) => body[key] != null)) {
      throw const FormatException('usage');
    }
    final windows = <ProviderQuotaWindow>[];
    for (final (key, kind, length, scope) in const [
      ('five_hour', QuotaWindowKind.rolling, Duration(hours: 5), null),
      ('seven_day', QuotaWindowKind.weekly, null, null),
      ('seven_day_opus', QuotaWindowKind.weekly, null, 'Opus'),
      ('seven_day_sonnet', QuotaWindowKind.weekly, null, 'Sonnet'),
    ]) {
      final window = body[key];
      // A window without a reading is left out; the others still show.
      if (window is! Map) continue;
      final used = _percent(window['utilization']);
      if (used == null) continue;
      windows.add(
        ProviderQuotaWindow(
          kind: kind,
          length: length,
          scope: scope,
          usedPercent: used,
          resetsAt: _instant(window['resets_at']),
        ),
      );
    }
    if (windows.isEmpty) throw const FormatException('usage');
    return windows;
  }

  @override
  ProviderQuotaStatus? emptyStatus(Object? json, {bool fromFallback = false}) =>
      null;
}

/// OpenCode Go's documented usage route: a five-hour, a weekly and a
/// monthly window, each with the share used and when it resets.
final class _OpenCodeGoReader implements ProviderQuotaReader {
  const _OpenCodeGoReader();
  @override
  QuotaProvider get provider => QuotaProvider.openCodeGo;
  @override
  QuotaRequestPlan plan(ProviderLogin login) => QuotaRequestPlan(
    origin: Uri.parse('https://opencode.ai/'),
    path: 'inference/go/v1/usage',
    headers: const {'Accept': 'application/json'},
  );
  @override
  QuotaRequestPlan? fallback(int status, ProviderLogin login) => null;
  @override
  List<ProviderQuotaWindow> parse(Object? json, {bool fromFallback = false}) {
    final usage = _map(_map(json)['usage']);
    // A window the answer lacks or garbles is left out; the others still
    // show. An answer with none of them is not a usage answer.
    final windows = [
      for (final (key, kind, length) in const [
        ('rolling', QuotaWindowKind.rolling, Duration(hours: 5)),
        ('weekly', QuotaWindowKind.weekly, null),
        ('monthly', QuotaWindowKind.monthly, null),
      ])
        ?_goWindow(usage[key], kind, length),
    ];
    if (windows.isEmpty) throw const FormatException('go usage');
    return windows;
  }

  static ProviderQuotaWindow? _goWindow(
    Object? value,
    QuotaWindowKind kind,
    Duration? length,
  ) {
    if (value is! Map) return null;
    final status = value['status'];
    final used = _percent(value['percent']);
    // A limited window still tells how much of it was used.
    if ((status != 'ok' && status != 'rate-limited') || used == null) {
      return null;
    }
    return ProviderQuotaWindow(
      kind: kind,
      length: length,
      usedPercent: used,
      resetsAt: _instant(value['resetsAt']),
    );
  }

  @override
  ProviderQuotaStatus? emptyStatus(Object? json, {bool fromFallback = false}) =>
      null;
}

/// OpenCode Zen's balance, from the Console's own billing route
/// (unofficial): what the organization has left, in US dollars.
final class _OpenCodeZenReader implements ProviderQuotaReader {
  const _OpenCodeZenReader();
  @override
  QuotaProvider get provider => QuotaProvider.openCodeZen;
  @override
  QuotaRequestPlan plan(ProviderLogin login) => QuotaRequestPlan(
    origin: Uri.parse('https://opencode.ai/'),
    path: 'console/api/billing/status',
    headers: {'Accept': 'application/json', 'x-org-id': ?login.accountId},
  );
  @override
  QuotaRequestPlan? fallback(int status, ProviderLogin login) => null;
  @override
  List<ProviderQuotaWindow> parse(Object? json, {bool fromFallback = false}) {
    final body = _map(json);
    final balance = _microCents(body['balanceMicroCents']);
    final available = _microCents(body['availableMicroCents']);
    final remaining = available ?? balance;
    if (remaining == null) throw const FormatException('billing');
    return [
      ProviderQuotaWindow(
        kind: QuotaWindowKind.balance,
        remaining: remaining,
        limit: available != null && balance != null && balance >= available
            ? balance
            : null,
        currency: 'USD',
      ),
    ];
  }

  /// Microcents are whole numbers; a dollar is 10^8 of them.
  static num? _microCents(Object? value) {
    if (value == null) return null;
    if (value is! num || !value.isFinite || value < 0 || value % 1 != 0) {
      throw const FormatException('microcents');
    }
    return value / 100000000;
  }

  @override
  ProviderQuotaStatus? emptyStatus(Object? json, {bool fromFallback = false}) =>
      null;
}

/// What Claude Code answered for its plan's limits on the server (#616,
/// #779): its windows, or the state to show when it gave none. [output] is
/// the command's stream-json lines; only the answer to the request is read.
({ProviderQuotaStatus status, List<ProviderQuotaWindow> windows})
readClaudeUsage(String output, int? exit) {
  const none = <ProviderQuotaWindow>[];
  Map<Object?, Object?>? answer;
  for (final line in const LineSplitter().convert(output)) {
    final text = line.trim();
    if (!text.startsWith('{')) continue;
    final Object? json;
    try {
      json = jsonDecode(text);
    } on FormatException {
      continue;
    }
    if (json case {
      'type': 'control_response',
      'response': {
        'subtype': 'success',
        'request_id': 'codewalk',
        'response': final Map usage,
      },
    }) {
      answer = usage;
    }
  }
  if (answer == null) {
    return (
      status: switch (exit) {
        // What a shell answers for a command it does not have.
        127 => ProviderQuotaStatus.unsupportedLogin,
        // One too old to know the request refuses it and ends well.
        0 || null => ProviderQuotaStatus.unknownAnswer,
        _ => ProviderQuotaStatus.providerError,
      },
      windows: none,
    );
  }
  // Signed out, or a login without plan limits, such as an API key's.
  if (answer['rate_limits_available'] == false) {
    return (status: ProviderQuotaStatus.unsupportedLogin, windows: none);
  }
  // A plan whose limits Claude Code could not get now: offline, refused, or
  // slow to answer. It never says which.
  if (answer case {'rate_limits_available': true, 'rate_limits': null}) {
    return (status: ProviderQuotaStatus.providerError, windows: none);
  }
  final limits = switch (answer['rate_limits']) {
    {'limits': final List<Object?> limits} => limits,
    _ => null,
  };
  // The rows of each model may be missing, as from Claude Code's own cache;
  // the windows its SDK declares are then the whole answer.
  if (limits == null) {
    final usage = answer['rate_limits'];
    final List<ProviderQuotaWindow> windows;
    try {
      windows = const _AnthropicReader().parse(usage);
    } on FormatException {
      return (status: ProviderQuotaStatus.unknownAnswer, windows: none);
    }
    final named = {for (final window in windows) window.scope};
    if (usage case {'model_scoped': final List<Object?> models}) {
      for (final model in models) {
        if (model case {
          'display_name': final String name,
        } when name.isNotEmpty && named.add(name)) {
          final used = _percent(model['utilization']);
          if (used == null) continue;
          windows.add(
            ProviderQuotaWindow(
              kind: QuotaWindowKind.weekly,
              scope: name,
              usedPercent: used,
              resetsAt: _instant(model['resets_at']),
            ),
          );
        }
      }
    }
    return (status: ProviderQuotaStatus.ok, windows: windows);
  }
  final windows = <ProviderQuotaWindow>[];
  for (final limit in limits) {
    if (limit is! Map) continue;
    final used = _percent(limit['percent']);
    if (used == null) continue;
    final group = '${limit['group']}';
    final kind = '${limit['kind']}';
    final session =
        group == 'session' ||
        kind.contains('session') ||
        kind.contains('five_hour');
    final scope = switch (limit['scope']) {
      {'model': {'display_name': final String name}} when name.isNotEmpty =>
        name,
      _ => null,
    };
    windows.add(
      ProviderQuotaWindow(
        kind: group == 'weekly'
            ? QuotaWindowKind.weekly
            : group == 'monthly'
            ? QuotaWindowKind.monthly
            : QuotaWindowKind.rolling,
        length: session ? const Duration(hours: 5) : null,
        scope: scope,
        usedPercent: used,
        resetsAt: _instant(limit['resets_at']),
      ),
    );
  }
  return windows.isEmpty
      ? (status: ProviderQuotaStatus.unknownAnswer, windows: none)
      : (status: ProviderQuotaStatus.ok, windows: windows);
}

/// The line the Antigravity usage command adds when `agy usage` failed while
/// the environment holds an API-key login, for which the CLI has no usage
/// and prints the same sign-in message as when signed out (ADR-066).
const antigravityApiKeyMarker = 'codewalk:api-key-login';

/// What the server's Antigravity CLI reported through `agy usage` (#566): the
/// plan's windows of both its groups, Gemini's and the one it shares with
/// other vendors' models, each named by its group (ADR-066, 2026-12-21), or
/// an honest failure.
({ProviderQuotaStatus status, List<ProviderQuotaWindow> windows})
readAntigravityUsage(String output, int? exit) {
  const none = <ProviderQuotaWindow>[];
  List<Object?>? groups;
  var apiKey = false;
  for (final line in const LineSplitter().convert(output)) {
    if (line.trim() == antigravityApiKeyMarker) apiKey = true;
    if (!line.trimLeft().startsWith('{')) continue;
    try {
      if (jsonDecode(line) case {
        'command': {'data': {'groups': final List<Object?> found}},
      }) {
        groups = found;
      }
    } on FormatException {
      continue;
    }
  }
  if (groups == null) {
    return (
      status: apiKey || exit == 127
          ? ProviderQuotaStatus.unsupportedLogin
          // Signed out, it says so in words and fails.
          : exit != null && exit != 0
          ? ProviderQuotaStatus.notConnected
          : ProviderQuotaStatus.unknownAnswer,
      windows: none,
    );
  }
  final windows = <ProviderQuotaWindow>[];
  for (final group in groups) {
    if (group is! Map || group['buckets'] is! List) continue;
    final name = group['name'];
    final scope = name is String && name.trim().isNotEmpty ? name.trim() : null;
    for (final bucket in group['buckets'] as List) {
      if (bucket is! Map) continue;
      // One that does not apply now, as the five hours once the week is
      // used up, would show room there is not.
      if (bucket['disabled'] == true) continue;
      final left = bucket['remaining_fraction'];
      if (left is! num || !left.isFinite || left < 0 || left > 1) continue;
      final window = bucket['window'];
      if (window != 'weekly' && window != '5h') continue;
      // Only Gemini's own group counts for the Gemini ring; unknown or shared
      // groups fail safe to false (#764).
      final bucketId = bucket['id'];
      final ownService =
          scope == 'Gemini Models' &&
          !(bucketId is String && bucketId.startsWith('3p-'));
      windows.add(
        ProviderQuotaWindow(
          kind: window == 'weekly'
              ? QuotaWindowKind.weekly
              : QuotaWindowKind.rolling,
          length: window == 'weekly' ? null : const Duration(hours: 5),
          scope: scope,
          usedPercent: (1 - left) * 100,
          resetsAt: _instant(bucket['reset_time']),
          ownService: ownService,
        ),
      );
    }
  }
  return windows.isEmpty
      ? (status: ProviderQuotaStatus.unknownAnswer, windows: none)
      : (status: ProviderQuotaStatus.ok, windows: windows);
}

/// What the server's Codex CLI reported through `account/rateLimits/read`
/// (#637): its own account's windows, or an honest failure. [output] contains
/// only the final JSON-RPC response, never the CLI's credentials.
({ProviderQuotaStatus status, List<ProviderQuotaWindow> windows})
readCodexUsage(String output, int? exit) {
  const none = <ProviderQuotaWindow>[];
  Map<Object?, Object?>? response;
  for (final line in const LineSplitter().convert(output)) {
    final text = line.trim();
    if (!text.startsWith('{')) continue;
    final Object? json;
    try {
      json = jsonDecode(text);
    } on FormatException {
      continue;
    }
    if (json is Map && json['id'] == 1) response = json;
  }
  if (response == null) {
    return (
      status: exit == 127
          ? ProviderQuotaStatus.unsupportedLogin
          : exit != null && exit != 0
          ? ProviderQuotaStatus.providerError
          : ProviderQuotaStatus.unknownAnswer,
      windows: none,
    );
  }
  if (exit != null && exit != 0) {
    return (
      status: exit == 127
          ? ProviderQuotaStatus.unsupportedLogin
          : ProviderQuotaStatus.providerError,
      windows: none,
    );
  }
  if (response['error'] case final Map error) {
    final message = error['message'];
    return (
      status: message is String && message.contains('authentication required')
          ? ProviderQuotaStatus.unsupportedLogin
          : ProviderQuotaStatus.providerError,
      windows: none,
    );
  }
  final result = response['result'];
  if (result is! Map) {
    return (status: ProviderQuotaStatus.unknownAnswer, windows: none);
  }
  final buckets = result['rateLimitsByLimitId'];
  final selected = buckets is Map && buckets['codex'] is Map
      ? buckets['codex']
      : result['rateLimits'];
  if (selected is! Map) {
    return (status: ProviderQuotaStatus.unknownAnswer, windows: none);
  }

  final windows = <ProviderQuotaWindow>[];
  // A part that is there but cannot be read: with nothing else to show, the
  // answer is unknown, not "no limits".
  var unread = false;
  void addWindow(Object? raw) {
    if (raw == null) return;
    final used = raw is Map ? _percent(raw['usedPercent']) : null;
    if (raw is! Map || used == null) {
      unread = true;
      return;
    }
    // The CLI may leave the length out; one it states must be one this app
    // can show: a second to a year.
    final minutes = raw['windowDurationMins'];
    Duration? length;
    if (minutes != null) {
      final seconds = (_count(minutes) ?? 0) * 60;
      if (seconds < 1 || seconds > 366 * 24 * 3600) {
        unread = true;
        return;
      }
      length = Duration(seconds: seconds.round());
    }
    windows.add(
      ProviderQuotaWindow(
        kind: length == _week
            ? QuotaWindowKind.weekly
            : QuotaWindowKind.rolling,
        length: length == _week ? null : length,
        usedPercent: used,
        resetsAt: _epochSeconds(raw['resetsAt']),
      ),
    );
  }

  addWindow(selected['primary']);
  addWindow(selected['secondary']);

  final cap = selected['individualLimit'];
  if (cap is Map) {
    final used = _decimal(cap['used']);
    final limit = _decimal(cap['limit']);
    final remainingPercent = _percent(cap['remainingPercent']);
    final percent = remainingPercent != null && remainingPercent <= 100
        ? 100 - remainingPercent
        : used != null && limit != null && limit > 0
        ? _percent(used / limit * 100)
        : null;
    final unit = cap['unit'];
    if (percent == null) {
      unread = true;
    } else {
      windows.add(
        ProviderQuotaWindow(
          kind: QuotaWindowKind.balance,
          scope: 'spend',
          usedPercent: percent,
          remaining: used != null && limit != null
              ? (limit - used).clamp(0, limit)
              : null,
          limit: used != null ? limit : null,
          currency: unit is String && RegExp(r'^[A-Za-z]{3}$').hasMatch(unit)
              ? unit.toUpperCase()
              : null,
          resetsAt: _epochSeconds(cap['resetsAt']),
        ),
      );
    }
  } else if (cap != null) {
    unread = true;
  }

  final credits = selected['credits'];
  if (credits is Map) {
    if (credits['unlimited'] == true) {
      windows.add(
        ProviderQuotaWindow(
          kind: QuotaWindowKind.balance,
          scope: 'credits',
          unlimited: true,
        ),
      );
    } else if (_decimal(credits['balance']) case final balance?
        when balance > 0) {
      windows.add(
        ProviderQuotaWindow(
          kind: QuotaWindowKind.balance,
          scope: 'credits',
          remaining: balance,
        ),
      );
    }
  } else if (credits != null) {
    unread = true;
  }

  // A well-formed answer with nothing to show yet is No limits, as for a
  // direct ChatGPT read (#585).
  final known = const [
    'primary',
    'secondary',
    'individualLimit',
    'credits',
  ].any(selected.containsKey);
  return windows.isEmpty && (unread || !known)
      ? (status: ProviderQuotaStatus.unknownAnswer, windows: none)
      : (status: ProviderQuotaStatus.ok, windows: windows);
}

Map<Object?, Object?> _map(Object? value) {
  if (value is! Map) throw const FormatException('object');
  return value;
}

num? _count(Object? value) =>
    value is num && value.isFinite && value >= 0 ? value : null;

num? _percent(Object? value) => _count(value);

/// Balances come as decimal strings or numbers.
num? _decimal(Object? value) {
  final number = switch (value) {
    num() => value,
    String() => num.tryParse(value.trim()),
    _ => null,
  };
  return number != null && number.isFinite && number >= 0 ? number : null;
}

/// Year 10000 in epoch seconds; later values are not instants.
const _maxEpochSeconds = 253402300800;

DateTime? _epochSeconds(Object? value) {
  if (value is! num ||
      !value.isFinite ||
      value <= 0 ||
      value > _maxEpochSeconds) {
    return null;
  }
  return DateTime.fromMillisecondsSinceEpoch(
    (value * 1000).round(),
    isUtc: true,
  );
}

DateTime? _instant(Object? value) =>
    value is String ? DateTime.tryParse(value)?.toUtc() : null;

/// A day without a time resets at its start, in UTC.
DateTime? _date(Object? value) {
  if (value is! String) return null;
  final match = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(value);
  if (match == null) return _instant(value);
  return DateTime.utc(
    int.parse(match.group(1)!),
    int.parse(match.group(2)!),
    int.parse(match.group(3)!),
  );
}
