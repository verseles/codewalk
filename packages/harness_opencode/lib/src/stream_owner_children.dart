import 'package:codewalk_core/codewalk_core.dart';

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

/// Whether [state] shows work or a request of [child].
bool openCodeShowsChild(SessionState state, SessionRef child) =>
    state.interactions.any(
      (r) =>
          r.owner is SessionOwner && (r.owner as SessionOwner).session == child,
    ) ||
    state.work.any((w) => w.child == child);
