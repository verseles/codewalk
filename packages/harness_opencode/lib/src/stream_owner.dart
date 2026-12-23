import 'dart:async';
import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_net/codewalk_net.dart';

import 'event_projection.dart';
import 'goal_client.dart';
import 'session_projection.dart';
import 'session_reader.dart';
import 'shell_client.dart';
import 'shell_observation.dart';
import 'stream_owner_children.dart';
import 'stream_owner_family.dart';
import 'stream_owner_updates.dart';
import 'stream_owner_watch.dart';

export 'stream_owner_updates.dart';

const _maxHeldShellTerminals = 64;
const _maxTrackedShellLocations = 512;

const _retryable = {
  OpenCodeSessionReadFailure.unavailable,
  OpenCodeSessionReadFailure.timeout,
  OpenCodeSessionReadFailure.connection,
  OpenCodeSessionReadFailure.rateLimited,
};

/// How long a read waits in place for what the endpoint asked; longer waits
/// set the session aside instead of holding its place.
const _maxInlineWait = Duration(seconds: 10);

/// The single consumer of `GET /api/event` for one OpenCode 2.0.22 harness.
///
/// Each connection generation is released at once, and every watched session
/// catches up by itself (#567): its own read start, its snapshot, then the
/// frames that arrived meanwhile, in order, through [projectOpenCodeEvent]
/// into the [SessionStore]. Only then is its state published, so a live state
/// never shows what a later frame already settled. A session whose read has
/// not started keeps no frames: that read covers them. Stream positions use
/// the generation as epoch and count every frame after the connection frame,
/// so a snapshot's read barriers order it against the frames around it.
///
/// Repair requests from the reducer, and frames a producer rejects, coalesce
/// into one bounded re-hydration per session; a session whose hydration keeps
/// failing is set aside (disconnected, frames skipped), and read again later
/// by itself when the failure was a passing one (#482). A session the server
/// reports missing is evicted. Disconnects mark every watched session;
/// reconnecting is the transport's job.
final class OpenCodeStreamOwner {
  OpenCodeStreamOwner({
    required this.connection,
    required this.reader,
    required this.store,
    required this.harness,
    required this.sourceVersion,
    DateTime Function()? now,
    Future<void> Function(Duration delay)? delay,
    this.maxHydrationAttempts = 3,
    this.maxRepairs = 3,
    this.maxHeldFrames = 4096,
    this.maxHeldBytes = 32 * 1024 * 1024,
    this.observeChildren = false,
    this.observeShells = false,
    this.observeGoals = false,
    this.maxChildren = 64,
    this.hydrationWorkers = 2,
    Timer Function(Duration delay, void Function() run)? schedule,
  }) : _now = now ?? DateTime.now,
       _delay = delay ?? Future<void>.delayed,
       _customDelay = delay,
       _schedule = schedule ?? Timer.new,
       streamId = 'opencode:/api/event:${harness.storageKey}' {
    if (maxHydrationAttempts <= 0 ||
        maxRepairs < 0 ||
        maxHeldFrames <= 0 ||
        maxHeldBytes <= 0 ||
        maxChildren <= 0 ||
        hydrationWorkers <= 0) {
      throw ArgumentError('Stream owner limits must be positive.');
    }
  }

  final RecoveringSseConnection connection;
  final OpenCodeSessionReader reader;
  final SessionStore store;
  final HarnessRef harness;
  final String sourceVersion;
  final int maxHydrationAttempts;
  final int maxRepairs;

  /// Frames kept for one session while it is first read.
  final int maxHeldFrames;

  /// The size of the frames kept for all the sessions being read.
  final int maxHeldBytes;

  /// How many watched sessions catch up at once (#562). The shown one never
  /// waits for a place among them (#567).
  final int hydrationWorkers;

  /// The session a screen shows: it catches up first.
  SessionRef? _foreground;

  /// Puts [ref] first among the sessions still to catch up; best effort.
  void prioritize(SessionRef ref) {
    if (ref.harnessRef != harness) return;
    _foreground = ref;
    _pump();
  }

  /// [ref] is no longer shown; a later screen's choice is kept.
  void deprioritize(SessionRef ref) {
    if (_foreground == ref) _foreground = null;
  }

  /// Projects the permission requests of each watched session's sub-agents,
  /// at any depth (#679), into that session, owned by the sub-agent with the
  /// session as origin (ADR-059 §6), and counts its running direct children as
  /// its work. Sub-agents are never watched for this.
  final bool observeChildren;

  /// Projects harness-observed shell processes (`/api/shell` + `shell.*` SSE)
  /// into `SessionState.shells`, isolated from subagent `work`.
  final bool observeShells;

  /// Reads each watched session's goal beside its hydration (#641).
  final bool observeGoals;

  /// Children followed per watched parent; later ones are ignored.
  final int maxChildren;
  final String streamId;
  final DateTime Function() _now;
  final Future<void> Function(Duration) _delay;
  final Future<void> Function(Duration)? _customDelay;
  final Timer Function(Duration, void Function()) _schedule;

  final _updates = StreamController<OpenCodeStreamUpdate>.broadcast();
  final _catalogChanges = StreamController<OpenCodeCatalogChange>.broadcast();
  final _locationCatalogs = StreamController<String>.broadcast();
  final _watched = <SessionRef, OpenCodeWatch>{};
  final _children = <SessionRef, Set<SessionRef>>{};
  late final _family = OpenCodeFamily(
    reader,
    followed: (top) => _children[top],
    schedule: _schedule,
  );

  /// Those whose place is being read because they asked.
  final _placing = <SessionRef>{};
  final _shellLocations = <String, String>{};
  StreamSubscription<SseRecoveryUpdate>? _subscription;
  ConnectionKind? _connectionKind;
  int? _generation;

  /// The first reads in progress on this generation.
  int _reading = 0;
  int _heldBytes = 0;

  /// The frame being routed.
  SseFrame? _frame;

  /// What the session replaying its held frames would have published.
  ({
    SessionRef ref,
    List<ReducerEffect> effects,
    List<OpenCodeStreamUpdate> later,
  })?
  _replaying;
  bool _woke = false;
  bool _closed = false;
  int _seq = 0;

  Stream<OpenCodeStreamUpdate> get updates => _updates.stream;

