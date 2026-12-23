import 'package:codewalk_core/codewalk_core.dart';

import 'bounded_structure.dart';
import 'shell_projection.dart';

/// The shown error text is kept within this many UTF-8 bytes, as a tool
/// error's is.
const openCodeErrorMessageLimit = 8 * 1024;

/// The `Session.StructuredError` types up to 2.6.7 with a category; any other
/// type is [ErrorKind.unknown]. `aborted` has none: it is an interruption.
const _kinds = <String, ErrorKind>{
  'provider.auth': ErrorKind.auth,
  // The Go subscription lapsed, was paused or ended: the plan is refused.
  'provider.go-access': ErrorKind.auth,
  'provider.rate-limit': ErrorKind.rateLimit,
  'provider.quota': ErrorKind.quota,
  'provider.free-limit': ErrorKind.quota,
  'provider.go-limit': ErrorKind.quota,
  // The free models ran out while Go is active: a Go model keeps going.
  'provider.go-active': ErrorKind.quota,
  'provider.chatgpt-limit': ErrorKind.quota,
  'provider.chatgpt-workspace-limit': ErrorKind.quota,
  'provider.budget-limit': ErrorKind.quota,
  'provider.model-budget-limit': ErrorKind.quota,
  'provider.content-filter': ErrorKind.contentFilter,
  'provider.transport': ErrorKind.network,
  'provider.timeout': ErrorKind.network,
  'provider.internal': ErrorKind.provider,
  'provider.invalid-output': ErrorKind.provider,
  'provider.invalid-request': ErrorKind.provider,
  'provider.unsupported-operation': ErrorKind.provider,
  'provider.no-route': ErrorKind.provider,
  'provider.unknown': ErrorKind.provider,
  'provider.error': ErrorKind.provider,
  // 2.0.22 has no context-overflow error: the runner compacts instead, so a
  // failed compaction is the context problem a turn can end with.
  'compaction.failed': ErrorKind.contextOverflow,
  'compaction.interrupted': ErrorKind.contextOverflow,
  'compaction.unavailable': ErrorKind.contextOverflow,
  'permission.rejected': ErrorKind.permissionRejected,
  'tool.execution': ErrorKind.toolFailure,
  'tool.unknown': ErrorKind.toolFailure,
  'tool.input-json': ErrorKind.toolFailure,
  'tool.input-incomplete': ErrorKind.toolFailure,
  'tool.result-missing': ErrorKind.toolFailure,
};

/// Whether an outcome failed by an error of [type] carries that error.
/// `aborted` is an interruption (a stop, a declined tool or an exhausted
/// restart budget), not an error, so its outcome keeps the plain marker.
bool openCodeErrorHasCard(String type) => type != 'aborted';

/// The limits whose `retryAfterMs` says when use is released. The free tier's
/// is left out: Console jitters it on purpose, so it is not a time to show.
const _waits = {
  'provider.rate-limit',
  'provider.quota',
  'provider.go-limit',
  'provider.budget-limit',
  'provider.model-budget-limit',
  'provider.chatgpt-limit',
  'provider.chatgpt-workspace-limit',
};

/// Where OpenCode Console's own refusals name the release in their body: a
/// limit's reset, or a paused Go plan's return.
const _releaseFields = {
  'provider.go-limit': 'resetsAt',
  'provider.budget-limit': 'resetsAt',
  'provider.model-budget-limit': 'resetsAt',
  'provider.go-access': 'resumesAt',
};
const _releaseBodyLimit = 64 * 1024;
const _longestRelease = Duration(days: 366);
const _longestWait = Duration(days: 45);

/// Year 10000 in epoch milliseconds; a later record is not an instant.
const _maxEpochMilliseconds = 253402300800000;

