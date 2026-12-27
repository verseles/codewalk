import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';

import 'antigravity_access.dart';
import 'antigravity_acp.dart';
import 'antigravity_cursor.dart';
import 'antigravity_events.dart';
import 'antigravity_history.dart';
import 'antigravity_interactions.dart';
import 'antigravity_models.dart';
import 'antigravity_projection_json.dart';
import 'antigravity_prompt.dart';
import 'antigravity_receipts.dart';
import 'antigravity_runs.dart';
import 'antigravity_scripts.dart';
import 'antigravity_selection.dart';
import 'antigravity_shell.dart';
import 'antigravity_snapshot.dart';
import 'antigravity_watch.dart';

export 'antigravity_access.dart' show AntigravityAccess;
export 'antigravity_prompt.dart' show AntigravityImage, AntigravityResource;
export 'antigravity_receipts.dart'
    hide Unavailable, acceptedReceipt, failedReceipt;
export 'antigravity_watch.dart' show AntigravityWatchPhase;

/// One server. Each create/fork owns one watch, as does each explicit watch.
/// The app supplies its SFTP resolver for SSH launches.
final class AntigravitySessions {
  AntigravitySessions({
    required this.runs,
    required this.harness,
    required this.agyPath,
    this.resolveLaunchDirectory,
    bool Function(SessionRef ref)? skipPermissions,
    this.version = antigravityMinimumVersion,
    int maxSessions = 64,
    DateTime Function()? now,
    this.idleUnwatchedLimit = const Duration(hours: 2),
    this.rotateOutBytes = 64 * 1024 * 1024,
    this.controlAnswerTimeout = const Duration(seconds: 15),
    Duration runCheckInterval = const Duration(seconds: 5),
    Duration idleSweepInterval = const Duration(minutes: 10),
    bool startTimers = true,
  }) : store = SessionStore(maxSessions: maxSessions),
       _now = now ?? DateTime.now,
       _access = AntigravityRunAccess(version, skipPermissions),
       history = AntigravityHistory(
         runs: runs,
         harness: harness,
         agyPath: agyPath,
         version: version,
         now: now,
       ) {
    if (startTimers) {
      _timer = Timer.periodic(runCheckInterval, (_) => _tick());
      _sweep = Timer.periodic(idleSweepInterval, (_) async {
        if (_sweeping) return;
        _sweeping = true;
        try {
          await sweepIdleRuns();
        } on Object {
          // A disconnected sweep retries on the next interval.
        } finally {
          _sweeping = false;
        }
      });
    }
  }
  final AntigravityRuns runs;
  final HarnessRef harness;
  final String agyPath, version;
  final SessionStore store;
  final AntigravityHistory history;
  final Future<String?> Function(String directory)? resolveLaunchDirectory;
  final AntigravityRunAccess _access;
  final DateTime Function() _now;
  final Duration idleUnwatchedLimit, controlAnswerTimeout;
  final int rotateOutBytes;
  final _watches = <SessionRef, AntigravityWatch>{};
  final _directories = <String, String>{};
  final _unwatched = <String, DateTime>{};
  final _changed = StreamController<SessionRef>.broadcast();
  final _lists = StreamController<AntigravityListChange>.broadcast();
  final _ids = AcpIds(antigravityNewId());
  Timer? _timer, _sweep;
  bool _closed = false, _sweeping = false;
  int _seq = 0;
  Stream<SessionRef> get changed => _changed.stream;
  Stream<AntigravityListChange> get listChanges => _lists.stream;
  AntigravityWatchPhase phase(SessionRef ref) =>
      _watches[ref]?.phase ?? AntigravityWatchPhase.offline;
  DateTime? syncedAt(SessionRef ref) => _watches[ref]?.syncedAt;
  AntigravityModels? catalog(SessionRef ref) => _watches[ref]?.catalog;
  AntigravityFeatures? features(SessionRef ref) => _watches[ref]?.features;
  List<CatalogEntry> commands(SessionRef ref) =>
      _watches[ref]?.commands ?? const [];
  bool isCompacting(SessionRef ref) =>
      _watches[ref]?.events?.compacting == true;
  AntigravityRun? liveRun(SessionRef ref) => _watches[ref]?.run;

  /// Whether an interactive CLI holds this session, as last read.
  bool isHeldExternally(SessionRef ref) =>
      _watches[ref]?.heldExternally ?? false;
  bool isAttached(SessionRef ref) =>
      _watches[ref]?.attachment != null &&
      phase(ref) == AntigravityWatchPhase.live;
  bool isReadOnly(SessionRef ref) {
    final w = _watches[ref];
    if (w == null) return true;
    if (w.heldExternally) return true;
    if (w.run != null) return false;
    return w.directory == null ||
        (w.phase != AntigravityWatchPhase.live && !w.owned);
  }

  AntigravityAccess access(SessionRef ref) => _access.of(_watches[ref]);

  bool stopRequested(SessionRef ref) =>
      store.peek(ref)?.execution?.kind.known == ExecutionKind.interrupting;
  OwnershipInfo? ownership(SessionRef ref) => store.peek(ref)?.info?.ownership;
  Selection selection(SessionRef ref) =>
      _watches[ref]?.selection ?? const Selection();

  /// Whether the run took a selection change that it has not answered. It may
  /// still apply at any time, so [selection] is not final until the late reply
  /// arrives or the run ends, and [send] and [select] refuse.
  bool hasUnansweredSelection(SessionRef ref) =>
      _watches[ref]?.unanswered ?? false;

  /// Whether a later read told what became of the last change, whose own
  /// outcome was unknown: the run had it, or ended.
  bool hasSettledSelection(SessionRef ref) => _watches[ref]?.settled ?? false;

  /// The selection [change] asks for, before the run confirms it.
  Selection previewSelection(SessionRef ref, SelectionChange change) =>
      mergeAntigravitySelection(selection(ref), change.selection);
  AntigravityInteraction? request(SessionRef ref, InteractionId id) =>
      _watches[ref]?.events?.pending.values
          .where((i) => i.request.id == id)
          .firstOrNull;
  InteractionRequest? interaction(SessionRef ref, InteractionId id) =>
      request(ref, id)?.request;
  bool canAutoApprove(SessionRef ref, InteractionId id) =>
      isAttached(ref) &&
      !isReadOnly(ref) &&
      !stopRequested(ref) &&
      request(ref, id)?.allowAll() != null;
  bool canLoadOlder(SessionRef ref) => false;
  bool isLoadingOlder(SessionRef ref) => false;
  Future<void> loadOlder(SessionRef ref) async {}

