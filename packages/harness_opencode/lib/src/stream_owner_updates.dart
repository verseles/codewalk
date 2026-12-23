import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_net/codewalk_net.dart';

import 'session_rules.dart';

/// Readiness predicate for the event stream connection: the transport must be
/// built with `connectedWhen: openCodeServerConnected`, so it holds every
/// later frame until the owner releases the generation.
bool openCodeServerConnected(SseFrame frame) {
  try {
    final value = jsonDecode(frame.data);
    return value is Map && value['type'] == 'server.connected';
  } on FormatException {
    return false;
  }
}

/// How long the event stream may have been silent and still be kept when
/// the app returns from the background (#503): OpenCode writes a heartbeat
/// comment every 15 s (2.0.22 `server/src/handlers/event.ts`), and its own
/// client keeps a stream quiet for under 20 s on a return to the foreground.
const openCodeResumeQuiet = Duration(seconds: 20);

/// Finite stream-owner failure categories; never native content.
enum OpenCodeStreamFailure { malformedControl, hydrationExhausted, terminal }

/// A session lifecycle change the catalog observes.
///
/// The kind is the whole signal: no session id, title, location or payload
/// travels with it, because the consumer re-reads the authoritative list
/// instead of patching a row. A fork is a new session that starts elsewhere
/// and emits `session.forked` rather than `session.created`; a move changes
/// the location a session belongs to; a view updates the unread watermark; and
/// a session that goes idle advances that watermark. A session that starts
/// running, and a permission request or form that is asked or answered,
/// change only the activity the endpoint reports, not the list.
enum OpenCodeCatalogChange {
  created,
  forked,
  renamed,
  deleted,
  moved,
  archived,
  viewed,
  idled,
  started,
  waiting,
  project,

  /// The state of an MCP server settled (#698).
  mcp,
}

sealed class OpenCodeStreamUpdate {
  const OpenCodeStreamUpdate();
}

/// One reduction applied to a watched session's state.
final class OpenCodeSessionUpdated extends OpenCodeStreamUpdate {
  OpenCodeSessionUpdated(this.ref, this.state, Iterable<ReducerEffect> effects)
    : effects = List.unmodifiable(effects);
  final SessionRef ref;
  final SessionState state;
  final List<ReducerEffect> effects;
}

/// The server no longer has the session; it was closed in the store.
final class OpenCodeSessionEvicted extends OpenCodeStreamUpdate {
  const OpenCodeSessionEvicted(this.ref);
  final SessionRef ref;
}

/// A session's permission rules were updated upstream (via `session.permissions`).
final class OpenCodeSessionRulesUpdated extends OpenCodeStreamUpdate {
  const OpenCodeSessionRulesUpdated(this.ref, this.rules);
  final SessionRef ref;
  final OpenCodeSessionRules rules;
}

/// Connection confidence for the whole stream, with a finite failure when one
/// stopped progress.
final class OpenCodeConnectionUpdated extends OpenCodeStreamUpdate {
  const OpenCodeConnectionUpdated(this.kind, {this.failure, this.session});
  final ConnectionKind kind;
  final OpenCodeStreamFailure? failure;

  /// Set when the failure concerns one session rather than the stream.
  final SessionRef? session;
}
