import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_net/codewalk_net.dart';

import 'bounded_structure.dart';
import 'plan_projection.dart';
import 'retry_after.dart';
import 'stream_owner.dart';

/// How long a clean, non-dirty hydration must remain healthy before a later
/// error repair resets the per-generation repair strike counter (`#424`).
const openCodeRepairCooldown = Duration(seconds: 30);

/// Whether an OpenCode turn settled with an undelivered prompt still held.
/// Assistant output and idle are not proof: only an authoritative re-read may
/// settle it. A queue still listed by the server remains open.
bool openCodeHasOpenAdmission(SessionState state) =>
    state.pending.isNotEmpty ||
    state.timeline.any(
      (item) =>
          item is UserInput &&
          !item.confirmed &&
          (item.delivery.known == DeliveryState.accepted ||
              item.delivery.known == DeliveryState.queued),
    );

/// An older page of [ref] as a partial timeline snapshot.
SessionSnapshot openCodeOlderSnapshot(
  SessionRef ref,
  List<TimelineItem> items, {
  required String? next,
  required String generation,
  required String sourceVersion,
  required StreamPosition readStart,
  required DateTime started,
  required DateTime completed,
}) => SessionSnapshot(
  ref: ref,
  hydrationGeneration: generation,
  timeline: SnapshotCollection(
    values: items,
    boundary: SnapshotBoundary(
      owner: SessionOwner(ref),
      hydrationGeneration: generation,
      readStart: readStart,
      readStartedAt: started,
      readCompletedAt: completed,
      source: SourceProvenance(
        harness: ref.harnessRef,
        version: sourceVersion,
        nativeType: 'session.message.list',
      ),
      authority: const OpenValue.known(SnapshotAuthority.authoritative),
    ),
    complete: false,
  ),
  nextHistoryCursor: next == null ? null : HistoryCursor(next),
  hasMoreHistory: next != null,
);

/// The plan an older page fills in [state], whose own is unknown (or an
/// unproven empty one after a revert), read from the merged timeline; null
/// when it proves none. A newer plan already observed is never replaced.
PlanChanged? openCodeOlderPlan(
  SessionState state, {
  required String sourceVersion,
  required StreamPosition Function() position,
  required DateTime Function() now,
}) {
  final existing = state.plan;
  if (existing != null &&
      (existing.entries.isNotEmpty || existing.anchor != null)) {
    return null;
  }
  final stagedCut = state.revert?.kind.known == RevertKind.staged
      ? state.revert?.anchor
      : null;
  final older = openCodeLatestPlan(
    stagedCut == null
        ? state.timeline
        : [
            for (final item in state.timeline)
              if (item.meta.anchor == null ||
                  item.meta.anchor!.compareTo(stagedCut) < 0)
                item,
          ],
    ref: state.ref,
    sourceVersion: sourceVersion,
    hasMoreHistory: state.hasMoreHistory,
  );
  final plan = older.snapshot;
  if (!older.authoritative || plan == null || plan == existing) return null;
  return PlanChanged(
    meta: EventMeta(
      owner: SessionOwner(state.ref),
      position: position(),
      receivedAt: now(),
      source: SourceProvenance(
        harness: state.ref.harnessRef,
        version: sourceVersion,
        nativeType: 'session.message.list',
      ),
    ),
    plan: plan,
  );
}

/// Per-session mutable watch state for one connection generation.
final class OpenCodeWatch {
  bool ready = false;
  bool stalled = false;
  bool hydrating = false;
  bool dirty = false;

  /// Whether the coalesced follow-up hydration was triggered by an error repair
  /// rather than a routine child/manual refresh.
  bool dirtyIsRepair = false;
  int repairs = 0;

  /// When this watch last completed a clean hydration with no repair follow-up.
  DateTime? lastHealthyHydrationAt;
  RequestCancellation? cancellation;

  /// The older-history read in flight; one per watched session.
  RequestCancellation? olderCancellation;

  /// The oldest row a read put in the window. Once the window's first row is
  /// another one, the window was trimmed in front and the cursor now skips
  /// rows that are no longer resident, so older paging stops.
  ItemId? oldestCovered;

  /// Once the window lost rows in front, it stays known until a fresh
  /// hydration covers it again, even if later removals empty the window.
  bool trimmed = false;

  /// Frames kept while the first snapshot is read; a child frame names its
  /// child. Before that read starts nothing is kept: it will cover them.
  final held = <(int, Map<String, Object?>, SessionRef?)>[];

