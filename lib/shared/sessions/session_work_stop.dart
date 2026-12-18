import 'package:codewalk_core/codewalk_core.dart';

import 'session_live_source.dart';

/// Finite outcome of a deliberate user Stop on a harness-observed work item.
enum SessionWorkStopOutcome {
  accepted,
  notFound,
  rejected,
  uncertain,
  unavailable,
}

/// Optional harness-neutral control for running background work items
/// ([WorkItem.canStop]). Harnesses without it omit the source, so no stop
/// control is fabricated.
abstract interface class SessionWorkStopPort {
  /// Whether a Stop request is currently in flight for [work].
  bool isStopping(WorkId work);

  /// Sends one deliberate Stop request for [work], fenced single-flight.
  Future<SessionWorkStopOutcome> stop(WorkId work, {CommandId? id});
}

/// Optional capability on a [SessionLiveHandle].
abstract interface class SessionWorkStopSource {
  SessionWorkStopPort? get workStop;
}

extension SessionLiveWorkStop on SessionLiveHandle {
  SessionWorkStopPort? get workStop {
    final handle = this;
    return handle is SessionWorkStopSource
        ? (handle as SessionWorkStopSource).workStop
        : null;
  }
}