  Future<List<AntigravityListing>> listSessions({
    Iterable<String> directories = const [],
  }) async {
    final rows = await history.list({..._directories.values, ...directories});
    final result = <AntigravityListing>[];
    for (final row in rows) {
      final info = row.summary.info;
      final id = info.ref.nativeId;
      final cwd = info.project!.canonicalDirectory;
      _directories[id] = cwd;
      final watch = _watches[info.ref];
      if (watch != null) {
        observeListed(info.ref, directory: cwd);
        if (watch.title == null) observeListed(info.ref, title: info.title);
      }
      final title = watch?.title;
      result.add(
        title == null || title == info.title
            ? row
            : (
                summary: retitledAntigravitySummary(row.summary, title),
                owned: row.owned,
                run: row.run,
              ),
      );
    }
    return result;
  }

  AntigravityWatch _open(SessionRef ref, String? directory, String? title) {
    if (_closed ||
        ref.harnessRef != harness ||
        !isAntigravityId(ref.nativeId)) {
      throw ArgumentError('Invalid session');
    }
    final w = AntigravityWatch(
      ref,
      directory ?? _directories[ref.nativeId],
      title,
    );
    _watches[ref] = w;
    _unwatched.remove(ref.nativeId);
    store.open(ref);
    return w;
  }

  void watch(SessionRef ref, {String? directory, String? title}) {
    if (_closed) return;
    final current = _watches[ref];
    if (current != null) {
      current.holds++;
      observeListed(ref, title: title, directory: directory);
      return;
    }
    final w = _open(ref, directory, title);
    unawaited(w.serial(() => _hydrate(w)));
  }

  /// What the session list read for [ref], while a watch is open.
  void observeListed(SessionRef ref, {String? title, String? directory}) {
    final w = _watches[ref];
    if (_closed || w == null) return;
    if (directory != null && directory.startsWith('/')) {
      w.directory ??= directory;
      _directories[ref.nativeId] = directory;
    }
    final listed = title?.trim();
    final retitled = listed != null && listed.isNotEmpty && listed != w.title;
    if (retitled) w.title = listed;
    if (!retitled || store.peek(ref) == null) return;
    store.apply(
      ref,
      SessionInfoChanged(meta: _meta(w, 'listing'), info: _info(w)),
    );
    _mark(w);
  }

  /// Hydration starts as soon as a watch opens; kept for shape parity.
  void prioritize(SessionRef? ref) {}

  /// Applies an event the app already knows locally, in this watch's stream.
  void apply(SessionRef ref, SessionEvent Function(EventMeta meta) event) {
    final w = _watches[ref];
    if (_closed || w == null) return;
    store.apply(ref, event(_meta(w, 'local')));
    _mark(w);
  }

  /// Re-reads CodeWalk's ownership marker and CLI presence lock; true when
  /// writability or external lock state changed.
  Future<bool> refreshOwnership(SessionRef ref) async {
    final w = _watches[ref];
    if (_closed || w == null) return false;
    return w.serial(() async {
      if (!_current(w)) return false;
      final state = await runs.session(ref.nativeId);
      final (owned, held) = (state.owned, state.held);
      if (!_current(w) || (owned == w.owned && held == w.heldExternally)) {
        return false;
      }
      w.owned = owned;
      w.heldExternally = held;
      w.heldStampedAt = held ? _now() : null;
      if (store.peek(ref) != null) {
        store.apply(
          ref,
          SessionInfoChanged(meta: _meta(w, 'ownership'), info: _info(w)),
        );
      }
      _mark(w);
      return true;
    });
  }

  void unwatch(SessionRef ref) {
    final w = _watches[ref];
    if (w == null || --w.holds > 0) return;
    _watches.remove(ref);
    _unwatched[ref.nativeId] = _now();
    unawaited(w.detach());
    store.close(ref);
  }

  Future<void> refresh(SessionRef ref, {bool replace = false}) async {
    final w = _watches[ref];
    if (w != null) {
      await w.serial(() async {
        w.resetRetry();
        await _hydrate(w);
      });
    }
  }

  Future<void> reattach(SessionRef ref) => refresh(ref);
  Future<void> finishCreating(SessionRef ref) async {
    await _watches[ref]?.queue;
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _timer?.cancel();
    _sweep?.cancel();
    final watches = _watches.values.toList();
    _watches.clear();
    await Future.wait(watches.map((w) => w.detach()));
    store.clear();
    await _changed.close();
    await _lists.close();
  }

  Future<String> _resolve(String? directory) async {
    if (directory == null || !directory.startsWith('/')) {
      throw const Unavailable('projectDirectoryUnavailable');
    }
    final resolver = resolveLaunchDirectory;
    if (resolver == null && runs.shell is! SshAntigravityShell) {
      return directory;
    }
    try {
      final resolved = await resolver?.call(directory);
      if (resolved != null && resolved.startsWith('/')) return resolved;
    } on Object {
      // Preserve the draft if SFTP cannot verify the project.
    }
    throw const Unavailable('projectDirectoryUnavailable');
  }

  Future<AntigravityCreateResult> create({
    required ProjectRef project,
    Selection? selection,
    CommandId? id,
    String? title,
  }) => _create(project, selection, id, title, null);
  Future<AntigravityCreateResult> fork(
    SessionRef source, {
    String? title,
    String? directory,
    Selection? selection,
    CommandId? id,
  }) async {
    final cwd =
        directory ??
        _watches[source]?.directory ??
        _directories[source.nativeId] ??
        (await runs.directories())[source.nativeId];
    return _create(
      ProjectRef(source.host, cwd ?? 'unavailable'),
      selection,
      id,
      title,
      source,
    );
  }

