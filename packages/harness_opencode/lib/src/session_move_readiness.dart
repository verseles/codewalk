import 'package:codewalk_core/codewalk_core.dart';

import 'session_reader.dart';

/// Whether a session can change its folder now (#677).
enum OpenCodeMoveReadiness {
  /// Nothing runs and nothing waits.
  ready,

  /// It or one of its sub-agents is running, which is also when a permission
  /// request or a form can wait.
  busy,

  /// A message waits in its inbox.
  queued,

  /// A move waits in its inbox.
  moving,

  /// A read failed, which proves nothing.
  unknown,
}

/// Reads whether [session] can move: that neither it nor a direct sub-agent
/// runs and that its inbox is empty. Three reads, never a mutation.
Future<OpenCodeMoveReadiness> readOpenCodeMoveReadiness(
  OpenCodeSessionReader reader,
  SessionRef session,
) async {
  try {
    final (active, children, inbox) = await (
      reader.readActiveSessions(),
      reader.listChildSessions(session),
      reader.readInboxKinds(session),
    ).wait;
    // A waiting move says more than the turn it waits for.
    if (inbox.contains('move')) return OpenCodeMoveReadiness.moving;
    if (active.contains(session.nativeId) ||
        children.any((child) => active.contains(child.nativeId))) {
      return OpenCodeMoveReadiness.busy;
    }
    return inbox.isEmpty
        ? OpenCodeMoveReadiness.ready
        : OpenCodeMoveReadiness.queued;
  } on Object {
    return OpenCodeMoveReadiness.unknown;
  }
}

/// The kinds of the items in an inbox answer, oldest first. Their contents are
/// not kept.
List<String> openCodeInboxKinds(Object? value) {
  if (value case {'data': final List<Object?> rows}) {
    return [
      for (final row in rows)
        if (row case {'type': final String type})
          type
        else
          throw const FormatException('Malformed OpenCode inbox row.'),
    ];
  }
  throw const FormatException('Malformed OpenCode inbox.');
}