  /// The connection state of the stream, for a subscriber that arrives after
  /// the owner already reported one. A per-session update never changes it.
  ConnectionKind? get connectionKind => _connectionKind;

  /// The session lifecycle changes of every session of this harness, watched
  /// or not. The catalog listens here so the list can follow a session that
  /// starts, is renamed, is deleted or is moved elsewhere.
  Stream<OpenCodeCatalogChange> get catalogChanges => _catalogChanges.stream;

  /// The directories whose model, agent or provider catalog changed, as the
  /// endpoint reports them. A report without a location names none, as the
  /// official client ignores it.
  Stream<String> get locationCatalogChanges => _locationCatalogs.stream;

  Iterable<SessionRef> get watched => List.unmodifiable(_watched.keys);

  /// The sub-agents whose requests [parent] shows: its direct children and the
  /// deeper ones that asked.
  Set<SessionRef> childrenOf(SessionRef parent) =>
      Set.unmodifiable({...?_children[parent], ..._family.askersOf(parent)});

  /// `[from, ..., top]` when the server proved that [from] is below [top].
  List<SessionRef>? pathTo(SessionRef from, SessionRef top) =>
      _family.path(from, top);

  /// The parent the server gave [ref]; [knownRoot] tells null from unknown.
  SessionRef? knownParent(SessionRef ref) => _family.parentOf(ref);
  bool knownRoot(SessionRef ref) => _family.isRoot(ref);

  /// One coalesced re-read of [ref], for example after a reply was refused
  /// because someone else answered first. Does not consume the error repair
  /// budget.
  void refresh(SessionRef ref) => _refresh(ref);

  /// Reads [ref]'s goal, best effort: an event meanwhile wins over it.
  Future<void> refreshGoal(SessionRef ref) async {
    final (generation, watch) = (_generation, _watched[ref]);
    if (!observeGoals || generation == null || watch == null || _closed) return;
    final event = await readOpenCodeGoal(
      reader.transport,
      ref,
      directory: store.peek(ref)?.info?.project?.canonicalDirectory,
      sourceVersion: sourceVersion,
      position: _position(++_seq),
      now: _now,
      cancellation: watch.startGoalRead(),
    );
    if (event == null || !_current(ref, watch, generation)) return;
    if (!watch.ready || watch.hydrating || store.peek(ref) == null) return;
    final result = store.apply(ref, event);
    _emit(OpenCodeSessionUpdated(ref, result.state, result.effects));
  }

  /// Adapter-private verified directory for [shellId], retained from its
  /// `shell.created` frame or `listRunning` response for per-shell routing.
  String? shellDirectoryOf(String shellId) => _shellLocations[shellId];

  void _recordShellLocation(String shellId, String directory) {
    _shellLocations.remove(shellId);
    _shellLocations[shellId] = directory;
    while (_shellLocations.length > _maxTrackedShellLocations) {
      _shellLocations.remove(_shellLocations.keys.first);
    }
  }

  void _recordShellLocations(Map<String, String> entries) =>
      entries.forEach(_recordShellLocation);

  /// One coalesced shell-only refresh of [ref]'s running/reconciled shells,
  /// without re-hydrating timeline or sub-agent collections.
  ///
  /// Preserves any live shell lifecycle mutations (`shell.created`,
  /// `shell.exited`, `shell.deleted`, or `dropShell`) that arrived while the
  /// HTTP reconciliation was in flight so stale responses can never erase
  /// newly created shells or resurrect stopped/deleted ones.
  Future<void> refreshShells(SessionRef ref) async {
    final generation = _generation;
    final watch = _watched[ref];
    if (!observeShells ||
        _closed ||
        generation == null ||
        watch == null ||
        !watch.ready ||
        watch.stalled ||
        watch.hydrating ||
        watch.shellsRefreshing) {
      return;
    }
    watch
      ..shellsRefreshing = true
      ..shellsRefreshInvalidated = false
      ..mutatedShellIdsWhileRefreshing.clear();
    final refreshStartSeq = _seq;
    final cancellation = RequestCancellation();
    watch.shellsCancellation = cancellation;
    try {
      final state = store.read(ref);
      if (state == null) return;
      final reconciled =
          await OpenCodeShellClient(
            reader.transport,
            harness: harness,
            connectedVersion: sourceVersion,
            deadline: reader.deadline,
          ).reconcileHydration(
            session: ref,
            directory: state.info?.project?.canonicalDirectory,
            residentShells: state.shells,
            knownLocations: Map.of(_shellLocations),
            cancellation: cancellation,
          );
      if (!_current(ref, watch, generation) ||
          watch.stalled ||
          watch.hydrating ||
          watch.shellsRefreshInvalidated) {
        return;
      }
      final mutated = Set<String>.of(watch.mutatedShellIdsWhileRefreshing);
      for (final entry in reconciled.locations.entries) {
        if (!mutated.contains(entry.key)) {
          _recordShellLocation(entry.key, entry.value);
        }
      }
      final latest = store.read(ref);
      if (latest == null) return;
      final incoming = <ShellWork>[
        for (final item in reconciled.shells)
          if (!mutated.contains(item.id)) item,
        for (final item in latest.shells)
          if (mutated.contains(item.id)) item,
      ];
      final merged = mergeShellObservations(
        latest.shells,
        incoming,
        maxObservations: latest.limits.maxObservations,
      );
      final result = store.apply(
        ref,
        openCodeShellsChanged(
          ref,
          merged,
          nativeType: 'shell.list',
          sourceVersion: sourceVersion,
          position: _position(++_seq),
          receivedAt: _now(),
        ),
      );
      _emit(OpenCodeSessionUpdated(ref, result.state, result.effects));
      _handle(ref, result.effects);
      // Replay any shell.exited/deleted frames that arrived while refreshing
      // for shell IDs newly discovered by this response.
      if (watch.heldShellTerminals.isNotEmpty) {
        final pending = List.of(watch.heldShellTerminals);
        watch.heldShellTerminals.clear();
        for (final (seq, value, shellId) in pending) {
          if (!_current(ref, watch, generation) || watch.stalled) break;
          if (seq <= refreshStartSeq) continue;
          if (store.read(ref)?.shells.any((s) => s.id == shellId) ?? false) {
            _apply(ref, value, ++_seq);
            if (value['type'] == 'shell.deleted') {
              _shellLocations.remove(shellId);
            }
          }
        }
      }
    } on OpenCodeSessionReadException {
      // Shell refresh is best-effort and never degrades the live session.
    } finally {
      if (identical(watch.shellsCancellation, cancellation)) {
        watch.shellsCancellation = null;
      }
      watch
        ..shellsRefreshing = false
        ..heldShellTerminals.clear()
        ..mutatedShellIdsWhileRefreshing.clear();
    }
  }