  /// The sub-agents of sub-agents found to ask since a read began (#679): the
  /// next one reads what they ask.
  final deeper = <SessionRef>{};

  /// The size of the frames in [held].
  int heldBytes = 0;

  /// Bounded side buffer for shell exit/delete frames arriving before the
  /// first snapshot, isolated from [held] so foreign shell traffic can never
  /// exhaust [OpenCodeStreamOwner.maxHeldFrames] or degrade the session.
  final heldShellTerminals = <(int, Map<String, Object?>, String)>[];
  final mutatedShellIdsWhileRefreshing = <String>{};
  bool shellsRetried = false;
  bool shellsRefreshing = false;
  bool shellsRefreshInvalidated = false;
  RequestCancellation? shellsCancellation;
  Timer? shellsRetryTimer;

  RequestCancellation? _goalCancellation;

  /// The goal read that starts now ends the one before it.
  RequestCancellation startGoalRead() {
    _goalCancellation?.cancel();
    return _goalCancellation = RequestCancellation();
  }

  /// Reads the session again after a passing failure set it aside (#482).
  Timer? resumeTimer;

  /// Automatic reads in a row since the last clean hydration.
  int resumes = 0;

  /// Whether its first read of this generation has not started.
  bool get waiting => !ready && !stalled && !hydrating;

  /// Stops every read and timer of this watch.
  void cancelWork() {
    cancellation?.cancel();
    olderCancellation?.cancel();
    shellsCancellation?.cancel();
    _goalCancellation?.cancel();
    shellsRetryTimer?.cancel();
    resumeTimer?.cancel();
  }
}

/// How long a session set aside by a passing failure waits before it is read
/// again by itself: 15 s doubling to 120 s, at most four times in a row, and
/// never earlier than the endpoint asked. Null leaves it to the user or to
/// the next recovery.
Duration? openCodeResumeDelay({
  required int resumes,
  required DateTime now,
  bool rateLimited = false,
  RetryAfterHint? hint,
}) {
  if (resumes >= 4 || (hint?.deferred ?? false)) return null;
  final step = Duration(seconds: 15 << resumes);
  final at = hint?.at;
  if (at == null) return rateLimited ? const Duration(seconds: 120) : step;
  final asked = at.difference(now);
  if (asked > const Duration(hours: 1)) return null;
  return asked > step ? asked : step;
}

/// Whether [effects] request another error repair of the session.
bool openCodeEffectsRequestRepair(List<ReducerEffect> effects) {
  for (final effect in effects) {
    switch (effect) {
      case Rehydrate(:final reason):
        if (reason == 'sessionNotOpen' ||
            reason == 'streamGenerationMismatch' ||
            reason == 'snapshotGenerationMismatch') {
          continue;
        }
        return true;
      case Refetch():
        return true;
      case Notify():
        break;
    }
  }
  return false;
}

/// Whether [value] is a valid raw tool-input streaming frame whose projection
/// is a pure no-op (`inputNotProjected`), so holding it while hydrating would
/// only waste [OpenCodeStreamOwner.maxHeldFrames]. Malformed or oversized
/// frames return false so they remain held and take the fail-closed repair path.
bool openCodeIsNoOpToolInputFrame(Map<String, Object?> value) {
  final type = value['type'];
  final data = value['data'];
  if (data is! Map<String, Object?>) return false;
  final Object? raw;
  if (type == 'session.tool.input.delta') {
    if (value.containsKey('durable')) return false;
    raw = data['delta'];
  } else if (type == 'session.tool.input.ended') {
    if (value['durable'] is! Map<String, Object?>) return false;
    raw = data['text'];
  } else {
    return false;
  }
  try {
    validateOpenCodeDiscardedText(
      raw,
      maxBytes: openCodeLiveDiscardedInputLimit,
    );
    return true;
  } on FormatException {
    return false;
  } on RangeError {
    return false;
  }
}

