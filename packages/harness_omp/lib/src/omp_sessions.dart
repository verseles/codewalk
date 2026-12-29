import 'dart:async';
import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_core/projection_json.dart';
import 'package:codewalk_ssh/detached.dart';

import 'omp_endpoint.dart';
import 'omp_interactions.dart';
import 'omp_list.dart';
import 'omp_models.dart';
import 'omp_probe.dart';
import 'omp_projector.dart';
import 'omp_protocol.dart';
import 'omp_runs.dart';
import 'omp_watch.dart';

export 'omp_watch.dart' show OmpWatchPhase;

/// One Oh My Pi (`omp`) server: scans saved session files for reading without
/// starting `omp`, and manages detached RPC runs for writing (#761).
final class OmpSessions {
  OmpSessions({
    required this.runs,
    required this.harness,
    required this.ompPath,
    this.version = ompMinimumVersion,
    int maxSessions = 64,
    DateTime Function()? now,
    this.localApprovalYolo,
    this.idleUnwatchedLimit = const Duration(minutes: 30),
    Duration runCheckInterval = const Duration(seconds: 5),
    Duration idleSweepInterval = const Duration(minutes: 10),
    bool startTimers = true,
  }) : store = SessionStore(maxSessions: maxSessions),
       _now = now ?? DateTime.now {
    if (startTimers) {
      _timer = Timer.periodic(runCheckInterval, (_) => _tick());
      _sweep = Timer.periodic(idleSweepInterval, (_) async {
        if (_sweeping) return;
        _sweeping = true;
        try {
          await sweepIdleRuns();
        } on Object {
          // Retries on the next sweep.
        } finally {
          _sweeping = false;
        }
      });
    }
  }

  static const _maxRetainedFates = 64;
  static const _idlePollInterval = Duration(seconds: 15);
  static const _heldPollInterval = Duration(seconds: 30);

  final OmpRuns runs;
  final HarnessRef harness;
  final String ompPath;
  final String version;
  final SessionStore store;
  final DateTime Function() _now;
  final bool Function(SessionRef)? localApprovalYolo;
  final Duration idleUnwatchedLimit;
  final String _clientTag = ompNewRunId().substring(0, 8);

  final _watches = <SessionRef, OmpWatch>{};
  final _unwatched = <String, DateTime>{};
  final _fates = <SessionRef, Map<CommandId, OmpPromptFate>>{};
  final _changed = StreamController<SessionRef>.broadcast();
  OmpModels? _models;
  Timer? _timer;
  Timer? _sweep;
  bool _closed = false;
  bool _sweeping = false;
  int _seq = 0;
  int _generation = 0;

  Stream<SessionRef> get changed => _changed.stream;
  OmpModels? get catalog => _models;

  void seedModels(Iterable<ModelEntry> entries) {
    if (_models == null && entries.isNotEmpty) {
      _models = OmpModels.fromEntries(entries);
    }
  }

  OmpWatchPhase phase(SessionRef ref) =>
      _watches[ref]?.phase ?? OmpWatchPhase.offline;
  bool isHeldExternally(SessionRef ref) =>
      _watches[ref]?.heldExternally ?? false;
  bool isDaemonUnavailable(SessionRef ref) =>
      _watches[ref]?.daemonUnavailable ?? false;
  bool _effectiveYolo(OmpWatch watch) => localApprovalYolo != null
      ? localApprovalYolo!(watch.ref)
      : watch.approvalYolo;

  bool isHostApprovalYolo(SessionRef ref) =>
      _watches[ref]?.approvalYolo ?? false;
  bool isApprovalYolo(SessionRef ref) {
    final watch = _watches[ref];
    if (watch == null) return false;
    return _effectiveYolo(watch);
  }

  bool isRunApprovalYolo(SessionRef ref) =>
      _watches[ref]?.runApprovalYolo ??
      _watches[ref]?.run?.approvalYolo ??
      false;
  bool isRunEverYolo(SessionRef ref) =>
      _watches[ref]?.runEverYolo ??
      _watches[ref]?.run?.everYolo ??
      _watches[ref]?.run?.approvalYolo ??
      false;
  Selection selection(SessionRef ref) =>
      _watches[ref]?.selection ?? const Selection();
  OmpRunState? liveRun(SessionRef ref) => _watches[ref]?.run;
  OmpPromptFate? fate(SessionRef ref, CommandId id) =>
      _watches[ref]?.projector?.fates[id] ?? _fates[ref]?[id];
  OmpInteraction? request(SessionRef ref, InteractionId id) => _watches[ref]
      ?.projector
      ?.pending
      .values
      .where((entry) => entry.request.id == id)
      .firstOrNull;
  CapabilitySet get capabilities => ompCapabilities(harness, version);

  bool _active(OmpWatch watch) =>
      !_closed && !watch.disposed && identical(_watches[watch.ref], watch);

  void _rememberFates(SessionRef ref, Map<CommandId, OmpPromptFate> fates) {
    if (fates.isEmpty) return;
    final storeMap = _fates.putIfAbsent(ref, () => {});
    for (final entry in fates.entries) {
      storeMap.remove(entry.key);
      storeMap[entry.key] = entry.value;
    }
    while (storeMap.length > _maxRetainedFates) {
      storeMap.remove(storeMap.keys.first);
    }
  }

  Future<OmpModels?> refreshModels() async {
    final loaded = await runs.discoverModels(ompPath);
    if (loaded != null) _models = loaded;
    return _models;
  }