  /// Drops [shellId] locally from [ref]'s resident shell set (e.g. after a
  /// deliberate stop returned 404/204), guarded against disconnected or
  /// hydrating watches so it never emits a null epoch or races a snapshot.
  void dropShell(SessionRef ref, String shellId) {
    if (_closed || _generation == null) return;
    final watch = _watched[ref];
    if (watch == null || watch.stalled) return;
    _shellLocations.remove(shellId);
    if (watch.shellsRefreshing) {
      watch.mutatedShellIdsWhileRefreshing.add(shellId);
    }
    if (watch.waiting) return;
    if (!watch.ready || watch.hydrating) {
      watch.dirty = true;
      return;
    }
    final state = store.read(ref);
    if (state == null || !state.shells.any((s) => s.id == shellId)) return;
    final result = store.apply(
      ref,
      openCodeShellsChanged(
        ref,
        [
          for (final shell in state.shells)
            if (shell.id != shellId) shell,
        ],
        nativeType: 'shell.deleted',
        sourceVersion: sourceVersion,
        position: _position(++_seq),
        receivedAt: _now(),
      ),
    );
    _emit(OpenCodeSessionUpdated(ref, result.state, result.effects));
    _handle(ref, result.effects);
  }

  /// The page size of hydration and of every older page: the history cursor
  /// encodes it, so a continuation must use the same one. Matches the official
  /// OpenCode Web/TUI default (`20`).
  static const historyPageLimit = 20;

  /// Whether [loadOlderHistory] would read: the session is current, an older
  /// cursor exists, the window has room and was never trimmed in front.
  bool canLoadOlderHistory(SessionRef ref) {
    final watch = _watched[ref];
    if (_closed ||
        _generation == null ||
        watch == null ||
        !watch.ready ||
        watch.stalled ||
        watch.hydrating ||
        watch.olderCancellation != null) {
      return false;
    }
    final state = store.read(ref);
    if (state == null || state.nextHistoryCursor == null) return false;
    return state.timeline.length < state.limits.maxItems &&
        !olderHistoryTrimmed(ref);
  }

  /// Whether the window of [ref] lost rows in front of the oldest one a read
  /// put in it: those rows are known to exist and are no longer resident,
  /// whatever the cursor says.
  bool olderHistoryTrimmed(SessionRef ref) {
    final watch = _watched[ref];
    if (watch == null) return false;
    _noteTrim(ref, watch);
    return watch.trimmed;
  }

  void _noteTrim(SessionRef ref, OpenCodeWatch watch) {
    if (watch.trimmed) return;
    final covered = watch.oldestCovered;
    final first = store.read(ref)?.timeline.firstOrNull;
    if (covered != null && first != null && first.id != covered) {
      watch.trimmed = true;
    }
  }

  /// Reads the next older page of [ref] and prepends it to the window as a
  /// partial timeline snapshot, so live frames and history share the
  /// reducer's ordering. True when a page was applied; false when nothing was
  /// read or the result was dropped because the session moved on. A read
  /// failure is rethrown; it never changes the window or the cursor.
  Future<bool> loadOlderHistory(SessionRef ref) async {
    if (!canLoadOlderHistory(ref)) return false;
    final watch = _watched[ref]!;
    final generation = _generation!;
    final cursor = store.read(ref)!.nextHistoryCursor!;
    final cancellation = RequestCancellation();
    watch.olderCancellation = cancellation;
    try {
      final readStart = _position(_seq);
      final started = _now();
      final page = await reader.readHistory(
        ref,
        sourceVersion: sourceVersion,
        limit: historyPageLimit,
        cursor: cursor.value,
        cancellation: cancellation,
      );
      final completed = _now();
      if (!_current(ref, watch, generation) || cancellation.isCancelled) {
        return false;
      }
      final result = store.applySnapshot(
        ref,
        openCodeOlderSnapshot(
          ref,
          page.items,
          next: page.nextCursor,
          generation: '$generation',
          sourceVersion: sourceVersion,
          readStart: readStart,
          started: started,
          completed: completed,
        ),
      );
      if (page.items.isNotEmpty) watch.oldestCovered = page.items.first.id;
      _noteTrim(ref, watch);
      _emit(OpenCodeSessionUpdated(ref, result.state, result.effects));
      _handle(ref, result.effects);
      final plan = openCodeOlderPlan(
        result.state,
        sourceVersion: sourceVersion,
        position: () => _position(++_seq),
        now: _now,
      );
      if (plan != null) {
        final filled = store.apply(ref, plan);
        _emit(OpenCodeSessionUpdated(ref, filled.state, filled.effects));
        _handle(ref, filled.effects);
      }
      return true;
    } on OpenCodeSessionReadException catch (error) {
      if (!_current(ref, watch, generation) ||
          error.failure == OpenCodeSessionReadFailure.cancelled) {
        return false;
      }
      rethrow;
    } finally {
      if (identical(watch.olderCancellation, cancellation)) {
        watch.olderCancellation = null;
      }
    }
  }

  bool _adopt(SessionRef parent, Iterable<SessionRef> children) {
    final before = _children[parent] ?? const {};
    _reconcileChildren(parent, [...children, ...before]);
    final after = _children[parent]!;
    return after.length != before.length || !after.containsAll(before);
  }

  void _reconcileChildren(SessionRef parent, Iterable<SessionRef> listed) {
    _children[parent] = openCodeFollowedChildren(
      parent: parent,
      state: store.read(parent),
      known: _children[parent] ?? const {},
      listed: listed,
      limit: maxChildren,
    );
  }

  void start() {
    if (_closed || _subscription != null) return;
    _subscription = connection.updates.listen(_onUpdate);
  }

