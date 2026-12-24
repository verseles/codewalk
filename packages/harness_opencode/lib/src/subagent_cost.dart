import 'package:codewalk_core/codewalk_core.dart';

import 'session_reader.dart';

/// What every sub-agent of [root], at any depth, recorded as its own spending
/// (#696). A session's record never includes that of its sub-agents.
///
/// The walk takes at most [maxRequests] lists and [maxSessions] sessions,
/// [parallel] lists at a time. What it could not read makes the sum `partial`;
/// null when not even the first list came, or when [wanted] ended it.
Future<Cost?> readOpenCodeSubagentCost(
  OpenCodeSessionReader reader,
  SessionRef root, {
  required bool Function() wanted,
  int maxRequests = 60,
  int maxSessions = 200,
  int parallel = 4,
}) async {
  final seen = {root};
  final pending = <({SessionRef parent, String? cursor})>[
    (parent: root, cursor: null),
  ];
  var requests = 0;
  var read = false;
  var partial = false;
  num amount = 0;

  Future<void> list(({SessionRef parent, String? cursor}) next) async {
    final Page<SessionSummary> page;
    try {
      page = await reader.listSessions(
        SessionQuery(parent: next.parent, limit: 200, cursor: next.cursor),
      );
    } on OpenCodeSessionReadException {
      partial = true;
      return;
    }
    read = true;
    for (final session in page.items) {
      if (seen.length > maxSessions) {
        partial = true;
        return;
      }
      if (!seen.add(session.info.ref)) continue;
      final cost = session.cost?.amount;
      if (cost == null) partial = true;
      amount += cost ?? 0;
      pending.add((parent: session.info.ref, cursor: null));
    }
    if (page.nextCursor case final cursor?) {
      pending.add((parent: next.parent, cursor: cursor));
    }
  }

  while (pending.isNotEmpty) {
    if (!wanted()) return null;
    final room = maxRequests - requests;
    if (room <= 0) {
      partial = true;
      break;
    }
    final batch = pending
        .take(room < parallel ? room : parallel)
        .toList(growable: false);
    pending.removeRange(0, batch.length);
    requests += batch.length;
    await Future.wait(batch.map(list));
  }
  return read && wanted()
      ? Cost(
          amount: amount,
          currency: 'USD',
          partial: partial,
          cumulative: true,
        )
      : null;
}