  Future<List<OmpListedSession>> listSessions({String? directory}) =>
      runs.listSessions(directory: directory);

  /// Marks a new session owned with a minted UUID v4 and optional launch pick.
  Future<SessionRef> create(String directory, {Selection? selection}) async {
    final id = ompNewSessionId();
    await runs.own(ompPath, id, directory);
    if (selection != null) {
      await runs.saveSelection(id, jsonEncode(_encodeSelection(selection)));
    }
    return SessionRef(harness.host, harness.harness, id);
  }

  /// Marks a copy of [source] owned without launching `omp` until first send.
  Future<SessionRef> fork(
    SessionRef source, {
    required String directory,
  }) async {
    final id = ompNewSessionId();
    await runs.own(ompPath, id, directory, sourceSession: source.nativeId);
    return SessionRef(harness.host, harness.harness, id);
  }

  void watch(SessionRef ref, {String? directory, String? title}) {
    if (_closed) return;
    _unwatched.remove(ref.nativeId);
    final existing = _watches[ref];
    if (existing != null) {
      existing.holds++;
      if (directory != null) existing.directory ??= directory;
      if (title != null) existing.title ??= title;
      return;
    }
    final watch = OmpWatch(ref, directory, title);
    _watches[ref] = watch;
    unawaited(watch.serial(() => _sync(watch)));
  }

  Future<void> unwatch(SessionRef ref) async {
    final watch = _watches[ref];
    if (watch == null || --watch.holds > 0) return;
    watch.disposed = true;
    _watches.remove(ref);
    _unwatched[ref.nativeId] = _now();
    await watch.detach();
  }

  Future<void> refresh(SessionRef ref) async {
    final watch = _watches[ref];
    if (watch == null) return;
    await watch.serial(() => _sync(watch));
  }

  Future<void> _sync(OmpWatch watch) async {
    if (!_active(watch)) return;
    watch.ticking = true;
    try {
      // Detach any old follower before reading/replaying into a fresh projector
      // so stale live frames can never interleave with the replay.
      await watch.detach();
      if (!_active(watch)) return;

      final state = await runs.sessionState(ompPath, watch.ref.nativeId);
      if (!_active(watch)) return;
      watch.owned = state.owned;
      watch.heldExternally = state.held;
      if (state.owned &&
          (localApprovalYolo != null || !watch.approvalDisabled)) {
        watch.approvalYolo = state.approvalYolo;
      }
      if (state.directory != null) watch.directory = state.directory;
      watch.sourceSession = state.sourceSession;
      final savedSel = _decodeSelection(state.selection);
      if (savedSel != null) {
        watch.selection = savedSel;
        watch.hasExplicitSelection = true;
      }

      // Reading never starts omp: read the session file (or fork source).
      final ownFile = await runs.readFile(watch.ref.nativeId);
      if (!_active(watch)) return;
      watch.hasFile = ownFile != null;
      watch.lastEntryId = ownFile?.lastEntryId;
      if (ownFile != null && state.owned) {
        await runs.clearSelection(watch.ref.nativeId);
      }
      final seedFile =
          ownFile ??
          (watch.sourceSession != null
              ? await runs.readFile(watch.sourceSession!)
              : null);
      if (!_active(watch)) return;
      if (seedFile?.directory != null) watch.directory ??= seedFile!.directory;
      if (seedFile?.title != null) watch.title ??= seedFile!.title;

      // Harvest fates from the previous projector before replacing it.
      if (watch.projector case final prev?) {
        _rememberFates(watch.ref, prev.fates);
      }

      final live = state.runs.where((r) => r.alive && r.ready).lastOrNull;
      final readStart = _pos(live?.runId ?? 'history');
      final isolatedProjector = OmpProjector(
        session: watch.ref,
        runId: live?.runId ?? 'history',
        version: version,
        contextLimit: _models?.contextWindowFor(watch.selection),
      );
      final isolatedReader = OmpFrameReader();
      final seeded = seedFile == null
          ? const <TimelineItem>[]
          : isolatedProjector.seed(seedFile);

      final events = <SessionEvent>[];
      var inOffset = 0;
      var outOffset = 0;
      var attachedRun = live;
      if (live != null) {
        final journal = await runs.journal(watch.ref.nativeId, live.runId);
        if (!_active(watch)) return;
        inOffset = journal.input;
        outOffset = journal.output;
        for (final entry in journal.lines) {
          events.addAll(
            _consumeInto(
              isolatedProjector,
              isolatedReader,
              live.runId,
              entry.text,
              sent: entry.sent,
            ),
          );
        }
        if (!journal.alive) {
          events.addAll(
            isolatedProjector.closed(
              next: () => _pos(live.runId),
              receivedAt: _now(),
            ),
          );
          attachedRun = null;
        }
      }
      // Recover proven command-level fates from up to 5 newest retained ended
      // runs in chronological order, including when a newer run is live.
      final deadRuns =
          state.runs
              .where(
                (r) =>
                    !r.alive &&
                    r.runId != live?.runId &&
                    !watch.recoveredDeadRuns.contains(r.runId),
              )
              .toList()
            ..sort((a, b) {
              final byActivity = b.lastActivity.compareTo(a.lastActivity);
              return byActivity != 0
                  ? byActivity
                  : b.started.compareTo(a.started);
            });
      for (final dead in deadRuns.take(5).toList().reversed) {
        try {
          final deadJournal = await runs.journal(
            watch.ref.nativeId,
            dead.runId,
          );
          if (!_active(watch)) return;
          final recoveryProjector = OmpProjector(
            session: watch.ref,
            runId: dead.runId,
            version: version,
          );
          final recoveryReader = OmpFrameReader();
          for (final entry in deadJournal.lines) {
            _consumeInto(
              recoveryProjector,
              recoveryReader,
              dead.runId,
              entry.text,
              sent: entry.sent,
            );
          }
          recoveryProjector.closed(
            next: () => _pos(dead.runId),
            receivedAt: _now(),
          );
          _rememberFates(watch.ref, recoveryProjector.fates);
          watch.recoveredDeadRuns.add(dead.runId);
        } on Object {
          // A pruned or unreadable dead-run journal leaves fates unknown.
        }
      }
      _rememberFates(watch.ref, isolatedProjector.fates);

      var snapReadStart = readStart;
      if (isolatedProjector.movedTo != null &&
          isolatedProjector.movedTo != watch.ref.nativeId &&
          attachedRun != null) {
        watch.heldExternally = true;
        await runs.stop(watch.ref.nativeId, attachedRun.runId);
        if (!_active(watch)) return;
        attachedRun = null;
        events.clear();
        snapReadStart = _pos('history');
      }

      watch.projector = isolatedProjector;
      watch.reader = isolatedReader;
      watch.inOffset = inOffset;
      watch.outOffset = outOffset;
      watch.run = attachedRun;
      watch.runApprovalYolo = attachedRun?.approvalYolo ?? false;
      watch.runEverYolo = attachedRun?.everYolo ?? false;
      _adoptSelection(watch, isolatedProjector, forceSeed: savedSel == null);

      _applySnapshot(
        watch,
        projector: isolatedProjector,
        seeded: seeded,
        run: attachedRun,
        readStart: snapReadStart,
        events: events,
      );
      if (attachedRun != null) {
        await _attach(watch, attachedRun);
      }
      watch.phase = watch.heldExternally
          ? OmpWatchPhase.offline
          : OmpWatchPhase.live;
      watch.syncedAt = _now();
      watch.lastPollAt = watch.syncedAt;
      watch.resetRetry();
      _notify(watch.ref);
    } on Object {
      if (!_active(watch)) return;
      watch.phase = OmpWatchPhase.failed;
      watch.deferRetry(_now());
      _notify(watch.ref);
    } finally {
      watch.ticking = false;
    }
  }