  Future<AntigravityCreateResult> _create(
    ProjectRef project,
    Selection? selection,
    CommandId? id,
    String? title,
    SessionRef? source,
  ) async {
    final command = id ?? CommandId(antigravityNewId());
    var ref = SessionRef(harness.host, harness.harness, antigravityNewId());
    ProjectRef? created;
    try {
      if (_closed ||
          project.host != harness.host ||
          (source != null && source.harnessRef != harness)) {
        throw const Unavailable('wrongHarness');
      }
      if (selection != null) validateAntigravitySelection(selection);
      final cwd = await _resolve(project.canonicalDirectory);
      if (_closed) throw const Unavailable('closed');
      final result = await history.create(cwd, source: source?.nativeId);
      ref = SessionRef(harness.host, harness.harness, result.id);
      created = ProjectRef(harness.host, cwd);
      if (_closed) throw const Unavailable('closed');
      _directories[result.id] = cwd;
      final w = _open(ref, cwd, title);
      _lists.add(AntigravityListChange.sessions);
      await w.serial(() async {
        await _hydrate(w, page: source == null ? result.page : null);
        if (!_current(w) || w.phase != AntigravityWatchPhase.live) {
          throw const Unavailable('historyUnavailable');
        }
        if (selection != null) {
          final chosen = mergeAntigravitySelection(w.selection, selection);
          w.catalog?.reapply(ref.nativeId, chosen);
          await _rememberSelection(w, chosen);
          _choose(w, chosen);
        }
        if (source == null) await _ensureRun(w, cwd: cwd);
      });
      return (
        ref: ref,
        project: created,
        receipt: acceptedReceipt(ref, command, result.id),
      );
    } on Object catch (error) {
      return (
        ref: ref,
        project: created,
        receipt: created == null
            ? failedReceipt(ref, command, error)
            : CommandReceipt.uncertain(
                id: command,
                owner: SessionOwner(ref),
                reason: 'sessionCreated',
              ),
      );
    }
  }

  Future<CommandReceipt> _mutate(
    SessionRef ref,
    CommandId id,
    Future<CommandReceipt> Function(AntigravityWatch w) action, {
    bool allowClaim = false,
    bool allowWhenHeld = false,
    bool urgent = false,
  }) async {
    final w = _watches[ref];
    if (w == null) {
      return failedReceipt(ref, id, const Unavailable('notWatched'));
    }
    if (urgent && w.urgent++ == 0) unawaited(_hurry(w));
    return w.serial(() async {
      if (urgent) w.urgent--;
      try {
        if (!_current(w) ||
            w.phase != AntigravityWatchPhase.live ||
            (w.heldExternally && !allowWhenHeld) ||
            (!w.owned && !allowClaim)) {
          throw Unavailable(
            w.heldExternally ? 'heldExternally' : 'ownershipUnavailable',
          );
        }
        for (var tries = 1; ; tries++) {
          try {
            return await action(w);
          } on AntigravitySendOutcome catch (outcome) {
            if (outcome == AntigravitySendOutcome.unanswered) {
              // A change unknown here so far: read it, to follow its reply.
              if (w.urgent == 0) await _sync(w);
              throw const Unavailable('selectionUnanswered');
            }
            // Nothing was written: try again on a run that knows it all.
            if (outcome != AntigravitySendOutcome.stale || tries == 3) rethrow;
            await _replaceRun(w);
          }
        }
      } on Object catch (error) {
        return failedReceipt(ref, id, error);
      }
    });
  }

  Future<CommandReceipt> send(
    SessionRef ref,
    CommandId id, {
    String text = '',
    Iterable<AntigravityImage> images = const [],
    Iterable<AntigravityResource> resources = const [],
    String? advertisedCommand,
  }) => _mutate(ref, id, allowClaim: true, (w) async {
    void checkCommand() {
      if (advertisedCommand == null) return;
      if (!w.commands.any((command) => command.id == advertisedCommand)) {
        throw const Unavailable('commandUnavailable');
      }
      final state = store.peek(ref);
      if (state?.execution?.kind.known != ExecutionKind.idle ||
          state!.pending.isNotEmpty) {
        throw const Unavailable('sessionBusy');
      }
    }

    checkCommand();
    final blocks = antigravityPrompt(text, images, resources);
    if (blocks.isEmpty) throw ArgumentError();
    if ((images.isNotEmpty && w.features?.image != true) ||
        (resources.isNotEmpty && w.features?.embeddedContext != true)) {
      throw const Unavailable('unsupportedAttachment');
    }
    try {
      await _ensureRun(w);
    } on Object catch (error) {
      // Whatever became of the run, this message was not written.
      if (error is TimeoutException ||
          error == AntigravitySendOutcome.uncertain) {
        throw const Unavailable('relaunchFailed');
      }
      rethrow;
    }
    await _requireAnswered(w);
    checkCommand();
    final call = AcpRequest(_ids.next(), AcpMethod.prompt, {
      'sessionId': ref.nativeId,
      'prompt': blocks,
    });
    _access.admit(w);
    return _send(w, id, call);
  });
  Future<CommandReceipt> interrupt(SessionRef ref, CommandId id) {
    final urgent = _watches[ref]?.events?.activePromptId != null;
    return _mutate(ref, id, allowWhenHeld: true, urgent: urgent, (w) async {
      if (w.events?.activePromptId == null) throw const Unavailable('idle');
      return _send(
        w,
        id,
        AcpNotification(AcpMethod.cancel, {'sessionId': ref.nativeId}),
      );
    });
  }

  Future<CommandReceipt> stopRun(SessionRef ref, CommandId id) =>
      _mutate(ref, id, allowWhenHeld: true, urgent: true, (w) async {
        final live = w.run == null
            ? (await runs.listRuns(
                ref.nativeId,
              )).where((r) => r.alive).firstOrNull
            : null;
        final run =
            w.run ??
            (live == null
                ? throw const Unavailable('runDead')
                : await runs.open(sessionId: ref.nativeId, runId: live.runId));
        // One that had already ended is as good as stopped; a failure throws.
        await run.stop();
        await _hydrate(w);
        if (!_closed) _lists.add(AntigravityListChange.runs);
        return acceptedReceipt(ref, id);
      });