  /// Opens [ref] in the store and keeps it hydrated; remote work is untouched.
  /// Refused (false) when the store could not keep every watched session,
  /// since its LRU would silently evict one of them.
  bool watch(SessionRef ref) {
    if (_closed || ref.harnessRef != harness) return false;
    if (_watched.containsKey(ref)) return true;
    if (_watched.length >= store.maxSessions) return false;
    store.open(ref);
    _watched[ref] = OpenCodeWatch();
    _pump();
    return true;
  }

  /// Forgets [ref] locally; it never interrupts remote execution.
  void unwatch(SessionRef ref) {
    deprioritize(ref);
    final watch = _watched.remove(ref);
    if (watch == null) return;
    _children.remove(ref);
    _family.forget(ref);
    _clearHeld(watch);
    watch.cancelWork();
    store.close(ref);
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _foreground = null;
    for (final watch in _watched.values) {
      watch.cancelWork();
    }
    _family.close();
    await _subscription?.cancel();
    await _updates.close();
    await _catalogChanges.close();
    await _locationCatalogs.close();
  }

  StreamPosition _position(int seq) => StreamPosition(
    id: streamId,
    epoch: '$_generation',
    seq: BigInt.from(seq),
  );

  void _emit(OpenCodeStreamUpdate update) {
    if (_closed) return;
    if (_replaying case final replay?) {
      switch (update) {
        case OpenCodeSessionUpdated(:final ref, :final effects)
            when ref == replay.ref:
          replay.effects.addAll(effects);
          return;
        case OpenCodeSessionRulesUpdated(:final ref) when ref == replay.ref:
          replay.later.add(update);
          return;
        default:
      }
    }
    if (update case OpenCodeConnectionUpdated(:final kind, :final session)) {
      // A per-session update is not a stream update: the stream stays live
      // while one watched session is degraded.
      if (session == null) _connectionKind = kind;
    }
    _updates.add(update);
  }

  void _emitLocationCatalog(Map<String, Object?> value) {
    if (_closed || _locationCatalogs.isClosed) return;
    // Lazy: almost no frame is about a catalog.
    openCodeLocationCatalogDirectories(
      value,
      _watched.keys
          .map((ref) => store.peek(ref)?.info?.project?.canonicalDirectory)
          .nonNulls,
    ).forEach(_locationCatalogs.add);
  }

  void _emitCatalogChange(Object? type) {
    if (_closed) return;
    final change = openCodeCatalogChangeOf(type);
    if (change == null || _catalogChanges.isClosed) return;
    _catalogChanges.add(change);
  }

  void _onUpdate(SseRecoveryUpdate update) {
    if (_closed) return;
    switch (update) {
      case SseConnected(:final generation, :final firstFrame):
        _onConnected(generation, firstFrame);
      case SseBatch(:final generation, :final frames):
        if (generation != _generation) return;
        for (final frame in frames) {
          _onFrame(frame);
        }
      case SseDisconnected(:final generation, :final failure, :final terminal):
        // An attempt that failed before connecting never had a generation
        // here; its terminal end still stops the stream.
        if (generation != _generation && !(terminal && _generation == null)) {
          return;
        }
        _onDisconnected(failure, terminal);
    }
  }

  void _onConnected(int generation, SseFrame? first) {
    for (final watch in _watched.values) {
      watch.cancelWork();
      _clearHeld(watch);
    }
    if (first == null || !openCodeServerConnected(first)) {
      _generation = null;
      _emit(
        const OpenCodeConnectionUpdated(
          ConnectionKind.incompatible,
          failure: OpenCodeStreamFailure.malformedControl,
        ),
      );
      return;
    }
    _generation = generation;
    _woke = false;
    _seq = 0;
    _reading = 0;
    // Fresh per-generation bookkeeping: work left over from an older
    // generation sees a different watch and stops touching this one.
    for (final MapEntry(key: ref, value: old) in _watched.entries.toList()) {
      _watched[ref] = OpenCodeWatch();
      // Nothing read before this connection counts as current on it, also a
      // state published before a repair that was still reading.
      if (old.ready) {
        final state = store.disconnected(ref);
        if (state != null) _emit(OpenCodeSessionUpdated(ref, state, const []));
      }
    }
    connection.releaseGeneration(generation);
    _emit(const OpenCodeConnectionUpdated(ConnectionKind.live));
    _pump();
  }

  /// Starts the first reads that are due: the shown session at once, the
  /// others as places free up.
  void _pump() {
    if (_closed || _generation == null) return;
    final shown = _foreground;
    if (_watched[shown]?.waiting ?? false) {
      unawaited(_catchUp(shown!, _generation!));
    }
    while (_reading < hydrationWorkers) {
      final next = _watched.entries.where((e) => e.value.waiting).firstOrNull;
      if (next == null) return;
      unawaited(_catchUp(next.key, _generation!));
    }
  }

  Future<void> _catchUp(SessionRef ref, int generation) async {
    _reading++;
    await _read(ref);
    if (_generation != generation) return;
    _reading--;
    _pump();
  }

  /// [_hydrate], where a failure no read reports (a reducer or store error,
  /// even while replaying held frames) sets that same watch aside; a replaced
  /// watch is left alone.
  Future<void> _read(SessionRef ref) async {
    final watch = _watched[ref];
    final generation = _generation;
    if (watch == null || generation == null) return;
    try {
      await _hydrate(ref);
    } on Object {
      if (_current(ref, watch, generation)) _setAside(ref, watch);
    }
  }

  void _clearHeld(OpenCodeWatch watch) {
    _heldBytes -= watch.heldBytes;
    watch
      ..heldBytes = 0
      ..held.clear()
      ..heldShellTerminals.clear();
  }