  void _applySnapshot(
    OmpWatch watch, {
    required OmpProjector projector,
    required List<TimelineItem> seeded,
    required OmpRunState? run,
    required StreamPosition readStart,
    required List<SessionEvent> events,
  }) {
    final now = _now();
    final boundary = SnapshotBoundary(
      owner: SessionOwner(watch.ref),
      hydrationGeneration: '${++_generation}',
      readStart: readStart,
      readStartedAt: now,
      authority: const OpenValue.known(SnapshotAuthority.authoritative),
    );
    final info = SessionInfo(
      ref: watch.ref,
      title: watch.title ?? watch.ref.nativeId,
      project: watch.directory == null
          ? null
          : ProjectRef(harness.host, watch.directory!),
      ownership: OwnershipInfo.known(
        watch.heldExternally
            ? OwnershipKind.runningElsewhere
            : run != null
            ? OwnershipKind.liveShared
            : watch.owned
            ? OwnershipKind.hostOwned
            : OwnershipKind.savedHistory,
        proof: OwnershipProof(
          source: watch.heldExternally
              ? 'omp-lease'
              : run != null || watch.owned
              ? 'omp-owned'
              : 'omp-history',
          observedAt: now,
        ),
      ),
    );
    final usage = projector.usage(now);
    store.open(watch.ref);
    store.startHydration(
      watch.ref,
      generation: boundary.hydrationGeneration,
      readStart: readStart,
    );
    store.applySnapshot(
      watch.ref,
      SessionSnapshot(
        ref: watch.ref,
        hydrationGeneration: boundary.hydrationGeneration,
        info: SnapshotValue(value: info, boundary: boundary),
        selection: SnapshotValue(value: watch.selection, boundary: boundary),
        timeline: SnapshotCollection(values: seeded, boundary: boundary),
        execution: SnapshotValue(
          value: ExecutionState(
            kind: const OpenValue.known(ExecutionKind.idle),
          ),
          boundary: boundary,
        ),
        interactions: SnapshotCollection(
          values: const <InteractionRequest>[],
          boundary: boundary,
        ),
        usage: usage == null
            ? null
            : SnapshotCollection(values: [usage], boundary: boundary),
      ),
    );
    for (final event in events) {
      store.apply(watch.ref, event);
    }
  }

  static bool _sameSelection(Selection a, Selection b) =>
      a.modelProviderId == b.modelProviderId &&
      a.modelId == b.modelId &&
      a.effort == b.effort &&
      a.modelVariant == b.modelVariant;

  void _adoptSelection(
    OmpWatch watch,
    OmpProjector projector, {
    bool forceSeed = false,
  }) {
    final projected = projector.selection;
    if (_sameSelection(projected, watch.lastProjectedSelection) && !forceSeed) {
      return;
    }
    if (projected.modelId == null && projected.modelVariant == null) return;
    watch.lastProjectedSelection = projected;
    // Never overwrite an explicit saved pick on an unlaunched copy/draft.
    if (watch.hasExplicitSelection && !watch.hasFile && watch.run == null) {
      return;
    }
    watch.selection = Selection(
      modelProviderId:
          projected.modelProviderId ?? watch.selection.modelProviderId,
      modelId: projected.modelId ?? watch.selection.modelId,
      effort: projected.effort ?? projected.modelVariant,
      modelVariant: projected.modelVariant ?? projected.effort,
    );
    watch.hasExplicitSelection = false;
    projector.contextLimit = _models?.contextWindowFor(watch.selection);
  }