/// When use is released after [error] of the native [type], recorded at the
/// epoch milliseconds [recorded]; null when it does not say.
///
/// A Console refusal's body may name the date, in the envelope of whichever
/// protocol was used, so it is searched and not decoded: only a date can
/// leave it, and no other provider's body is read. Without one the wait the
/// provider asked for counts from the record, which is how a real Go limit
/// tells it. An odd value says nothing and never fails the frame or the page.
DateTime? openCodeRetryAt(
  String type,
  Map<String, Object?> error,
  num recorded,
) {
  if (!(recorded > 0 && recorded <= _maxEpochMilliseconds)) return null;
  final from = DateTime.fromMillisecondsSinceEpoch(
    recorded.floor(),
    isUtc: true,
  );
  final field = _releaseFields[type];
  if (field != null) {
    final named = _releaseDate(error['response'], field);
    if (named != null &&
        named.isAfter(from) &&
        named.difference(from) <= _longestRelease) {
      return named;
    }
  }
  if (!_waits.contains(type)) return null;
  final wait = error['retryAfterMs'];
  return wait is num && wait > 0 && wait <= _longestWait.inMilliseconds
      ? from.add(Duration(milliseconds: wait.ceil()))
      : null;
}

final _paused = RegExp(r'"reason"\s*:\s*"paused"');

/// The date with a zone that [response]'s body names as [field]; a plan
/// resumes by itself only when it is paused.
DateTime? _releaseDate(Object? response, String field) {
  final body = response is Map ? response['body'] : null;
  if (body is! String || body.length > _releaseBodyLimit) return null;
  if (field == 'resumesAt' && !_paused.hasMatch(body)) return null;
  return openCodeZonedInstant(
    RegExp('"$field"\\s*:\\s*"([^"]{20,35})"').firstMatch(body)?.group(1),
  );
}

final _zoned = RegExp(r'^[0-9TZ:.+-]{20,35}$');

/// A server time in ISO 8601 with an explicit zone; null for anything else,
/// so that no other text passes and no zone is guessed.
DateTime? openCodeZonedInstant(Object? value) {
  if (value is! String || !_zoned.hasMatch(value)) return null;
  final instant = DateTime.tryParse(value);
  return instant != null && instant.isUtc ? instant : null;
}

/// The typed [ErrorInfo] of a 2.0.22 `Session.StructuredError` of the
/// nonempty [type], with the server's [message].
///
/// The category comes from the exact type alone: the HTTP status, the text and
/// the provider never choose it, and neither does the response body, of which
/// only the date behind [retryAt] is read ([openCodeRetryAt]). The message is
/// shown, so it is redacted and bounded first; `details` records whether it
/// was cut or redacted. Every category suggests choosing another
/// model, the one recovery that exists for these failures; the hint never
/// grants a replay.
ErrorInfo openCodeErrorInfo(String type, String? message, {DateTime? retryAt}) {
  final kept = openCodeRedactedText(message ?? '', openCodeErrorMessageLimit);
  return ErrorInfo(
    kind: OpenValue.known(_kinds[type] ?? ErrorKind.unknown),
    rawType: type,
    rawMessage: kept.text,
    retryAt: retryAt,
    action: openCodeErrorHasCard(type)
        ? const OpenValue.known(ErrorAction.changeModel)
        : null,
    details: kept.cut || kept.redacted
        ? CanonicalValue({
            if (kept.cut) 'messageTruncated': true,
            if (kept.redacted) 'messageRedacted': true,
          })
        : null,
  );
}

/// Bounded, credential-redacted [ErrorInfo] for a failed tool call (`#432`).
///
/// Redacts and cuts [rawMessage] to [openCodeErrorMessageLimit] before
/// validating UTF-16 surrogates on the kept prefix, so large tool stack traces
/// never fail history hydration or live tool frames.
({ErrorInfo error, bool redacted, bool truncated}) openCodeToolErrorInfo(
  String type,
  String? rawMessage,
) {
  final kept = openCodeRedactedText(rawMessage ?? '', openCodeErrorMessageLimit);
  validateOpenCodeUtf16(kept.text);
  return (
    error: ErrorInfo(
      kind: const OpenValue.known(ErrorKind.toolFailure),
      rawType: type,
      rawMessage: kept.text,
      details: kept.cut || kept.redacted
          ? CanonicalValue({
              if (kept.cut) 'messageTruncated': true,
              if (kept.redacted) 'messageRedacted': true,
            })
          : null,
    ),
    redacted: kept.redacted,
    truncated: kept.cut,
  );
}