  /// Hydrates one session with bounded retries; stale results are dropped.
  Future<void> _hydrate(SessionRef ref) async {
    final watch = _watched[ref];
    final generation = _generation;
    if (watch == null || generation == null || watch.hydrating) return;
    watch
      ..hydrating = true
      ..shellsRefreshInvalidated = true
      ..shellsCancellation?.cancel()
      // A re-hydration replaces the window; an older page read before it
      // would land on the new one.
      ..olderCancellation?.cancel();
    try {
      for (var attempt = 1; ; attempt++) {
        final cancellation = RequestCancellation();
        watch.cancellation = cancellation;
        final readStart = _position(_seq);
        // What arrived before this read started is covered by it.
        _clearHeld(watch);
        // A shared store may have evicted it; watching keeps it open.
        if (store.peek(ref) == null) store.open(ref);
        store.startHydration(
          ref,
          generation: '$generation',
          readStart: readStart,
        );
        try {
          List<SessionSummary>? childSummaries;
          if (observeChildren) {
            // Installed before the children's pending reads, so frames that
            // arrive meanwhile are held and replayed in order.
            try {
              childSummaries = await reader.listChildSummaries(
                ref,
                cancellation: cancellation,
              );
            } on OpenCodeSessionReadException catch (error) {
              if (error.failure == OpenCodeSessionReadFailure.cancelled) {
                rethrow;
              }
              // Failure to discover children does not make the parent unreadable.
              // Refresh followed records individually instead of losing their outcomes.
              childSummaries = const [];
            }
            if (!_current(ref, watch, generation) || watch.stalled) return;
            for (final child in childSummaries) {
              _family.learn(child.info.ref, ref);
            }
            _reconcileChildren(ref, childSummaries.map((s) => s.info.ref));
          }
          final followed = observeChildren
              ? Set<SessionRef>.of(_children[ref] ?? const <SessionRef>{})
              : const <SessionRef>{};
          // The deeper sub-agents known to ask, unless one between is gone.
          final deeper = {
            ...watch.deeper,
            if (store.read(ref) case final state?)
              ...openCodeAskingBelow(state),
          }.difference(followed)..removeWhere((at) => pathTo(at, ref) == null);
          // Beside the other reads: a worktree sub-agent asks in its own
          // folder, the others in the conversation's.
          final folders = openCodeFolders([
            store.peek(ref)?.info,
            ...?childSummaries?.map((child) => child.info),
          ]);
          final askers = followed.isEmpty
              ? Future.value(deeper)
              : _family.askingBelow(
                  ref,
                  folders,
                  also: deeper,
                  attempt: cancellation,
                );
          final shellLocations = <String, String>{};
          final snapshot = await reader.hydrateSession(
            ref,
            hydrationGeneration: '$generation',
            readStart: readStart,
            sourceVersion: sourceVersion,
            historyLimit: historyPageLimit,
            now: _now,
            cancellation: cancellation,
            children: followed,
            childSummaries: childSummaries,
            askers: askers,
            residentInteractions: store.read(ref)?.interactions ?? const [],
            observeShells: observeShells,
            residentShells: store.read(ref)?.shells ?? const [],
            knownShellLocations: Map.of(_shellLocations),
            // Kept for this attempt: a read another worker overtook, or an
            // older generation, records nothing.
            onShellLocations: shellLocations.addAll,
          );
          if (!_current(ref, watch, generation) || watch.stalled) return;
          if (observeChildren) {
            _family.learn(ref, snapshot.info?.value.lineage.parent);
            watch.dirty |=
                followed.isNotEmpty &&
                openCodeFolderUnread(snapshot.info?.value, folders);
            // Who decides for a sub-agent is above it, known before its
            // requests are (#679).
            if (_family.unknownAbove(ref) != null) {
              await _family.placeWithin(ref, cancellation);
              if (!_current(ref, watch, generation) || watch.stalled) return;
            }
          }
          _recordShellLocations(shellLocations);
          final priorState = store.read(ref);
          final reconciled = openCodeReconcileTailSnapshot(
            priorState,
            snapshot,
          );
          final result = store.applySnapshot(ref, reconciled.snapshot);
          // Evicted by another user of a shared store during the read: the
          // snapshot was not stored, so read again into a reopened state.
          if (result.effects.any(
            (e) => e is Rehydrate && e.reason == 'sessionNotOpen',
          )) {
            if (attempt < maxHydrationAttempts) continue;
            _setAside(ref, watch);
            return;
          }
          watch
            ..ready = true
            ..stalled = false
            ..deeper.removeAll(deeper);
          for (final asker in openCodeAskingBelow(result.state)) {
            _family.asked(ref, asker);
          }
          if (reconciled.preservedPrefix) {
            watch.oldestCovered ??= priorState?.timeline.firstOrNull?.id;
          } else {
            watch
              ..oldestCovered = snapshot.timeline?.values.firstOrNull?.id
              ..trimmed = false;
          }
          if (snapshot.shells != null) watch.shellsRetried = false;
          _noteTrim(ref, watch);
          final held = List.of(watch.held);
          final heldTerminals = List.of(watch.heldShellTerminals);
          _clearHeld(watch);
          final replay = (
            ref: ref,
            effects: [...result.effects],
            later: <OpenCodeStreamUpdate>[],
          );
          _replaying = replay;
          try {
            // Replay both held queues in strict ascending seq order so shell
            // exits/deletions interleaved with session frames are never dropped
            // as out-of-order by the reducer.
            var hIdx = 0;
            var tIdx = 0;
            while (hIdx < held.length || tIdx < heldTerminals.length) {
              if (!_current(ref, watch, generation)) return;
              final takeHeld =
                  tIdx >= heldTerminals.length ||
                  (hIdx < held.length &&
                      held[hIdx].$1 <= heldTerminals[tIdx].$1);
              if (takeHeld) {
                final (seq, value, child) = held[hIdx++];
                child == null
                    ? _apply(ref, value, seq)
                    : _applyChild(ref, child, value, seq);
              } else {
                final (seq, value, shellId) = heldTerminals[tIdx++];
                if (store.read(ref)?.shells.any((s) => s.id == shellId) ??
                    false) {
                  _apply(ref, value, seq);
                  if (value['type'] == 'shell.deleted') {
                    _shellLocations.remove(shellId);
                  }
                }
              }
            }
          } finally {
            _replaying = null;
          }
          // One update for the snapshot and its replay. A frame that could not
          // be read, replayed or during the read, leaves the state unproven:
          // the repair it asked for publishes instead.
          final caughtUp = store.read(ref);
          if (caughtUp != null && !watch.dirtyIsRepair) {
            _emit(OpenCodeSessionUpdated(ref, caughtUp, replay.effects));
          }
          replay.later.forEach(_emit);
          if (observeShells &&
              snapshot.shells == null &&
              !watch.shellsRetried) {
            watch.shellsRetried = true;
            unawaited(_retryShellsOnce(ref, watch, generation));
          }
          final current = store.read(ref);
          if (current != null && followed.isNotEmpty) {
            final resident = openCodeShownBelow(current);
            // A missing record frees its slot only after newer events replay.
            // Children adopted after this read began belong to the next repair.
            _children[ref]?.removeWhere(
              (child) => followed.contains(child) && !resident.contains(child),
            );
          }
          final hadRepairEffects = openCodeEffectsRequestRepair(result.effects);
          _handle(ref, result.effects);
          if (!hadRepairEffects && !watch.dirtyIsRepair && !watch.stalled) {
            watch.lastHealthyHydrationAt ??= _now();
            watch.resumes = 0;
          }
          unawaited(refreshGoal(ref));
          return;
        } on OpenCodeSessionReadException catch (error) {
          if (!_current(ref, watch, generation) ||
              watch.stalled ||
              error.failure == OpenCodeSessionReadFailure.cancelled) {
            return;
          }
          if (error.failure == OpenCodeSessionReadFailure.notFound) {
            _evict(ref);
            return;
          }
          final passing = _retryable.contains(error.failure);
          final hint = error.retryAfter;
          final asked = hint?.at?.difference(_now()) ?? Duration.zero;
          if (passing &&
              attempt < maxHydrationAttempts &&
              !(hint?.deferred ?? false) &&
              asked <= _maxInlineWait) {
            final step = Duration(seconds: 1 << (attempt - 1));
            await _delay(asked > step ? asked : step);
            if (!_current(ref, watch, generation) || watch.stalled) return;
            continue;
          }
          _setAside(
            ref,
            watch,
            resumeIn: passing
                ? openCodeResumeDelay(
                    resumes: watch.resumes,
                    now: _now(),
                    rateLimited:
                        error.failure == OpenCodeSessionReadFailure.rateLimited,
                    hint: hint,
                  )
                : null,
          );
          return;
        }
      }
    } finally {
      watch.hydrating = false;
      watch.cancellation = null;
      if (watch.dirty && _current(ref, watch, generation)) {
        final isRepair = watch.dirtyIsRepair;
        watch
          ..dirty = false
          ..dirtyIsRepair = false;
        if (isRepair) {
          _repair(ref);
        } else {
          _refresh(ref);
        }
      }
    }
  }