  Future<void> _attach(OmpWatch watch, OmpRunState run) async {
    await watch.detach();
    if (!_active(watch) || !identical(watch.run, run)) return;
    final process = await runs.follow(
      watch.ref.nativeId,
      run.runId,
      watch.outOffset,
    );
    final attachment = RunAttachment<String>(
      RunCursor(runId: run.runId, offset: watch.outOffset),
      process,
      (line) => line,
    );
    if (!_active(watch) || !identical(watch.run, run)) {
      await attachment.close();
      return;
    }
    watch.attachment = attachment;
    watch.follow = attachment.events.listen(
      (event) {
        if (!_active(watch) || !identical(watch.run, run)) return;
        switch (event) {
          case RunLogLineEvent<String>(:final message, :final cursor):
            watch.outOffset = cursor.offset;
            final beforeFates = watch.projector?.fates.length ?? 0;
            final beforePending = watch.projector?.pending.length ?? 0;
            final batch = _consumeLine(watch, message, sent: false);
            for (final item in batch) {
              store.apply(watch.ref, item);
            }
            if (watch.projector case final projector?) {
              for (final entry in projector.drainSelectionReplies().entries) {
                final waiter = watch.selectionWaiters.remove(entry.key);
                if (waiter != null && !waiter.isCompleted) {
                  waiter.complete(entry.value);
                }
              }
              _rememberFates(watch.ref, projector.fates);
              _adoptSelection(watch, projector);
            }
            final fateChanged =
                (watch.projector?.fates.length ?? 0) != beforeFates ||
                (watch.projector?.pending.length ?? 0) != beforePending;
            if (batch.isNotEmpty || fateChanged) _notify(watch.ref);
          case RunLogLineEvent():
            break;
          case RunResyncRequired():
            watch.cancelSelectionWaiters();
            unawaited(watch.serial(() => _sync(watch)));
        }
      },
      onError: (Object _) {
        if (_active(watch) && identical(watch.run, run)) {
          watch.cancelSelectionWaiters();
          unawaited(watch.serial(() => _sync(watch)));
        }
      },
      onDone: () {
        if (_active(watch) &&
            identical(watch.run, run) &&
            watch.follow != null) {
          watch.cancelSelectionWaiters();
          unawaited(watch.serial(() => _sync(watch)));
        }
      },
    );
  }

  List<SessionEvent> _consumeInto(
    OmpProjector projector,
    OmpFrameReader reader,
    String runId,
    String text, {
    required bool sent,
  }) {
    final Json? frame;
    try {
      frame = sent ? _decodeObject(text) : reader.add(text);
    } on FormatException {
      return const [];
    }
    if (frame == null) return const [];
    return projector.project(
      frame,
      sent: sent,
      next: () => _pos(runId),
      receivedAt: _now(),
    );
  }

  List<SessionEvent> _consumeLine(
    OmpWatch watch,
    String text, {
    required bool sent,
  }) {
    final projector = watch.projector;
    final reader = watch.reader;
    if (projector == null || reader == null) return const [];
    return _consumeInto(
      projector,
      reader,
      watch.run?.runId ?? 'history',
      text,
      sent: sent,
    );
  }

  void _projectSent(OmpWatch watch, String line) {
    final events = _consumeLine(watch, line, sent: true);
    for (final event in events) {
      store.apply(watch.ref, event);
    }
    if (watch.projector case final projector?) {
      _rememberFates(watch.ref, projector.fates);
    }
    _notify(watch.ref);
  }

  static Json? _decodeObject(String text) {
    try {
      final decoded = jsonDecode(text);
      return decoded is Json ? decoded : null;
    } on FormatException {
      return null;
    }
  }

  StreamPosition _pos(String runId) =>
      StreamPosition(id: 'omp', epoch: runId, seq: BigInt.from(++_seq));

  Future<bool> _stopIfSettled(OmpWatch watch, OmpRunState run) async {
    final journal = await runs.journal(watch.ref.nativeId, run.runId);
    if (!_active(watch) || !identical(watch.run, run)) return false;
    final checkProjector = OmpProjector(
      session: watch.ref,
      runId: run.runId,
      version: version,
    );
    final checkReader = OmpFrameReader();
    for (final entry in journal.lines) {
      _consumeInto(
        checkProjector,
        checkReader,
        run.runId,
        entry.text,
        sent: entry.sent,
      );
    }
    if (!checkProjector.settled) return false;
    return runs.stop(
      watch.ref.nativeId,
      run.runId,
      inSize: journal.input,
      outSize: journal.output,
    );
  }