  /// Ends the run that still owes the reply to a selection change, unless
  /// something happened in it since it was read.
  Future<CommandReceipt> stopUnanswered(SessionRef ref, CommandId id) =>
      _mutate(ref, id, (w) async {
        final run = w.run, read = w.journal;
        if (run == null || read == null || !w.unanswered) {
          throw const Unavailable('idle');
        }
        final stopped = await run.stop(
          ifUnchanged: (inSize: read.inSize, outSize: read.outSize),
        );
        await _hydrate(w);
        if (!stopped) throw const Unavailable('sessionBusy');
        if (!_closed) _lists.add(AntigravityListChange.runs);
        return acceptedReceipt(ref, id);
      });

  Future<CommandReceipt> answer(
    SessionRef ref,
    InteractionId id,
    InteractionResponse? response, {
    CommandId? command,
    bool Function()? isCurrent,
    bool decline = false,
  }) {
    final key = command ?? CommandId(antigravityNewId());
    return _mutate(ref, key, (w) async {
      final pending = request(ref, id);
      if (!isAttached(ref) || pending == null || isCurrent?.call() == false) {
        throw const Unavailable('requestClosed');
      }
      final body = decline
          ? pending.decline()
          : response == null
          ? pending.cancel()
          : pending.answer(response);
      return _send(w, key, AcpResponse(pending.rpcId, body));
    });
  }

  Future<List<CommandReceipt>> allowAll(
    SessionRef ref, {
    required bool clientAttached,
  }) async {
    final results = <CommandReceipt>[];
    if (!clientAttached) return results;
    final pending = _watches[ref]?.events?.pending.values.toList() ?? [];
    for (final item in pending) {
      final id = item.request.id;
      if (!canAutoApprove(ref, id)) continue;
      results.add(
        await answer(
          ref,
          id,
          ApprovalResponse(item.request.automaticChoice!.id),
          isCurrent: () => canAutoApprove(ref, id),
        ),
      );
    }
    return results;
  }

  Future<CommandReceipt> setModel(SessionRef ref, String model, CommandId id) =>
      select(ref, SelectionChange(selection: Selection(modelId: model)), id);
  Future<CommandReceipt> setEffort(
    SessionRef ref,
    String? effort,
    CommandId id,
  ) => select(ref, SelectionChange(selection: Selection(effort: effort)), id);
  Future<CommandReceipt> setPermissionMode(
    SessionRef ref,
    String mode,
    CommandId id,
  ) => select(ref, SelectionChange(selection: Selection(modeId: mode)), id);
  Future<CommandReceipt> select(
    SessionRef ref,
    SelectionChange change,
    CommandId id,
  ) => _mutate(ref, id, allowClaim: true, (w) async {
    try {
      return await _select(w, change, id);
    } finally {
      w.settled = false;
    }
  });

  Future<CommandReceipt> _select(
    AntigravityWatch w,
    SelectionChange change,
    CommandId id,
  ) async {
    final ref = w.ref;
    if (w.urgent > 0) throw AntigravitySendOutcome.rejected;
    if (w.stale != null) await _ensureRun(w);
    await _requireAnswered(w);
    final next = mergeAntigravitySelection(w.selection, change.selection);
    final catalog = w.catalog;
    if (catalog == null) throw const Unavailable('catalogUnavailable');
    final calls = catalog.reapply(
      ref.nativeId,
      next,
      current: w.run == null ? const Selection() : w.selection,
    );
    if (!w.owned) {
      final cwd = await _resolve(w.directory);
      _check(w);
      await _claim(w, cwd);
    }
    if (w.run == null || calls.isEmpty) {
      await _rememberSelection(w, next);
      _choose(w, next);
      return acceptedReceipt(ref, id);
    }
    await _controls(w, _ids.requests(calls));
    return acceptedReceipt(ref, id);
  }

  Future<CommandReceipt> setAgent(
    SessionRef ref,
    String agent,
    CommandId id,
  ) async => failedReceipt(ref, id, const Unavailable('agentUnavailable'));

  Future<CommandReceipt> cancelQueued(
    SessionRef ref,
    CommandId id,
    ItemId input,
  ) async => failedReceipt(ref, id, const Unavailable('queueUnsupported'));

  Future<CommandReceipt> stopTask(
    SessionRef ref,
    CommandId id,
    WorkId task,
  ) async => failedReceipt(ref, id, const Unavailable('taskUnsupported'));

  Future<CommandReceipt> rewindFiles(
    SessionRef ref,
    CommandId id,
    ItemId checkpoint,
  ) async => failedReceipt(ref, id, const Unavailable('rewindUnsupported'));

  Future<AntigravityMutationOutcome> rename(
    SessionRef ref,
    String title,
  ) async => AntigravityMutationOutcome.unavailable;

  Future<AntigravityMutationOutcome> delete(SessionRef ref) async =>
      AntigravityMutationOutcome.unavailable;

  Future<AntigravitySweepResult> sweepIdleRuns() async {
    if (_closed) {
      return (stoppedRunIds: const <String>[], pruned: const <String>[]);
    }
    SessionRef refOf(AntigravityRunState state) =>
        SessionRef(harness.host, harness.harness, state.sessionId);
    bool unused(AntigravityRunState state) =>
        !_closed && !_watches.containsKey(refOf(state));
    final stopped = <String>[];
    for (final state in await runs.listRuns()) {
      if (!state.alive || !unused(state)) continue;
      final unwatched = _unwatched[state.sessionId];
      final since = unwatched != null && unwatched.isAfter(state.lastActivity)
          ? unwatched
          : state.lastActivity;
      if (_now().difference(since) < idleUnwatchedLimit &&
          state.outSize <= rotateOutBytes) {
        continue;
      }
      if (await runs.stopIdle(state, onlyIf: () => unused(state))) {
        stopped.add(state.runId);
        _unwatched.remove(state.sessionId);
      }
    }
    if (stopped.isNotEmpty && !_closed) _lists.add(AntigravityListChange.runs);
    return (stoppedRunIds: stopped, pruned: await runs.prune());
  }
}

extension _Engine on AntigravitySessions {
  bool _current(AntigravityWatch w) =>
      !_closed && identical(_watches[w.ref], w);
  void _check(AntigravityWatch w) {
    if (!_current(w)) throw const Unavailable('notWatched');
  }

  void _mark(AntigravityWatch w) {
    if (_current(w)) _changed.add(w.ref);
  }

