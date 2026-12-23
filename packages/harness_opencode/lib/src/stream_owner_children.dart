import 'package:codewalk_core/codewalk_core.dart';

import 'execution_projection.dart';
import 'interaction_projection.dart';

/// The children of [parent] to follow, at most [limit] of them: those that
/// still run or ask something, those just created, then the [listed] page.
Set<SessionRef> openCodeFollowedChildren({
  required SessionRef parent,
  required SessionState? state,
  required Set<SessionRef> known,
  required Iterable<SessionRef> listed,
  required int limit,
}) {
  final resident = {
    if (state != null)
      for (final work in state.work)
        if (work.parent == parent && work.child != null) work.child!: work,
  };
  // Ongoing work and human requests outrank the recent page. Old terminal
  // rows must not consume the follow budget ahead of a newly created child.
  final priority = {
    if (state != null)
      for (final r in state.interactions)
        if (r.owner is SessionOwner &&
            (r.owner as SessionOwner).origin == parent)
          // A deeper sub-agent that asks is no child of [parent] (#679).
          if (known.contains((r.owner as SessionOwner).session) ||
              resident.containsKey((r.owner as SessionOwner).session))
            (r.owner as SessionOwner).session,
    for (final entry in resident.entries)
      if (entry.value.status.known == WorkStatus.running ||
          entry.value.status.known == WorkStatus.waiting ||
          entry.value.status.known == WorkStatus.queued)
        entry.key,
    // A creation frame can precede its first work projection or listed row.
    for (final child in known)
      if (!resident.containsKey(child)) child,
  };
  final next = <SessionRef>{};
  for (final child in [...priority, ...listed, ...resident.keys]) {
    if (child == parent || child.harnessRef != parent.harnessRef) continue;
    next.add(child);
    if (next.length == limit) break;
  }
  return next;
}

/// The work of [state] without the deleted [child]. Even an empty set needs
/// the deletion's read barrier: a snapshot already in flight may still carry
/// the child it read before the deletion.
WorkChanged openCodeChildDeleted(
  SessionState state,
  SessionRef child, {
  required String sourceVersion,
  required StreamPosition position,
  required DateTime receivedAt,
}) => WorkChanged(
  meta: EventMeta(
    owner: SessionOwner(state.ref),
    position: position,
    receivedAt: receivedAt,
    source: SourceProvenance(
      harness: state.ref.harnessRef,
      version: sourceVersion,
      nativeType: 'session.deleted',
    ),
  ),
  items: [
    for (final work in state.work)
      if (work.child != child) work,
  ],
);

/// What a frame of [child], a sub-agent below [state]'s session, changes in
/// it; null when nothing does.
SessionEvent? openCodeChildEvent(
  Map<String, Object?> value,
  SessionState state,
  SessionRef child, {
  required String sourceVersion,
  required StreamPosition position,
  required DateTime receivedAt,
}) {
  final type = value['type'];
  if (type == 'session.deleted') {
    return openCodeChildDeleted(
      state,
      child,
      sourceVersion: sourceVersion,
      position: position,
      receivedAt: receivedAt,
    );
  }
  if (type is String && type.startsWith('session.execution.')) {
    return projectOpenCodeChildExecutionEvent(
      value,
      state,
      child: child,
      sourceVersion: sourceVersion,
      position: position,
      receivedAt: receivedAt,
    );
  }
  return projectOpenCodeInteractionEvent(
    value,
    state,
    sourceVersion: sourceVersion,
    position: position,
    receivedAt: receivedAt,
    child: child,
  );
}

/// The sub-agents that ask in [state].
Set<SessionRef> openCodeAskingBelow(SessionState state) => {
  for (final request in state.interactions)
    if (request.owner case SessionOwner(:final session, :final origin))
      if (origin == state.ref) session,
};

/// The sub-agents [state] shows, by their work or a request.
Set<SessionRef> openCodeShownBelow(SessionState state) => {
  for (final work in state.work)
    if (work.parent == state.ref && work.child != null) work.child!,
  ...openCodeAskingBelow(state),
};

/// Whether [state] shows work or a request of [child].
bool openCodeShowsChild(SessionState state, SessionRef child) =>
    state.interactions.any(
      (r) =>
          r.owner is SessionOwner && (r.owner as SessionOwner).session == child,
    ) ||
    state.work.any((w) => w.child == child);