  Future<OmpSendOutcome> sendPrompt(
    SessionRef ref,
    CommandId commandId,
    String text, {
    List<Json>? images,
  }) async {
    final watch = _watches[ref];
    if (watch == null || watch.directory == null) {
      return OmpSendOutcome.rejected;
    }
    return watch.serial(() async {
      if (!_active(watch) || watch.heldExternally || watch.daemonUnavailable) {
        return OmpSendOutcome.rejected;
      }
      var run = watch.run;
      if (run != null && (!run.alive || !run.ready)) run = null;
      final allowYolo = _effectiveYolo(watch);
      // Replace an idle run whose effective approval mode differs from this
      // client's policy, fenced against shared journal sizes so a peer's turn
      // is never interrupted.
      final needsApprovalReplace =
          run != null &&
          (watch.projector?.settled ?? true) &&
          ((!allowYolo && watch.runEverYolo) ||
              (allowYolo && !watch.runApprovalYolo));
      if (needsApprovalReplace) {
        final stopped = await _stopIfSettled(watch, run);
        if (!_active(watch) || !identical(watch.run, run)) {
          return OmpSendOutcome.rejected;
        }
        if (stopped) {
          await watch.detach();
          run = null;
          watch.run = null;
          watch.runApprovalYolo = false;
          watch.runEverYolo = false;
        } else if (!allowYolo) {
          await _sync(watch);
          return OmpSendOutcome.approvalMismatch;
        }
      }
      if (run == null) {
        run = await _launchFor(watch, approvalYolo: allowYolo);
        if (run == null) {
          if (_active(watch)) await _sync(watch);
          return OmpSendOutcome.rejected;
        }
      }
      final rpcId = '$ompPromptPrefix${commandId.value}';
      final wasSettled = watch.projector?.settled ?? true;
      final busy = !wasSettled;
      if (!busy) {
        try {
          final latest = await runs.lastEntryId(ref.nativeId);
          if (!_active(watch) || !identical(watch.run, run)) {
            return OmpSendOutcome.rejected;
          }
          if (latest != null) {
            watch.hasFile = true;
            watch.lastEntryId = latest;
          }
        } on Object {
          if (!_active(watch) || !identical(watch.run, run)) {
            return OmpSendOutcome.rejected;
          }
          // Keep the previously observed entry cursor on transient read errors.
        }
      }
      final line = ompCommand(rpcId, 'prompt', {
        'message': text,
        if (busy) 'streamingBehavior': 'steer',
        if (images != null && images.isNotEmpty) 'images': images,
      });

      Future<OmpSendOutcome> writeRegistered(
        OmpRunState target, {
        String? checkSinceId,
        required bool requireAlwaysAsk,
      }) async {
        // Pre-register before writing so a fast reply over tail -f correlates
        // immediately; roll back on any thrown or non-written outcome.
        final projector = watch.projector;
        final preEvents = _consumeLine(watch, line, sent: true);
        final ({OmpSendOutcome outcome, int writtenBytes}) res;
        try {
          res = await runs.writeTracked(
            ref.nativeId,
            target.runId,
            line,
            checkSinceId: checkSinceId,
            requireAlwaysAsk: requireAlwaysAsk,
          );
        } on Object {
          projector?.unsend(rpcId);
          rethrow;
        }
        if (!_active(watch) || !identical(watch.run, target)) {
          return res.outcome;
        }
        if (res.outcome == OmpSendOutcome.written) {
          watch.inOffset += res.writtenBytes;
          final currentKind = watch.projector?.executionKind;
          for (final e in preEvents) {
            if (e is ExecutionChanged &&
                currentKind != null &&
                e.state.kind.known != currentKind) {
              continue;
            }
            store.apply(watch.ref, e);
          }
          _notify(watch.ref);
        } else {
          projector?.unsend(rpcId);
        }
        return res.outcome;
      }

      final sendYolo = _effectiveYolo(watch);
      if (!sendYolo && (watch.runApprovalYolo || watch.runEverYolo)) {
        await _sync(watch);
        return OmpSendOutcome.approvalMismatch;
      }
      var outcome = await writeRegistered(
        run,
        checkSinceId: !busy && watch.hasFile ? watch.lastEntryId : null,
        requireAlwaysAsk: !sendYolo,
      );
      if (outcome == OmpSendOutcome.stale) {
        final stopped = await _stopIfSettled(watch, run);
        if (!_active(watch) || !identical(watch.run, run)) {
          return OmpSendOutcome.stale;
        }
        if (!stopped) {
          await _sync(watch);
          return OmpSendOutcome.stale;
        }
        await watch.detach();
        watch.run = null;
        watch.runApprovalYolo = false;
        watch.runEverYolo = false;
        await _sync(watch);
        if (!_active(watch) ||
            watch.heldExternally ||
            watch.daemonUnavailable) {
          return OmpSendOutcome.rejected;
        }
        final retryYolo = _effectiveYolo(watch);
        final relaunched = await _launchFor(watch, approvalYolo: retryYolo);
        if (relaunched == null) return OmpSendOutcome.rejected;
        run = relaunched;
        final postLaunchYolo = _effectiveYolo(watch);
        if (!postLaunchYolo &&
            (relaunched.approvalYolo || relaunched.everYolo)) {
          await _sync(watch);
          return OmpSendOutcome.approvalMismatch;
        }
        outcome = await writeRegistered(
          relaunched,
          requireAlwaysAsk: !postLaunchYolo,
        );
        if (_active(watch) &&
            identical(watch.run, run) &&
            (outcome == OmpSendOutcome.dead ||
                outcome == OmpSendOutcome.approvalMismatch)) {
          await _sync(watch);
        }
        return outcome;
      }
      if (outcome == OmpSendOutcome.approvalMismatch &&
          wasSettled &&
          !_effectiveYolo(watch)) {
        final stopped = await _stopIfSettled(watch, run);
        if (!_active(watch) || !identical(watch.run, run)) {
          return OmpSendOutcome.approvalMismatch;
        }
        if (!stopped) {
          await _sync(watch);
          return OmpSendOutcome.approvalMismatch;
        }
        await watch.detach();
        watch.run = null;
        watch.runApprovalYolo = false;
        watch.runEverYolo = false;
        final relaunched = await _launchFor(watch, approvalYolo: false);
        if (relaunched == null) return OmpSendOutcome.approvalMismatch;
        run = relaunched;
        outcome = await writeRegistered(relaunched, requireAlwaysAsk: true);
      }
      if (_active(watch) &&
          identical(watch.run, run) &&
          (outcome == OmpSendOutcome.dead ||
              outcome == OmpSendOutcome.approvalMismatch)) {
        await _sync(watch);
      }
      return outcome;
    });
  }