  StreamPosition _next() =>
      StreamPosition(id: 'antigravity', epoch: 'acp', seq: BigInt.from(++_seq));
  EventMeta _meta(AntigravityWatch w, String type) => EventMeta(
    owner: SessionOwner(w.ref),
    position: _next(),
    receivedAt: _now(),
    source: SourceProvenance(
      harness: harness,
      version: version,
      nativeType: type,
    ),
  );
  void _choose(AntigravityWatch w, Selection selection) {
    _check(w);
    w.catalog?.reapply(w.ref.nativeId, selection);
    w.selection = selection;
    store.apply(
      w.ref,
      SelectionChanged(meta: _meta(w, 'selection'), selection: selection),
    );
    _mark(w);
  }

  SessionInfo _info(AntigravityWatch w) {
    final directory = w.directory ?? _directories[w.ref.nativeId];
    return SessionInfo(
      ref: w.ref,
      title: w.title ?? 'Antigravity',
      project: directory == null ? null : ProjectRef(harness.host, directory),
      ownership: antigravityOwnership(
        w.owned,
        w.run?.runId,
        _now(),
        held: w.heldExternally,
      ),
    );
  }

  Future<void> _hydrate(
    AntigravityWatch w, {
    AntigravityHistoryPage? page,
  }) async {
    if (!_current(w)) return;
    w.phase = AntigravityWatchPhase.reading;
    _mark(w);
    final ref = w.ref;
    final start = _next();
    final boundary = SnapshotBoundary(
      owner: SessionOwner(ref),
      hydrationGeneration: '${start.seq}',
      readStart: start,
      readStartedAt: _now(),
      authority: const OpenValue.known(SnapshotAuthority.authoritative),
    );
    try {
      await w.detach();
      // Should the run end without an answer, what it confirmed is left.
      if (w.unanswered) w.unsaved ??= w.read;
      w.run = null;
      w.stale = null;
      w.events = null;
      w.journal = null;
      w.resumed = false;
      // A page comes from the create that just claimed this session, after
      // checking that no CLI holds it; launching checks again. Otherwise read
      // the state before the history: a run found alive is journaled from its
      // own start, and one started meanwhile refuses a second launch.
      final state = page == null ? await runs.session(ref.nativeId) : null;
      _check(w);
      w.owned = state?.owned ?? true;
      w.heldExternally = state?.held ?? false;
      w.heldStampedAt = w.heldExternally ? _now() : null;
      _mark(w);
      final cwd = state?.directory ?? w.directory;
      if (cwd == null) throw const Unavailable('projectDirectoryUnavailable');
      w.directory = _directories[ref.nativeId] = cwd;
      final loaded = page ?? await history.newest(ref.nativeId, directory: cwd);
      _check(w);
      w.title = loaded.title ?? w.title;
      w.features = loaded.features;
      w.commands = loaded.commands;
      w.catalog = loaded.catalog;
      w.saved = state?.selection?.trim();
      w.historyLength = loaded.items.length;
      AntigravityJournal? journal;
      final live = w.owned
          ? state?.runs.where((r) => r.alive).firstOrNull
          : null;
      final alone = live == null || live.stale;
      if (alone) {
        // What is on disk goes further than a stale run, which is as good as
        // ended. Looking at the session is no reason to end it.
        w.stale = live;
        w.lastStep = live?.lastStep ?? 0;
        // No run tells the selection, so the saved one counts: another client
        // may have changed it. First save what is still owed.
        if (w.unsaved != null && await _saveConfirmed(w)) w.unsaved = null;
      } else {
        final run = await runs.open(sessionId: ref.nativeId, runId: live.runId);
        try {
          journal = await run.journal();
          w
            ..run = run
            ..skips = live.skips;
        } on AntigravityRunException catch (e) {
          if (e.exitCode != 5) rethrow;
          // Missing log: show history, but never admit a second writer.
        } on FormatException {
          // A truncated log cannot prove a prompt or permission is open.
        }
        if (journal == null) w.deferRetry(_now());
      }
      if (alone ? w.unsaved == null : w.syncedAt == null) {
        w.selection = rememberedAntigravitySelection(w.catalog, w.saved);
      }
      _check(w);
      // A load coalesces text and omits images. Its stable prefix ends at
      // the ordinal recorded before resume. Replace only the run's suffix.
      final length = journal == null || journal.outSize == 0
          ? loaded.items.length
          : journal.historyLength.clamp(0, loaded.items.length);
      store.open(ref);
      store.startHydration(
        ref,
        generation: boundary.hydrationGeneration,
        readStart: start,
      );
      store.applySnapshot(
        ref,
        antigravitySnapshot(
          _info(w),
          selection: w.selection,
          items: loaded.items.take(length),
          boundary: boundary,
        ),
      );
      if (loaded.usage case final usage?) {
        store.apply(
          ref,
          UsageObserved(meta: _meta(w, 'usage_update'), observation: usage),
        );
      }
      if (w.run != null && journal != null) {
        _projector(w, length);
        await _consume(w, journal);
        await _follow(w);
      }
      if (alone) {
        w.resetRetry();
        w.controls.clear();
        w.lost = const {};
        w.settled = true;
      }
      _check(w);
      w.syncedAt = _now();
      w.phase = AntigravityWatchPhase.live;
    } on Object {
      w.deferRetry(_now());
      w.phase = AntigravityWatchPhase.failed;
      w.run = null;
      w.events = null;
      w.journal = null;
      w.resumed = false;
      await w.detach();
    } finally {
      _mark(w);
    }
  }

  /// Saves what the next run starts with.
  Future<void> _rememberSelection(
    AntigravityWatch w,
    Selection selection,
  ) async {
    final value = encodeAntigravitySelection(selection);
    try {
      if (!await runs.saveSelection(w.ref.nativeId, value, read: w.read)) {
        throw const AntigravityRunException('save selection', 12);
      }
    } on AntigravityRunException catch (error) {
      if (error.exitCode == 9) _refuseHeld(w);
      rethrow;
    }
    w
      ..saved = value
      ..unsaved = null;
  }