/// Adapts a fresh tail [snapshot] against the resident [prior] timeline before
/// `store.applySnapshot`:
/// - When [prior] holds contiguous older rows in front of an overlapping
///   partial tail (`complete == false`), preserves [prior]'s older
///   `nextHistoryCursor` and front-coverage state so a re-hydration never
///   rewinds pagination or falsely flags the window as trimmed.
/// - On any overlap with [prior], with no staged revert, a tail plan that
///   only clears for want of a list (anchorless and empty) is dropped, so
///   the resident plan of the continued history stays.
/// - When [prior] has non-empty pre-hydration rows that do not overlap the new
///   tail at all (e.g., >20 messages arrived while disconnected) and no pending
///   inputs require admission checks, marks the tail `complete: true` so the
///   reducer replaces the stale disjoint window cleanly while keeping the new
///   `nextHistoryCursor` and `hasMoreHistory`.
({SessionSnapshot snapshot, bool preservedPrefix})
openCodeReconcileTailSnapshot(SessionState? prior, SessionSnapshot snapshot) {
  final timeline = snapshot.timeline;
  if (prior == null ||
      prior.timeline.isEmpty ||
      timeline == null ||
      timeline.complete ||
      timeline.values.isEmpty) {
    return (snapshot: snapshot, preservedPrefix: false);
  }
  final pendingIds = {
    for (final entry in snapshot.pending?.values ?? const <PendingInput>[])
      entry.id,
  };
  final incomingIds = {
    for (final item in timeline.values)
      if (!pendingIds.contains(item.id)) item.id,
  };
  if (incomingIds.isEmpty) {
    return (snapshot: snapshot, preservedPrefix: false);
  }
  final firstOverlap = prior.timeline.indexWhere(
    (item) => incomingIds.contains(item.id),
  );
  // A tail with a newer prompt and no list cannot place the plan by itself
  // and clears it, anchorless. When the tail continues the resident history
  // (any overlap), the resident plan is still the latest one and stays, also
  // when its tool call already left the bounded timeline (#606). A staged
  // revert is left to the tail's own projection, which reads the cut.
  final tailPlan = snapshot.plan?.value;
  final staged =
      (snapshot.revert?.value.kind.known ?? prior.revert?.kind.known) ==
      RevertKind.staged;
  final unplaced =
      !staged &&
      tailPlan != null &&
      tailPlan.entries.isEmpty &&
      tailPlan.anchor == null;
  if (firstOverlap == 0 && unplaced) {
    return (
      snapshot: SessionSnapshot(
        ref: snapshot.ref,
        hydrationGeneration: snapshot.hydrationGeneration,
        info: snapshot.info,
        selection: snapshot.selection,
        execution: snapshot.execution,
        work: snapshot.work,
        shells: snapshot.shells,
        timeline: timeline,
        pending: snapshot.pending,
        interactions: snapshot.interactions,
        revert: snapshot.revert,
        usage: snapshot.usage,
        nextHistoryCursor: snapshot.nextHistoryCursor,
        hasMoreHistory: snapshot.hasMoreHistory,
      ),
      preservedPrefix: false,
    );
  }
  if (firstOverlap > 0) {
    return (
      snapshot: SessionSnapshot(
        ref: snapshot.ref,
        hydrationGeneration: snapshot.hydrationGeneration,
        info: snapshot.info,
        selection: snapshot.selection,
        execution: snapshot.execution,
        work: snapshot.work,
        shells: snapshot.shells,
        plan: unplaced ? null : snapshot.plan,
        timeline: timeline,
        pending: snapshot.pending,
        interactions: snapshot.interactions,
        revert: snapshot.revert,
        usage: snapshot.usage,
        nextHistoryCursor: prior.nextHistoryCursor,
        hasMoreHistory: prior.nextHistoryCursor != null || prior.hasMoreHistory,
      ),
      preservedPrefix: true,
    );
  }
  if (firstOverlap < 0 && prior.pending.isEmpty) {
    return (
      snapshot: SessionSnapshot(
        ref: snapshot.ref,
        hydrationGeneration: snapshot.hydrationGeneration,
        info: snapshot.info,
        selection: snapshot.selection,
        execution: snapshot.execution,
        work: snapshot.work,
        shells: snapshot.shells,
        plan: snapshot.plan,
        timeline: SnapshotCollection(
          values: timeline.values,
          boundary: timeline.boundary,
          complete: true,
        ),
        pending: snapshot.pending,
        interactions: snapshot.interactions,
        revert: snapshot.revert,
        usage: snapshot.usage,
        nextHistoryCursor: snapshot.nextHistoryCursor,
        hasMoreHistory: snapshot.hasMoreHistory,
      ),
      preservedPrefix: false,
    );
  }
  return (snapshot: snapshot, preservedPrefix: false);
}