  Future<OmpRunState?> _launchFor(
    OmpWatch watch, {
    required bool approvalYolo,
  }) async {
    final dir = watch.directory;
    if (dir == null || !_active(watch)) return null;
    watch.launching = true;
    try {
      if (!watch.owned) {
        try {
          await runs.own(
            ompPath,
            watch.ref.nativeId,
            dir,
            sourceSession: watch.sourceSession,
          );
          watch.owned = true;
        } on OmpHeldExternallyException {
          watch.heldExternally = true;
          _notify(watch.ref);
          return null;
        }
      }
      final ownFile = await runs.readFile(watch.ref.nativeId);
      if (!_active(watch)) return null;
      watch.hasFile = ownFile != null;
      watch.lastEntryId = ownFile?.lastEntryId;
      final seedFile =
          ownFile ??
          (watch.sourceSession != null
              ? await runs.readFile(watch.sourceSession!)
              : null);
      if (!_active(watch)) return null;

      if (_models == null && watch.selection.modelId != null) {
        await refreshModels();
        if (!_active(watch)) return null;
      }

      final mode = watch.hasFile
          ? 'resume'
          : watch.sourceSession != null
          ? 'fork'
          : 'new';
      final modelArgs = _models?.launchArgs(watch.selection) ?? const [];
      String argAfter(String flag) {
        final i = modelArgs.indexOf(flag);
        return i >= 0 && i + 1 < modelArgs.length ? modelArgs[i + 1] : '';
      }

      final state = await runs.launch(
        ompPath: ompPath,
        sessionId: watch.ref.nativeId,
        runId: ompNewRunId(),
        directory: dir,
        base: 0,
        approvalYolo: approvalYolo,
        launchMode: mode,
        sourceId: mode == 'fork' ? watch.sourceSession! : '',
        model: argAfter('--model'),
        thinking: argAfter('--thinking'),
      );
      if (!_active(watch)) return null;
      if (watch.projector case final prev?) {
        _rememberFates(watch.ref, prev.fates);
      }
      await watch.detach();
      // Replay the ready run's journal so peer writes between readiness and
      // attach are never skipped by trusting status.inSize alone.
      final journal = await runs.journal(watch.ref.nativeId, state.runId);
      if (!_active(watch)) return null;
      final readStart = _pos(state.runId);
      final reader = OmpFrameReader();
      final projector = OmpProjector(
        session: watch.ref,
        runId: state.runId,
        version: version,
        contextLimit: _models?.contextWindowFor(watch.selection),
      );
      final seeded = seedFile == null
          ? const <TimelineItem>[]
          : projector.seed(seedFile);
      final events = <SessionEvent>[];
      for (final entry in journal.lines) {
        events.addAll(
          _consumeInto(
            projector,
            reader,
            state.runId,
            entry.text,
            sent: entry.sent,
          ),
        );
      }
      OmpRunState? attachedRun = state;
      var snapReadStart = readStart;
      if (!journal.alive) {
        events.addAll(
          projector.closed(next: () => _pos(state.runId), receivedAt: _now()),
        );
        attachedRun = null;
        snapReadStart = _pos('history');
        events.clear();
      }
      watch.inOffset = journal.input;
      watch.outOffset = journal.output;
      watch.reader = reader;
      watch.projector = projector;
      watch.run = attachedRun;
      watch.runApprovalYolo = attachedRun?.approvalYolo ?? false;
      watch.runEverYolo =
          attachedRun != null &&
          (attachedRun.everYolo || attachedRun.approvalYolo);
      watch.daemonUnavailable = false;
      watch.lastPollAt = _now();
      _applySnapshot(
        watch,
        projector: projector,
        seeded: seeded,
        run: attachedRun,
        readStart: snapReadStart,
        events: events,
      );
      if (attachedRun != null) {
        await _attach(watch, attachedRun);
      }
      _notify(watch.ref);
      return attachedRun;
    } on OmpHeldExternallyException {
      watch.heldExternally = true;
      _notify(watch.ref);
      return null;
    } on OmpDaemonUnavailableException {
      watch.daemonUnavailable = true;
      _notify(watch.ref);
      return null;
    } on OmpRunException {
      _notify(watch.ref);
      return null;
    } finally {
      watch.launching = false;
    }
  }

  Future<OmpSendOutcome> stop(SessionRef ref) async {
    final watch = _watches[ref];
    final run = watch?.run;
    if (watch == null || !_active(watch) || run == null) {
      return OmpSendOutcome.dead;
    }
    // Dispatch urgent Stop outside watch.serial so it never waits behind a slow
    // prompt write, launch or resync, and targets the run shown at tap time.
    final line = ompCommand(
      'cw.stop.$_clientTag.${++_seq}',
      'abort_and_restore_queue',
    );
    final res = await runs.writeTracked(
      ref.nativeId,
      run.runId,
      line,
      urgent: true,
    );
    if (res.outcome == OmpSendOutcome.written ||
        res.outcome == OmpSendOutcome.dead) {
      unawaited(
        watch.serial(() async {
          if (!_active(watch) || !identical(watch.run, run)) return;
          if (res.outcome == OmpSendOutcome.written) {
            watch.inOffset += res.writtenBytes;
            _projectSent(watch, line);
          } else {
            await _sync(watch);
          }
        }),
      );
    }
    return res.outcome;
  }