  bool _current(SessionRef ref, OpenCodeWatch watch, int generation) =>
      !_closed && _generation == generation && identical(_watched[ref], watch);

  Future<void> _retryShellsOnce(
    SessionRef ref,
    OpenCodeWatch watch,
    int generation,
  ) async {
    if (_customDelay != null) {
      await _customDelay(const Duration(seconds: 1));
      if (!_current(ref, watch, generation) || watch.stalled) return;
      await refreshShells(ref);
      return;
    }
    watch.shellsRetryTimer?.cancel();
    watch.shellsRetryTimer = Timer(const Duration(seconds: 1), () {
      watch.shellsRetryTimer = null;
      if (!_current(ref, watch, generation) || watch.stalled) return;
      unawaited(refreshShells(ref));
    });
  }

  /// Stops following [ref] on this generation until it is watched anew, or
  /// reads it again after [resumeIn].
  void _setAside(SessionRef ref, OpenCodeWatch watch, {Duration? resumeIn}) {
    watch.cancelWork();
    _clearHeld(watch);
    watch
      ..ready = false
      ..stalled = true;
    final state = store.disconnected(ref);
    if (state != null) _emit(OpenCodeSessionUpdated(ref, state, const []));
    _emit(
      OpenCodeConnectionUpdated(
        ConnectionKind.degraded,
        failure: OpenCodeStreamFailure.hydrationExhausted,
        session: ref,
      ),
    );
    final generation = _generation;
    if (resumeIn == null || generation == null) return;
    watch.resumeTimer = _schedule(resumeIn, () {
      if (!_current(ref, watch, generation) || !watch.stalled) return;
      watch
        ..stalled = false
        ..dirty = false
        ..dirtyIsRepair = false
        ..resumes += 1;
      _emit(OpenCodeConnectionUpdated(ConnectionKind.hydrating, session: ref));
      _pump();
    });
  }

  void _evict(SessionRef ref) {
    deprioritize(ref);
    _children.remove(ref);
    _family.forget(ref);
    final watch = _watched.remove(ref);
    if (watch != null) {
      watch.cancelWork();
      _clearHeld(watch);
    }
    store.close(ref);
    _emit(OpenCodeSessionEvicted(ref));
  }

  /// One coalesced routine re-hydration (child adoption/deletion or explicit
  /// refresh) that never consumes the error repair budget.
  void _refresh(SessionRef ref) {
    final watch = _watched[ref];
    if (watch == null || watch.stalled) return;
    if (watch.waiting) return _pump();
    if (watch.hydrating) {
      watch.dirty = true;
      return;
    }
    unawaited(_read(ref));
  }

  /// One coalesced, bounded error re-hydration on the current generation.
  /// Restores the repair budget after [openCodeRepairCooldown] of healthy
  /// operation so long-lived sessions survive isolated hiccups while rapid
  /// failure loops still trip [maxRepairs].
  void _repair(SessionRef ref) {
    final watch = _watched[ref];
    if (watch == null || watch.stalled) return;
    if (watch.waiting) return _pump();
    if (watch.hydrating) {
      watch
        ..dirty = true
        ..dirtyIsRepair = true;
      return;
    }
    final healthyAt = watch.lastHealthyHydrationAt;
    if (watch.repairs > 0 &&
        healthyAt != null &&
        _now().difference(healthyAt) >= openCodeRepairCooldown) {
      watch.repairs = 0;
    }
    watch.lastHealthyHydrationAt = null;
    if (watch.repairs >= maxRepairs) {
      _setAside(ref, watch);
      return;
    }
    watch.repairs++;
    unawaited(_read(ref));
  }

  /// [ref] was lost from a shared store: never drop frames silently, re-read.
  void _lost(SessionRef ref) {
    _repair(ref);
    _watched[ref]?.ready = false;
  }