/// Whether [value] is a terminal execution frame that settles a turn (excluding
/// server shutdown interruptions).
bool openCodeIsTurnSettlementFrame(Map<String, Object?> value) {
  final type = value['type'];
  if (type == 'session.execution.succeeded' ||
      type == 'session.execution.failed') {
    return true;
  }
  if (type == 'session.execution.interrupted') {
    final data = value['data'];
    return data is Map<String, Object?> && data['reason'] != 'shutdown';
  }
  return false;
}

/// The lifecycle change a frame carries, or null for every other frame.
OpenCodeCatalogChange? openCodeCatalogChangeOf(Object? type) {
  if (type is! String) return null;
  switch (type) {
    case 'project.updated':
    case 'worktree.updated':
    case 'worktree.resolved':
      return OpenCodeCatalogChange.project;
    case 'mcp.status.changed':
      return OpenCodeCatalogChange.mcp;
    case 'session.created':
      return OpenCodeCatalogChange.created;
    case 'session.forked':
      return OpenCodeCatalogChange.forked;
    case 'session.renamed':
    // The mark of the title travels in the metadata (#670).
    case 'session.metadata.updated':
      return OpenCodeCatalogChange.renamed;
    case 'session.deleted':
      return OpenCodeCatalogChange.deleted;
    case 'session.archived':
    case 'session.unarchived':
      return OpenCodeCatalogChange.archived;
    case 'session.moved':
      // A move changes the session's location, so the group it belongs to
      // changes with it.
      return OpenCodeCatalogChange.moved;
    case 'session.viewed':
      // A view updates the unread watermark, so the marker changes with it.
      return OpenCodeCatalogChange.viewed;
    case 'session.execution.succeeded':
    case 'session.execution.failed':
    case 'session.execution.interrupted':
      // The session went idle: the endpoint's unread marker advances with
      // it, so the list re-reads.
      return OpenCodeCatalogChange.idled;
    case 'session.execution.started':
      return OpenCodeCatalogChange.started;
    case 'permission.asked':
    case 'permission.replied':
    case 'form.created':
    case 'form.replied':
    case 'form.cancelled':
      // What waits for the user changed: the pending lists are re-read.
      return OpenCodeCatalogChange.waiting;
    default:
      return null;
  }
}

/// The directories whose model, agent or provider catalog [value] changes.
Set<String> openCodeLocationCatalogDirectories(
  Map<String, Object?> value,
  Iterable<String> watched,
) => switch (value['type']) {
  // Credential changes affect provider/model catalogs across every watched
  // location (matching the official client, which receives no `location`).
  'credential.updated' || 'credential.switched' => {
    for (final directory in watched)
      if (directory.isNotEmpty) directory,
  },
  'model.updated' ||
  'agent.updated' ||
  'provider.updated' ||
  'integration.updated' ||
  'config.updated' => switch (value['location']) {
    {'directory': final String directory} when directory.isNotEmpty => {
      directory,
    },
    _ => const {},
  },
  _ => const {},
};

/// Whether a tool call of [state] still streams or waits to run.
bool openCodeHasStuckTool(SessionState state) => state.timeline.any(
  (item) =>
      item is ToolCall &&
      (item.status.known == ItemStatus.streaming ||
          item.status.known == ItemStatus.pending),
);

/// The shells of [ref] replaced by [items].
ShellChanged openCodeShellsChanged(
  SessionRef ref,
  List<ShellWork> items, {
  required String nativeType,
  required String sourceVersion,
  required StreamPosition position,
  required DateTime receivedAt,
}) => ShellChanged(
  meta: EventMeta(
    owner: SessionOwner(ref),
    position: position,
    receivedAt: receivedAt,
    source: SourceProvenance(
      harness: ref.harnessRef,
      version: sourceVersion,
      nativeType: nativeType,
      durability: const OpenValue.known(Durability.ephemeral),
    ),
  ),
  items: items,
);

/// The shell a lifecycle frame is about, or null.
String? openCodeShellFrameId(Map<String, Object?> value) {
  final data = value['data'];
  if (data is! Map<String, Object?>) return null;
  final info = data['info'];
  final id = value['type'] == 'shell.created'
      ? (info is Map<String, Object?> ? info['id'] : null)
      : data['id'];
  return id is String && id.isNotEmpty ? id : null;
}

/// The session a frame's [data] names, or null.
String? openCodeFrameSession(Object? data) {
  if (data is! Map<String, Object?>) return null;
  final form = data['form'];
  final session =
      data['sessionID'] ??
      (form is Map<String, Object?> ? form['sessionID'] : null);
  return session is String && session.isNotEmpty ? session : null;
}