  Future<OmpSendOutcome> respond(
    SessionRef ref,
    String requestId,
    Json fields, {
    bool Function()? allowed,
    String? expectedRunId,
    InteractionId? expectedRequestId,
    String? expectedIdentityKey,
  }) async {
    final watch = _watches[ref];
    if (watch == null || watch.run == null) return OmpSendOutcome.dead;
    return watch.serial(() async {
      final run = watch.run;
      if (!_active(watch) || run == null) return OmpSendOutcome.withdrawn;
      if (expectedRunId != null && run.runId != expectedRunId) {
        return OmpSendOutcome.withdrawn;
      }
      if (expectedRequestId != null &&
          request(ref, expectedRequestId)?.request.identityKey !=
              expectedIdentityKey) {
        return OmpSendOutcome.withdrawn;
      }
      if (allowed != null && !allowed()) {
        return OmpSendOutcome.withdrawn;
      }
      final line = ompDialogAnswer(requestId, fields);
      final res = await runs.writeTracked(
        ref.nativeId,
        run.runId,
        line,
        answerId: requestId,
      );
      if (!_active(watch) || !identical(watch.run, run)) return res.outcome;
      if (res.outcome == OmpSendOutcome.written) {
        watch.inOffset += res.writtenBytes;
        _projectSent(watch, line);
      } else if (res.outcome == OmpSendOutcome.dead) {
        await _sync(watch);
      }
      return res.outcome;
    });
  }

  Future<void> setApproval(SessionRef ref, {required bool yolo}) async {
    final watch = _watches[ref];
    if (watch == null || !_active(watch)) return;
    if (!yolo) {
      // Tighten outside watch.serial so an active yolo run never waits behind
      // a slow send or selection reply. Leave runApprovalYolo true on failure
      // so the caller retries until the host confirms.
      watch.approvalDisabled = true;
      final run = watch.run;
      if (!watch.owned) {
        watch.approvalYolo = false;
        _notify(ref);
        return;
      }
      await runs.setApproval(ref.nativeId, yolo: false, runId: run?.runId);
      if (!_active(watch)) return;
      watch.approvalYolo = false;
      if (identical(watch.run, run)) watch.runApprovalYolo = false;
      _notify(ref);
      return;
    }
    await watch.serial(() async {
      if (!_active(watch)) return;
      if (localApprovalYolo != null && !localApprovalYolo!(ref)) return;
      watch.approvalDisabled = false;
      if (!watch.owned) {
        watch.approvalYolo = true;
        _notify(ref);
        return;
      }
      await runs.setApproval(ref.nativeId, yolo: true, runId: watch.run?.runId);
      if (!_active(watch)) return;
      if (localApprovalYolo != null && !localApprovalYolo!(ref)) return;
      watch.approvalYolo = true;
      _notify(ref);
    });
  }

  Future<bool> setSelection(SessionRef ref, Selection selection) async {
    final watch = _watches[ref];
    if (watch == null) return false;
    _models?.validate(selection);
    return watch.serial(() async {
      if (!_active(watch)) return false;
      final run = watch.run;
      if (run != null && run.alive) {
        Future<bool> sendAndAwait(String id, String line) async {
          final waiter = Completer<bool>();
          watch.selectionWaiters[id] = waiter;
          final projector = watch.projector;
          _consumeLine(watch, line, sent: true);
          final ({OmpSendOutcome outcome, int writtenBytes}) res;
          try {
            res = await runs.writeTracked(ref.nativeId, run.runId, line);
          } on Object {
            watch.selectionWaiters.remove(id);
            projector?.cancelSelection(id);
            rethrow;
          }
          if (res.outcome != OmpSendOutcome.written) {
            watch.selectionWaiters.remove(id);
            projector?.cancelSelection(id);
            if (res.outcome == OmpSendOutcome.dead && _active(watch)) {
              await _sync(watch);
            }
            return false;
          }
          if (_active(watch) && identical(watch.run, run)) {
            watch.inOffset += res.writtenBytes;
          }
          return waiter.future.timeout(
            const Duration(seconds: 10),
            onTimeout: () {
              watch.selectionWaiters.remove(id);
              return false;
            },
          );
        }

        if (selection.modelProviderId != null && selection.modelId != null) {
          final id = 'cw.sel.$_clientTag.${++_seq}';
          final line = ompCommand(id, 'set_model', {
            'provider': selection.modelProviderId,
            'modelId': selection.modelId,
          });
          if (!await sendAndAwait(id, line)) return false;
        }
        final level = selection.effort ?? selection.modelVariant;
        if (level != null) {
          final id = 'cw.th.$_clientTag.${++_seq}';
          final line = ompCommand(id, 'set_thinking_level', {'level': level});
          if (!await sendAndAwait(id, line)) return false;
        }
      } else if (watch.owned && !watch.hasFile) {
        await runs.saveSelection(
          ref.nativeId,
          jsonEncode(_encodeSelection(selection)),
        );
      }
      if (!_active(watch)) return false;
      watch.selection = selection;
      watch.hasExplicitSelection = true;
      watch.projector?.contextLimit = _models?.contextWindowFor(selection);
      _notify(ref);
      return true;
    });
  }