  void _onFrame(SseFrame frame) {
    final seq = ++_seq;
    _frame = frame;
    final Object? value;
    try {
      value = jsonDecode(frame.data);
    } on FormatException {
      return;
    }
    if (value is! Map<String, Object?>) return;
    // The catalog observes the lifecycle of every session, watched or not.
    // The signal carries only the kind, and it is emitted before every
    // filter, so a frame the child routing consumes or the watch filter
    // drops still reaches the list.
    _emitCatalogChange(value['type']);
    _emitLocationCatalog(value);
    if (observeShells && isOpenCodeShellLifecycleEvent(value['type'])) {
      _routeShell(value, seq);
      return;
    }
    final data = value['data'];
    final session = openCodeFrameSession(data);
    if (session == null) return;
    if (session == 'global') {
      final type = value['type'];
      if (type is String && type.startsWith('form.')) {
        for (final entry in _watched.entries) {
          if (!entry.value.stalled) {
            _hold(entry.key, entry.value, value, seq, null);
          }
        }
      }
      return;
    }
    final ref = SessionRef(harness.host, harness.harness, session);
    if (observeChildren && data is Map<String, Object?>) {
      _routeChild(ref, data, value, seq);
    }
    final watch = _watched[ref];
    if (watch == null || watch.stalled) return;
    _hold(ref, watch, value, seq, null);
  }

  /// Routes OpenCode ephemeral `shell.*` events (which omit top-level
  /// `data.sessionID`) to the matching watched session(s), validating IDs
  /// upfront and isolating pre-hydration terminal events from [maxHeldFrames].
  void _routeShell(Map<String, Object?> value, int seq) {
    final type = value['type'];
    final data = value['data'];
    if (data is! Map<String, Object?>) return;
    if (type == 'shell.created') {
      final info = data['info'];
      if (info is! Map<String, Object?>) return;
      final String shellId;
      try {
        shellId = openCodeShellId(info['id']);
      } on Object {
        return;
      }
      final sessionId = openCodeShellInfoSessionId(info);
      if (sessionId == null) return;
      final ref = SessionRef(harness.host, harness.harness, sessionId);
      final watch = _watched[ref];
      if (watch == null || watch.stalled) return;
      final dir = openCodeShellFrameDirectory(value);
      if (dir != null) _recordShellLocation(shellId, dir);
      _hold(ref, watch, value, seq, null);
      return;
    }
    final String shellId;
    try {
      shellId = openCodeShellId(data['id']);
    } on Object {
      return;
    }
    for (final entry in _watched.entries) {
      final watch = entry.value;
      if (watch.stalled) continue;
      if (!watch.ready) {
        if (!watch.hydrating) continue;
        if (watch.heldShellTerminals.length >= _maxHeldShellTerminals) {
          watch.heldShellTerminals.removeAt(0);
        }
        watch.heldShellTerminals.add((seq, value, shellId));
      } else if (store.read(entry.key)?.shells.any((s) => s.id == shellId) ??
          false) {
        _apply(entry.key, value, seq);
        if (type == 'shell.deleted') _shellLocations.remove(shellId);
      } else if (watch.shellsRefreshing) {
        if (watch.heldShellTerminals.length >= _maxHeldShellTerminals) {
          watch.heldShellTerminals.removeAt(0);
        }
        watch.heldShellTerminals.add((seq, value, shellId));
      }
    }
  }

  void _hold(
    SessionRef ref,
    OpenCodeWatch watch,
    Map<String, Object?> value,
    int seq,
    SessionRef? child,
  ) {
    if (!watch.ready) {
      if (!watch.hydrating ||
          (child == null && openCodeIsNoOpToolInputFrame(value))) {
        return;
      }
      final bytes = sseFrameBytes(_frame!);
      if (watch.held.length >= maxHeldFrames ||
          _heldBytes + bytes > maxHeldBytes) {
        final delay = openCodeResumeDelay(resumes: watch.resumes, now: _now());
        _setAside(ref, watch, resumeIn: delay);
        return;
      }
      watch.held.add((seq, value, child));
      watch.heldBytes += bytes;
      _heldBytes += bytes;
      return;
    }
    child == null
        ? _apply(ref, value, seq)
        : _applyChild(ref, child, value, seq);
  }

  /// Adopts a child created under a watched parent and forwards a child's
  /// human-request frames to every watched parent that follows it.
  void _routeChild(
    SessionRef ref,
    Map<String, Object?> data,
    Map<String, Object?> value,
    int seq,
  ) {
    final type = value['type'];
    if (type == 'session.created') {
      final parentId = data['parentID'];
      if (parentId is! String || parentId.isEmpty) return;
      try {
        openCodeSessionId(parentId);
        openCodeSessionId(ref.nativeId);
      } on Object {
        return;
      }
      final parent = SessionRef(harness.host, harness.harness, parentId);
      _family.learn(ref, parent);
      if (_watched.containsKey(parent) && _adopt(parent, [ref])) {
        _refresh(parent);
      }
      return;
    }
    if (type == 'session.deleted') {
      final above = _above(ref);
      for (final MapEntry(key: parent, value: known)
          in _children.entries.toList()) {
        if (!known.remove(ref)) continue;
        final watch = _watched[parent];
        // A read not started yet covers the deletion.
        if (watch == null || watch.stalled || watch.waiting) continue;
        final before = store.read(parent);
        final shown = before != null && openCodeShowsChild(before, ref);
        _hold(parent, watch, value, seq, ref);
        // A snapshot still in flight, first or repair, may have read the
        // child as running.
        if (shown || watch.hydrating) _refresh(parent);
      }
      for (final (top, watch) in above) {
        final state = store.read(top);
        if (watch.hydrating ||
            state != null && openCodeShowsChild(state, ref)) {
          _refresh(top);
        }
      }
      // What was below it is reached no more.
      _family.learn(ref, null);
      return;
    }
    if (type != 'permission.asked' &&
        type != 'permission.replied' &&
        type != 'form.created' &&
        type != 'form.replied' &&
        type != 'form.cancelled' &&
        !(type is String && type.startsWith('session.execution.'))) {
      return;
    }
    for (final MapEntry(key: parent, value: known)
        in _children.entries.toList()) {
      if (!known.contains(ref)) continue;
      final watch = _watched[parent];
      if (watch == null || watch.stalled) continue;
      _hold(parent, watch, value, seq, ref);
    }
    if (type is! String || type.startsWith('session.execution.')) return;
    for (final (top, watch) in _above(ref)) {
      _family.asked(top, ref);
      _hold(top, watch, value, seq, ref);
    }
    if (type != 'permission.asked' && type != 'form.created') return;
    if (_family.unknownAbove(ref) != null &&
        _children.values.any((children) => children.isNotEmpty)) {
      unawaited(_placeAsker(ref));
    }
  }