  /// Takes the server's copy of the selection, which another device may have
  /// changed while no run tells it.
  void _takeSaved(AntigravityWatch w) {
    final next = rememberedAntigravitySelection(w.catalog, w.saved);
    final known = w.settled;
    w
      ..unsaved = null
      ..settled = true;
    if (encodeAntigravitySelection(next) !=
        encodeAntigravitySelection(w.selection)) {
      _choose(w, next);
    } else if (!known) {
      _mark(w);
    }
  }

  /// Saves what the run confirmed, and tells whether that is outdated. The
  /// outcome of the change matters more than this copy, so what fails is only
  /// tried again with a later read.
  Future<bool> _saveConfirmed(AntigravityWatch w) async {
    final value = encodeAntigravitySelection(w.selection);
    if (value != w.saved) {
      w.exchanging = true;
      try {
        if (!await runs.saveSelection(
          w.ref.nativeId,
          value,
          confirmed: true,
          read: w.unsaved,
        )) {
          return true;
        }
      } on Object {
        return false;
      } finally {
        w.exchanging = false;
      }
      w.saved = value;
    }
    w.unsaved = null;
    return false;
  }

  void _projector(AntigravityWatch w, int first) {
    w.events = AntigravityEvents(
      session: w.ref,
      runId: w.run!.runId,
      version: version,
      info: _info(w),
      catalog: w.catalog,
      firstOrdinal: first,
    );
    w.journal = null;
    w.controls.clear();
    w.resumed = false;
  }

  void _stampOwnership(AntigravityWatch w) {
    if (!_current(w)) return;
    if (w.heldExternally) w.heldStampedAt = _now();
    if (store.peek(w.ref) != null) {
      store.apply(
        w.ref,
        SessionInfoChanged(meta: _meta(w, 'ownership'), info: _info(w)),
      );
    }
    _mark(w);
  }

  void _markHeld(AntigravityWatch w) {
    w.heldExternally = true;
    _stampOwnership(w);
  }

  Future<void> _claim(AntigravityWatch w, String cwd) async {
    try {
      await runs.own(w.ref.nativeId, cwd);
      _check(w);
      w.owned = true;
      w.heldExternally = false;
      w.heldStampedAt = null;
      _lists.add(AntigravityListChange.sessions);
      _stampOwnership(w);
    } on AntigravityRunException catch (error) {
      if (error.exitCode != 9) rethrow;
      _check(w);
      _markHeld(w);
      throw const Unavailable('heldExternally');
    }
  }

  Never _refuseHeld(AntigravityWatch w) {
    _check(w);
    _markHeld(w);
    throw const Unavailable('heldExternally');
  }

  /// [cwd] is the launch directory when the caller just resolved it. Of runs
  /// that another program left behind, [tries] are replaced at most.
  Future<void> _ensureRun(
    AntigravityWatch w, {
    String? cwd,
    int tries = 3,
  }) async {
    _check(w);
    if (w.run != null) {
      AntigravityRunState? state;
      try {
        state = await w.run!.state();
      } on AntigravityRunException catch (error) {
        if (error.exitCode != 4) rethrow;
      }
      if (state == null ||
          !state.alive ||
          state.outSize < (w.journal?.outSize ?? 0)) {
        await _hydrate(w);
        // Another client may have started one meanwhile: look at it as well.
        if (w.run != null && w.stale == null) {
          if (tries == 0) throw const Unavailable('runNotReady');
          return _ensureRun(w, cwd: cwd, tries: tries - 1);
        }
      } else if (state.stale) {
        w.stale = state;
      } else {
        await _access.settle(w, state);
      }
    }
    if (w.stale != null) return _replaceRun(w, tries);
    _check(w);
    if (w.phase != AntigravityWatchPhase.live) {
      throw const Unavailable('ownershipUnavailable');
    }
    if (w.heldExternally) {
      throw const Unavailable('heldExternally');
    }
    if (w.run != null) {
      if ((await runs.held([w.ref.nativeId])).contains(w.ref.nativeId)) {
        _refuseHeld(w);
      }
      _check(w);
      if (!w.resumed || w.attachment == null) {
        throw const Unavailable('runNotReady');
      }
      _access.admit(w);
      return;
    }
    if (w.features?.resume != true) {
      throw const Unavailable('resumeUnavailable');
    }
    cwd ??= await _resolve(w.directory);
    _check(w);
    if (!w.owned) await _claim(w, cwd);
    // Before the new run reports its own.
    if (w.unsaved != null && await _saveConfirmed(w)) {
      w.saved = (await runs.session(w.ref.nativeId)).selection?.trim();
      _takeSaved(w);
    }
    final chosen = w.selection, owed = w.unsaved;
    final skips = _access.skips(w);
    Future<void> startAsking() =>
        _access.ask(w.ref, () => _ensureRun(w, cwd: cwd, tries: tries));
    final AntigravityRun run;
    try {
      run = await runs.launch(
        agyPath: agyPath,
        sessionId: w.ref.nativeId,
        projectDir: cwd,
        historyLength: w.historyLength,
        skipPermissions: skips,
      );
    } on AntigravityRunException catch (error) {
      if (error.exitCode == 9) {
        _markHeld(w);
        throw const Unavailable('heldExternally');
      }
      if (skips && error.exitCode == antigravityEndedAtOnce) {
        return startAsking();
      }
      rethrow;
    }
    if (!run.launched) {
      await _hydrate(w);
      if (w.stale != null) return _replaceRun(w, tries);
      if (!w.resumed || w.attachment == null) {
        throw const Unavailable('runNotReady');
      }
      _access.admit(w);
      return;
    }
    try {
      _check(w);
      w
        ..run = run
        ..skips = skips
        ..launching = true;
      _projector(w, w.historyLength);
      final resumed = await _controls(w, [
        AcpRequest.initialize(_ids.next()),
        AcpRequest(_ids.next(), AcpMethod.resume, {
          'sessionId': w.ref.nativeId,
          'cwd': cwd,
          'mcpServers': [],
        }),
      ], feature: 'resume');
      // Only what this reply reports is known of the new run.
      final reported = AntigravityModels.fromResult(object(resumed.result));
      final calls = w.catalog?.reapply(
        w.ref.nativeId,
        chosen,
        current: reported.selection,
      );
      if (calls != null && calls.isNotEmpty) {
        await _controls(w, _ids.requests(calls));
      }
      w.launching = false;
      if (w.unsaved != null) await _saveConfirmed(w);
      await _follow(w);
      _check(w);
      store.apply(
        w.ref,
        SessionInfoChanged(meta: _meta(w, 'launch'), info: _info(w)),
      );
      _lists.add(AntigravityListChange.runs);
      _mark(w);
    } on Object {
      final refused = skips && await _access.refused(run);
      w
        ..selection = chosen
        ..unsaved = owed
        ..run = null
        ..launching = false;
      w.controls.clear();
      await w.detach();
      // The failed run may have shown its own.
      if (_current(w)) {
        final meta = _meta(w, 'selection');
        store.apply(w.ref, SelectionChanged(meta: meta, selection: chosen));
      }
      try {
        await run.stop();
      } on Object {
        // The run may already be gone; keep the original failure.
      }
      if (refused && _current(w)) return startAsking();
      rethrow;
    }
  }