  Future<void> sweepIdleRuns() async {
    final cutoff = _now().subtract(idleUnwatchedLimit);
    final live = await runs.status();
    for (final run in live) {
      if (!run.alive) continue;
      if (_watches.values.any((w) => w.ref.nativeId == run.sessionId)) continue;
      final leftAt = _unwatched[run.sessionId];
      final idleSince = leftAt != null && leftAt.isAfter(run.lastActivity)
          ? leftAt
          : run.lastActivity;
      if (!idleSince.isBefore(cutoff)) continue;
      // Confirm the journal matches the idle sample and is settled before stop.
      final journal = await runs.journal(run.sessionId, run.runId);
      if (journal.input != run.inSize || journal.output != run.outSize) {
        continue;
      }
      final checkProjector = OmpProjector(
        session: SessionRef(harness.host, harness.harness, run.sessionId),
        runId: run.runId,
        version: version,
      );
      final checkReader = OmpFrameReader();
      for (final entry in journal.lines) {
        _consumeInto(
          checkProjector,
          checkReader,
          run.runId,
          entry.text,
          sent: entry.sent,
        );
      }
      if (!checkProjector.settled) continue;
      if (_watches.values.any((w) => w.ref.nativeId == run.sessionId)) continue;
      final stopped = await runs.stop(
        run.sessionId,
        run.runId,
        inSize: journal.input,
        outSize: journal.output,
      );
      if (stopped) _unwatched.remove(run.sessionId);
    }
    await runs.prune();
  }

  void _tick() {
    if (_closed) return;
    final now = _now();
    for (final watch in _watches.values.toList()) {
      if (!_active(watch) ||
          watch.ticking ||
          watch.polling ||
          watch.launching) {
        continue;
      }
      if (watch.retryAt != null && now.isBefore(watch.retryAt!)) continue;
      if (watch.heldExternally) {
        final last = watch.lastPollAt;
        if (last == null || now.difference(last) >= _heldPollInterval) {
          watch.polling = true;
          unawaited(watch.serial(() => _pollHeld(watch)));
        }
        continue;
      }
      if (watch.phase != OmpWatchPhase.live) {
        unawaited(watch.serial(() => _sync(watch)));
        continue;
      }
      final run = watch.run;
      if (run == null) {
        final last = watch.lastPollAt;
        if (last == null || now.difference(last) >= _idlePollInterval) {
          watch.polling = true;
          unawaited(watch.serial(() => _pollIdle(watch)));
        }
        continue;
      }
      watch.polling = true;
      unawaited(watch.serial(() => _pollRun(watch, run)));
    }
  }

  Future<void> _pollRun(OmpWatch watch, OmpRunState run) async {
    try {
      if (!_active(watch) || !identical(watch.run, run)) return;
      watch.lastPollAt = _now();
      final states = await runs.status(watch.ref.nativeId, run.runId);
      if (!_active(watch) || !identical(watch.run, run)) return;
      final current = states.firstOrNull;
      if (current == null || !current.alive || !current.ready) {
        await _sync(watch);
        return;
      }
      if (current.approvalYolo != watch.runApprovalYolo) {
        watch.runApprovalYolo = current.approvalYolo;
        _notify(watch.ref);
      }
      if (current.everYolo && !watch.runEverYolo) {
        watch.runEverYolo = true;
        _notify(watch.ref);
      }
      if (current.inSize > watch.inOffset) {
        await _sync(watch);
      }
    } on Object {
      // Transient status failures retry on the next tick.
    } finally {
      watch.polling = false;
    }
  }

  Future<void> _pollIdle(OmpWatch watch) async {
    try {
      if (!_active(watch) || watch.run != null) return;
      watch.lastPollAt = _now();
      final states = await runs.status(watch.ref.nativeId);
      if (!_active(watch) || watch.run != null) return;
      if (states.any((s) => s.alive && s.ready)) {
        await _sync(watch);
      }
    } on Object {
      // Transient failures retry on the next idle poll.
    } finally {
      watch.polling = false;
    }
  }

  Future<void> _pollHeld(OmpWatch watch) async {
    try {
      if (!_active(watch) || !watch.heldExternally) return;
      watch.lastPollAt = _now();
      final state = await runs.sessionState(ompPath, watch.ref.nativeId);
      if (!_active(watch) || !watch.heldExternally) return;
      if (!state.held || state.runs.any((r) => r.alive && r.ready)) {
        await _sync(watch);
      }
    } on Object {
      // Transient failures retry on the next held poll.
    } finally {
      watch.polling = false;
    }
  }

  void _notify(SessionRef ref) {
    if (!_closed && !_changed.isClosed) _changed.add(ref);
  }

  static Json _encodeSelection(Selection s) => {
    'provider': ?s.modelProviderId,
    'modelId': ?s.modelId,
    'thinking': ?(s.effort ?? s.modelVariant),
  };

  static Selection? _decodeSelection(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      final json = jsonDecode(raw);
      if (json is! Json) return null;
      final level = nonempty(json['thinking']);
      return Selection(
        modelProviderId: nonempty(json['provider']),
        modelId: nonempty(json['modelId']),
        effort: level,
        modelVariant: level,
      );
    } on FormatException {
      return null;
    }
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _timer?.cancel();
    _sweep?.cancel();
    for (final watch in _watches.values) {
      watch.disposed = true;
      await watch.detach();
    }
    _watches.clear();
    await _changed.close();
  }
}