  /// The watched conversations [ref] is below without being a child they
  /// follow.
  List<(SessionRef, OpenCodeWatch)> _above(SessionRef ref) => [
    for (final MapEntry(key: top, value: watch) in _watched.entries)
      if (top != ref &&
          !watch.stalled &&
          !(_children[top]?.contains(ref) ?? false) &&
          _family.path(ref, top) != null)
        (top, watch),
  ];

  /// Finds the conversations above [ref], which asked from a place not known,
  /// and reads them again: its frame is late by then, and may be settled.
  Future<void> _placeAsker(SessionRef ref) async {
    final generation = _generation;
    if (!_placing.add(ref)) return;
    await _family.place(ref);
    _placing.remove(ref);
    if (_closed || generation == null || generation != _generation) return;
    for (final (top, watch) in _above(ref)) {
      final state = store.read(top);
      if (state != null && openCodeShowsChild(state, ref)) continue;
      watch.deeper.add(ref);
      _refresh(top);
    }
  }

  void _applyChild(
    SessionRef parent,
    SessionRef child,
    Map<String, Object?> value,
    int seq,
  ) {
    final state = store.read(parent);
    if (state == null) {
      _lost(parent);
      return;
    }
    final SessionEvent? event;
    try {
      event = openCodeChildEvent(
        value,
        state,
        child,
        sourceVersion: sourceVersion,
        position: _position(seq),
        receivedAt: _now(),
      );
    } on Exception {
      _repair(parent);
      return;
    }
    if (event == null) return;
    final result = store.apply(parent, event);
    _emit(OpenCodeSessionUpdated(parent, result.state, result.effects));
    _handle(parent, result.effects);
  }

  void _apply(SessionRef ref, Map<String, Object?> value, int seq) {
    final type = value['type'];
    if (type == 'session.permissions') {
      try {
        final rules = projectOpenCodeSessionPermissions(
          value,
          ref,
          sourceVersion: sourceVersion,
        );
        _emit(OpenCodeSessionRulesUpdated(ref, rules));
      } on Exception {
        _repair(ref);
      }
      return;
    }
    final state = store.read(ref);
    if (state == null) {
      _lost(ref);
      return;
    }
    if (observeShells && isOpenCodeShellLifecycleEvent(type)) {
      final ShellChanged? shellEvent;
      try {
        shellEvent = projectOpenCodeShellLifecycleEvent(
          value,
          state,
          sourceVersion: sourceVersion,
          position: _position(seq),
          receivedAt: _now(),
        );
      } on Object {
        _repair(ref);
        return;
      }
      if (shellEvent == null) return;
      final watch = _watched[ref];
      if (watch != null && watch.shellsRefreshing) {
        if (openCodeShellFrameId(value) case final id?) {
          watch.mutatedShellIdsWhileRefreshing.add(id);
        }
      }
      final result = store.apply(ref, shellEvent);
      _emit(OpenCodeSessionUpdated(ref, result.state, result.effects));
      _handle(ref, result.effects);
      return;
    }
    final List<SessionEvent> events;
    try {
      events = projectOpenCodeEvent(
        value,
        state,
        sourceVersion: sourceVersion,
        position: _position(seq),
        receivedAt: _now(),
        onInlineMedia: reader.onInlineMedia,
      );
    } on Exception {
      // A rejected frame is not guessed around: the session is re-read.
      _repair(ref);
      return;
    }
    var frameRequestedRepair = false;
    for (final event in events) {
      final result = store.apply(ref, event);
      // Before the update is seen, so a removal that empties a trimmed
      // window cannot hide the trim.
      if (_watched[ref] case final watch?) _noteTrim(ref, watch);
      _emit(OpenCodeSessionUpdated(ref, result.state, result.effects));
      if (openCodeEffectsRequestRepair(result.effects)) {
        frameRequestedRepair = true;
      }
      _handle(ref, result.effects);
    }
    // Mirror the official client (`data.ts`): if a terminal execution event
    // settles the turn while any tool call is still streaming or pending,
    // resync the session so no tool stays stuck running. Otherwise, a clean
    // settled turn restores the session's repair budget.
    if (openCodeIsTurnSettlementFrame(value)) {
      final after = store.read(ref);
      if (after != null && openCodeHasStuckTool(after)) {
        _repair(ref);
      } else if (!frameRequestedRepair) {
        if (after != null && openCodeHasOpenAdmission(after)) {
          // A settled turn is only a hint to re-read, never delivery proof.
          _refresh(ref);
        } else {
          final watch = _watched[ref];
          if (watch != null &&
              watch.ready &&
              !watch.hydrating &&
              !watch.dirty &&
              watch.lastHealthyHydrationAt != null) {
            watch.repairs = 0;
          }
        }
      }
    }
  }

  /// At most one repair per reduction, however many effects ask for it.
  void _handle(SessionRef ref, List<ReducerEffect> effects) {
    var repair = false;
    for (final effect in effects) {
      switch (effect) {
        case Rehydrate(:final reason):
          if (reason == 'sessionNotOpen') continue;
          if (reason == 'streamGenerationMismatch' ||
              reason == 'snapshotGenerationMismatch') {
            if (!_woke) {
              _woke = true;
              connection.wake();
            }
            continue;
          }
          repair = true;
        case Refetch():
          repair = true;
        case Notify():
          break;
      }
    }
    if (repair) _repair(ref);
  }

  void _onDisconnected(TransportException failure, bool terminal) {
    for (final MapEntry(key: ref, value: watch) in _watched.entries) {
      _clearHeld(watch);
      watch
        ..cancelWork()
        ..shellsRefreshInvalidated = true
        ..ready = false
        ..mutatedShellIdsWhileRefreshing.clear();
      final state = store.disconnected(ref);
      if (state != null) _emit(OpenCodeSessionUpdated(ref, state, const []));
    }
    // The reads of this generation are abandoned with it.
    _generation = null;
    if (!terminal) {
      _emit(const OpenCodeConnectionUpdated(ConnectionKind.reconnecting));
      return;
    }
    final status = failure.statusCode;
    _emit(
      OpenCodeConnectionUpdated(
        status == 401 || status == 403
            ? ConnectionKind.authRequired
            : ConnectionKind.incompatible,
        failure: OpenCodeStreamFailure.terminal,
      ),
    );
  }
}