  /// Ends the run that does not know what another program added, and starts
  /// one that reads it. The caller did not write yet, so a failure here is
  /// never uncertain.
  Future<void> _replaceRun(AntigravityWatch w, [int tries = 3]) async {
    try {
      if (w.stale == null) {
        // It may be busy by now, with the prompt of another client.
        final state = await w.run?.state();
        if (state != null && state.alive && state.stale) w.stale = state;
      }
      if (w.stale case final old?) {
        if (tries-- == 0) throw const Unavailable('runNotReady');
        if ((await runs.held([w.ref.nativeId])).contains(w.ref.nativeId)) {
          _refuseHeld(w);
        }
        final run = await runs.open(sessionId: old.sessionId, runId: old.runId);
        // Refused if it ended or was used since: reading again tells.
        await run.stop(ifUnchanged: (inSize: old.inSize, outSize: old.outSize));
        await _hydrate(w);
        _check(w);
      }
      await _ensureRun(w, tries: tries);
    } on Object catch (error) {
      // Still attached: the next look at the run then shows what is on disk.
      if (w.run != null) w.stale = null;
      if (error case Unavailable(reason: 'permissionsUnsettled')) rethrow;
      throw Unavailable(w.heldExternally ? 'heldExternally' : 'relaunchFailed');
    }
  }

  /// Stopping never waits for the reply to a selection change: the queue is
  /// behind it, so ask it to give up from outside the queue. It is asked until
  /// it does, since the server may not know of the exchange yet.
  Future<void> _hurry(AntigravityWatch w) async {
    while (w.exchanging && w.urgent > 0) {
      try {
        await w.run?.yieldExchange();
      } on Object {
        // Whatever ended this trip may not have ended the exchange.
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  }

  /// Nothing may be built on a selection that a late reply can still change.
  Future<void> _requireAnswered(AntigravityWatch w) async {
    if (!w.unanswered) return;
    if (w.urgent > 0) throw AntigravitySendOutcome.rejected;
    await _sync(w);
    _check(w);
    if (w.unanswered || w.phase != AntigravityWatchPhase.live) {
      throw const Unavailable('selectionUnanswered');
    }
  }

  /// Sends [calls] as one server trip and returns the last reply. The server
  /// checks the presence lock before each write. With a stop or interrupt
  /// waiting nothing is sent.
  Future<AcpResponse> _controls(
    AntigravityWatch w,
    List<AcpRequest> calls, {
    String feature = '',
  }) async {
    _check(w);
    if (w.urgent > 0) throw AntigravitySendOutcome.rejected;
    final AntigravityJournal journal;
    final bool held;
    w.exchanging = true;
    try {
      (:journal, :held) = await w.run!.exchange(
        calls,
        after: w.journal,
        answerTimeout: controlAnswerTimeout,
        feature: feature,
      );
    } on AntigravitySendOutcome catch (outcome) {
      if (outcome == AntigravitySendOutcome.uncertain) {
        w.lost = {for (final call in calls) call.id};
      }
      rethrow;
    } finally {
      w.exchanging = false;
    }
    await _consume(w, journal);
    if (held) _refuseHeld(w);
    final replies = {
      for (final entry in journal.entries)
        if (entry.message case final AcpResponse reply when !entry.sent)
          reply.id: reply,
    };
    for (final call in calls) {
      final reply = replies[call.id];
      if (reply == null) throw TimeoutException('ACP control timeout');
      if (reply.error case final error?) {
        throw AntigravityRunException(call.method, error.code);
      }
      if (call.method == AcpMethod.initialize && w.features?.resume != true) {
        throw const Unavailable('resumeUnavailable');
      }
    }
    return replies[calls.last.id]!;
  }

  Future<CommandReceipt> _send(
    AntigravityWatch w,
    CommandId id,
    AcpMessage msg,
  ) async {
    _check(w);
    final run = w.run;
    if (run == null || w.attachment == null) {
      throw const Unavailable('notAttached');
    }
    final outcome = msg is AcpResponse
        ? await run.sendAnswer(msg.id, msg.encode())
        : await run.sendLine(msg.encode());
    if (outcome == AntigravitySendOutcome.dead) {
      await _hydrate(w);
      throw const Unavailable('runDead');
    }
    if (outcome == AntigravitySendOutcome.stale ||
        outcome == AntigravitySendOutcome.unanswered) {
      throw outcome;
    }
    if (_current(w)) await _sync(w);
    if (outcome != AntigravitySendOutcome.written) throw outcome;
    return acceptedReceipt(w.ref, id, msg is AcpRequest ? '${msg.id}' : null);
  }

  Future<void> _consume(AntigravityWatch w, AntigravityJournal journal) async {
    _check(w);
    final events = w.events!;
    final unknown = <AcpRequest>[];
    var confirmed = false;
    for (final entry in journal.entries) {
      final m = entry.message;
      if (entry.sent && m is AcpRequest && m.method != AcpMethod.prompt) {
        w.controls[m.id] = m;
        if (w.lost.contains(m.id)) {
          w
            ..lost = const {}
            ..settled = true;
        }
      }
      Selection? acknowledged;
      if (!entry.sent && m is AcpResponse) {
        final call = w.controls.remove(m.id);
        if (call?.method == AcpMethod.initialize) {
          if (!m.isProtocolV1) {
            throw const FormatException('Unsupported protocol');
          }
          w.features = AntigravityFeatures(object(m.result));
        }
        if (call?.method == AcpMethod.resume) w.resumed = m.error == null;
        if (call != null) {
          acknowledged = acknowledgedAntigravitySelection(call, m);
          confirmed |=
              call.method == AcpMethod.setConfigOption && m.error == null;
        }
      }
      final batch = events.project(
        m.raw,
        sent: entry.sent,
        next: _next,
        receivedAt: _now(),
      );
      for (final event in batch) {
        store.apply(w.ref, event);
        if (event is SessionInfoChanged) {
          w.title = event.info.title;
          _lists.add(AntigravityListChange.sessions);
        }
        if (event is SelectionChanged) w.selection = event.selection;
        if (event is ExecutionChanged) {
          _lists.add(AntigravityListChange.activity);
        }
      }
      if (acknowledged != null) {
        w.selection = mergeAntigravitySelection(w.selection, acknowledged);
        events.selected(w.selection);
        store.apply(
          w.ref,
          SelectionChanged(meta: _meta(w, 'config'), selection: w.selection),
        );
      }
      if (!entry.sent && m is AcpRequest && !events.pending.containsKey(m.id)) {
        unknown.add(m);
      }
      if (entry.sent && m is AcpResponse) {
        unknown.removeWhere((r) => r.id == m.id);
      }
    }
    w.journal = journal.position;
    w.catalog = events.catalog ?? w.catalog;
    if (events.reportedCommands case final commands?) w.commands = commands;
    if (journal.entries.isNotEmpty) _mark(w);
    for (final request in unknown) {
      _check(w);
      await w.run!.sendAnswer(request.id, request.unsupported().encode());
    }
    if (confirmed || w.unsaved != null) w.unsaved = w.read;
    // A stop comes first, and reads again. A launch saves once it is done:
    // half of a selection is not what the next run should start with.
    if (w.unsaved != null && !w.unanswered && !w.launching && w.urgent == 0) {
      await _saveConfirmed(w);
    }
  }

  Future<void> _sync(AntigravityWatch w) async {
    if (!_current(w) || w.run == null) return;
    try {
      await _consume(w, await w.run!.journal(w.journal));
    } on Object {
      await _hydrate(w);
    }
  }

  Future<void> _follow(AntigravityWatch w) async {
    _check(w);
    final run = w.run!;
    final a = await run.attach(
      cursor: AntigravityCursor(runId: run.runId, offset: w.journal!.outSize),
    );
    if (!_current(w)) {
      await a.close();
      return;
    }
    w.attachment = a;
    void dropped() {
      if (!_current(w) || w.attachment != a) return;
      w.attachment = null;
      final delay = w.deferRetry(_now());
      _mark(w);
      unawaited(
        Future<void>.delayed(delay, () async {
          if (!_current(w)) return;
          await w.serial(() async {
            if (_current(w) &&
                w.attachment == null &&
                w.retryAt?.isAfter(_now()) != true) {
              await _hydrate(w);
            }
          });
        }),
      );
    }

    // Tail wakes the reader; the indexed journal supplies both directions,
    // including another client's steering and winning CAS answer.
    a.events.listen(
      (event) {
        if (w.attachment != a || !_current(w)) return;
        if (event is AntigravityResyncRequired) {
          dropped();
          return;
        }
        if (w.scheduled || a.cursor.offset <= (w.journal?.outSize ?? 0)) return;
        w.resetRetry();
        w.scheduled = true;
        unawaited(
          w.serial(() async {
            w.scheduled = false;
            // A reply read by the same trip that sent its call is not new.
            if (w.attachment == a &&
                a.cursor.offset > (w.journal?.outSize ?? 0)) {
              await _sync(w);
            }
          }),
        );
      },
      onDone: dropped,
      onError: (Object _) => dropped(),
    );
  }

  void _tick() {
    for (final w in _watches.values) {
      if (w.ticking ||
          (!w.owned &&
              !w.heldExternally &&
              w.phase == AntigravityWatchPhase.live) ||
          w.retryAt?.isAfter(_now()) == true) {
        continue;
      }
      w.ticking = true;
      unawaited(
        w.serial(() async {
          try {
            if (!_current(w)) return;
            final state = await runs.session(w.ref.nativeId);
            final held = state.held;
            if (!w.owned && w.heldExternally) {
              if (!held || w.phase == AntigravityWatchPhase.failed) {
                await _hydrate(w);
              } else if (w.heldStampedAt == null ||
                  _now().difference(w.heldStampedAt!) >=
                      const Duration(seconds: 60)) {
                _stampOwnership(w);
              }
              return;
            }
            if (held != w.heldExternally) {
              if (held && w.phase != AntigravityWatchPhase.failed) {
                _markHeld(w);
              } else {
                await _hydrate(w);
              }
              return;
            }
            if (held &&
                (w.heldStampedAt == null ||
                    _now().difference(w.heldStampedAt!) >=
                        const Duration(seconds: 60))) {
              _stampOwnership(w);
            }
            w.saved = state.selection?.trim();
            final live = state.runs.where((r) => r.alive).firstOrNull;
            final stale = w.stale;
            // Read what another program adds once it paused.
            final added =
                stale != null &&
                live?.lastStep != stale.lastStep &&
                live?.lastStep == w.lastStep;
            w.lastStep = live?.lastStep ?? 0;
            if (live?.runId != (w.run?.runId ?? stale?.runId) ||
                w.phase == AntigravityWatchPhase.failed ||
                (live?.stale ?? false) != (stale != null) ||
                added ||
                (live != null && stale == null && w.attachment == null)) {
              await _hydrate(w);
            } else if (live == null || stale != null) {
              if (w.unsaved == null || await _saveConfirmed(w)) _takeSaved(w);
            } else if ((w.unsaved != null && !w.unanswered) ||
                live.inSize != w.journal?.inSize ||
                live.outSize != w.journal?.outSize) {
              await _sync(w);
            }
          } on Object {
            // Preserve the follower on a transient status failure.
          } finally {
            w.ticking = false;
          }
        }),
      );
    }
  }
}
