import 'dart:async';
import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';

import 'antigravity_acp.dart';
import 'antigravity_cursor.dart';
import 'antigravity_events.dart';
import 'antigravity_history.dart';
import 'antigravity_interactions.dart';
import 'antigravity_models.dart';
import 'antigravity_projection_json.dart';
import 'antigravity_runs.dart';
import 'antigravity_scripts.dart';
import 'antigravity_shell.dart';

enum AntigravityWatchPhase { offline, reading, live, failed }

enum AntigravityListChange { sessions, runs, activity }

typedef AntigravityCreateResult = ({
  SessionRef ref,
  CommandReceipt receipt,
  ProjectRef? project,
});
typedef AntigravitySweepResult = ({
  List<String> stoppedRunIds,
  List<String> pruned,
});
typedef AntigravityImage = ({String mimeType, List<int> bytes});
typedef AntigravityResource = ({Uri uri, String mimeType, String text});

/// Antigravity has no ACP rename or delete method.
enum AntigravityMutationOutcome {
  applied,
  notFound,
  inUse,
  unavailable,
  refused,
}

/// One server. Each create/fork owns one watch, as does each explicit watch.
/// The app supplies its SFTP resolver for SSH launches.
final class AntigravitySessions {
  AntigravitySessions({
    required this.runs,
    required this.harness,
    required this.agyPath,
    this.resolveLaunchDirectory,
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
  final DateTime Function() _now;
  final Duration idleUnwatchedLimit, controlAnswerTimeout;
  final int rotateOutBytes;
  final _watches = <SessionRef, _Watch>{};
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

  bool stopRequested(SessionRef ref) =>
      store.peek(ref)?.execution?.kind.known == ExecutionKind.interrupting;
  OwnershipInfo? ownership(SessionRef ref) => store.peek(ref)?.info?.ownership;
  Selection selection(SessionRef ref) =>
      _watches[ref]?.selection ?? const Selection();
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
                summary: SessionSummary(
                  info: SessionInfo(
                    ref: info.ref,
                    title: title,
                    project: info.project,
                    ownership: info.ownership,
                    lineage: info.lineage,
                    metadata: info.metadata,
                  ),
                  execution: row.summary.execution,
                  updatedAt: row.summary.updatedAt,
                  createdAt: row.summary.createdAt,
                  outcome: row.summary.outcome,
                  view: row.summary.view,
                  archivedAt: row.summary.archivedAt,
                ),
                owned: row.owned,
                run: row.run,
              ),
      );
    }
    return result;
  }

  _Watch _open(SessionRef ref, String? directory, String? title) {
    if (_closed ||
        ref.harnessRef != harness ||
        !isAntigravityId(ref.nativeId)) {
      throw ArgumentError('Invalid session');
    }
    final w = _Watch(ref, directory ?? _directories[ref.nativeId], title);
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
      final owned = (await runs.owned(ref.nativeId)).contains(ref.nativeId);
      final held = (await runs.held([ref.nativeId])).contains(ref.nativeId);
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
      throw const _Unavailable('projectDirectoryUnavailable');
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
    throw const _Unavailable('projectDirectoryUnavailable');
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
        throw const _Unavailable('wrongHarness');
      }
      if (selection != null) _validateSelection(selection);
      final cwd = await _resolve(project.canonicalDirectory);
      if (_closed) throw const _Unavailable('closed');
      final result = await history.create(cwd, source: source?.nativeId);
      ref = SessionRef(harness.host, harness.harness, result.id);
      created = ProjectRef(harness.host, cwd);
      if (_closed) throw const _Unavailable('closed');
      _directories[result.id] = cwd;
      final w = _open(ref, cwd, title);
      _lists.add(AntigravityListChange.sessions);
      await w.serial(() async {
        await _hydrate(w, page: source == null ? result.page : null);
        if (!_current(w) || w.phase != AntigravityWatchPhase.live) {
          throw const _Unavailable('historyUnavailable');
        }
        if (selection != null) {
          final chosen = _merge(w.selection, selection);
          w.catalog?.reapply(ref.nativeId, chosen);
          await _rememberSelection(w, chosen);
          _choose(w, chosen);
        }
        if (source == null) await _ensureRun(w);
      });
      return (
        ref: ref,
        project: created,
        receipt: _accepted(ref, command, result.id),
      );
    } on Object catch (error) {
      return (
        ref: ref,
        project: created,
        receipt: created == null
            ? _failure(ref, command, error)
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
    Future<CommandReceipt> Function(_Watch w) action, {
    bool allowClaim = false,
    bool allowWhenHeld = false,
  }) async {
    final w = _watches[ref];
    if (w == null) return _failure(ref, id, const _Unavailable('notWatched'));
    return w.serial(() async {
      try {
        if (!_current(w) ||
            w.phase != AntigravityWatchPhase.live ||
            (w.heldExternally && !allowWhenHeld) ||
            (!w.owned && !allowClaim)) {
          throw _Unavailable(
            w.heldExternally ? 'heldExternally' : 'ownershipUnavailable',
          );
        }
        return await action(w);
      } on Object catch (error) {
        return _failure(ref, id, error);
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
        throw const _Unavailable('commandUnavailable');
      }
      final state = store.peek(ref);
      if (state?.execution?.kind.known != ExecutionKind.idle ||
          state!.pending.isNotEmpty) {
        throw const _Unavailable('sessionBusy');
      }
    }

    checkCommand();
    final blocks = [
      if (text.isNotEmpty) {'type': 'text', 'text': text},
      for (final image in images)
        {
          'type': 'image',
          'mimeType': image.mimeType,
          'data': base64Encode(image.bytes),
        },
      for (final resource in resources)
        {
          'type': 'resource',
          'resource': {
            'uri': resource.uri.toString(),
            'mimeType': resource.mimeType,
            'text': resource.text,
          },
        },
    ];
    if (blocks.isEmpty) throw ArgumentError();
    if ((images.isNotEmpty && w.features?.image != true) ||
        (resources.isNotEmpty && w.features?.embeddedContext != true)) {
      throw const _Unavailable('unsupportedAttachment');
    }
    await _ensureRun(w);
    checkCommand();
    final call = AcpRequest(_ids.next(), AcpMethod.prompt, {
      'sessionId': ref.nativeId,
      'prompt': blocks,
    });
    return _send(w, id, call);
  });
  Future<CommandReceipt> interrupt(SessionRef ref, CommandId id) =>
      _mutate(ref, id, allowWhenHeld: true, (w) async {
        if (w.events?.activePromptId == null) throw const _Unavailable('idle');
        return _send(
          w,
          id,
          AcpNotification(AcpMethod.cancel, {'sessionId': ref.nativeId}),
        );
      });
  Future<CommandReceipt> stopRun(SessionRef ref, CommandId id) =>
      _mutate(ref, id, allowWhenHeld: true, (w) async {
        final live = w.run == null
            ? (await runs.listRuns(
                ref.nativeId,
              )).where((r) => r.alive).firstOrNull
            : null;
        final run =
            w.run ??
            (live == null
                ? throw const _Unavailable('runDead')
                : await runs.open(sessionId: ref.nativeId, runId: live.runId));
        await run.stop();
        await _hydrate(w);
        if (!_closed) _lists.add(AntigravityListChange.runs);
        return _accepted(ref, id);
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
        throw const _Unavailable('requestClosed');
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
    final next = _merge(w.selection, change.selection);
    final catalog = w.catalog;
    if (catalog == null) throw const _Unavailable('catalogUnavailable');
    final calls = catalog.reapply(ref.nativeId, next);
    if (!w.owned) {
      final cwd = await _resolve(w.directory);
      _check(w);
      await _claim(w, cwd);
    }
    if (w.run != null) {
      if ((await runs.held([w.ref.nativeId])).contains(w.ref.nativeId)) {
        _check(w);
        _markHeld(w);
        throw const _Unavailable('heldExternally');
      }
      _check(w);
      for (final call in calls) {
        await _control(w, AcpRequest(_ids.next(), call.method, call.params));
      }
    }
    await _rememberSelection(w, next);
    _choose(w, next);
    return _accepted(ref, id);
  });

  Future<CommandReceipt> setAgent(
    SessionRef ref,
    String agent,
    CommandId id,
  ) async => _failure(ref, id, const _Unavailable('agentUnavailable'));

  Future<CommandReceipt> cancelQueued(
    SessionRef ref,
    CommandId id,
    ItemId input,
  ) async => _failure(ref, id, const _Unavailable('queueUnsupported'));

  Future<CommandReceipt> stopTask(
    SessionRef ref,
    CommandId id,
    WorkId task,
  ) async => _failure(ref, id, const _Unavailable('taskUnsupported'));

  Future<CommandReceipt> rewindFiles(
    SessionRef ref,
    CommandId id,
    ItemId checkpoint,
  ) async => _failure(ref, id, const _Unavailable('rewindUnsupported'));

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
    final stopped = <String>[];
    for (final state in await runs.listRuns()) {
      final ref = SessionRef(harness.host, harness.harness, state.sessionId);
      if (!state.alive || _closed || _watches.containsKey(ref)) continue;
      final unwatched = _unwatched[state.sessionId];
      final since = unwatched != null && unwatched.isAfter(state.lastActivity)
          ? unwatched
          : state.lastActivity;
      if (_now().difference(since) < idleUnwatchedLimit &&
          state.outSize <= rotateOutBytes) {
        continue;
      }
      final run = await runs.open(
        sessionId: state.sessionId,
        runId: state.runId,
      );
      try {
        final log = await run.journal();
        if (log.inSize != state.inSize || log.outSize != state.outSize) {
          continue;
        }
        final busy = <Object>{}, pending = <Object>{};
        for (final entry in log.entries) {
          final message = entry.message;
          if (message is AcpRequest) {
            if (entry.sent) {
              busy.add(message.id);
            } else {
              pending.add(message.id);
            }
          } else if (message is AcpResponse) {
            if (entry.sent) {
              pending.remove(message.id);
            } else {
              busy.remove(message.id);
              if (object(message.result)['stopReason'] != null &&
                  busy.isEmpty) {
                pending.clear();
              }
            }
          }
        }
        if (busy.isNotEmpty ||
            pending.isNotEmpty ||
            _closed ||
            _watches.containsKey(ref)) {
          continue;
        }
        if (await run.stop(ifUnchanged: state)) {
          stopped.add(run.runId);
          _unwatched.remove(state.sessionId);
        }
      } on AntigravityRunException {
        // Skip a vanished or unreadable run; never infer idle from a failed read.
      } on FormatException {
        // An inconsistent journal also cannot prove that the run is idle.
      }
    }
    if (stopped.isNotEmpty && !_closed) _lists.add(AntigravityListChange.runs);
    return (stoppedRunIds: stopped, pruned: await runs.prune());
  }
}

bool _validMode(String? mode) =>
    mode != null && const {'default', 'accept-edits', 'plan'}.contains(mode);

void _validateSelection(Selection change) {
  if (change.agentId != null ||
      (change.modelProviderId != null &&
          change.modelProviderId != antigravityProviderId)) {
    throw ArgumentError();
  }
  for (final mode in [change.modeId, change.permissionMode]) {
    if (mode != null && !_validMode(mode)) {
      throw ArgumentError();
    }
  }
}

Selection _compatibleRemembered(
  AntigravityModels? catalog,
  Selection remembered,
) {
  final mode = _validMode(remembered.modeId) ? remembered.modeId : null;
  if (catalog == null) {
    return Selection(
      modelId: remembered.modelId,
      effort: remembered.effort,
      modeId: mode,
    );
  }
  final validMode = mode != null && catalog.modes.any((m) => m.id == mode)
      ? mode
      : null;
  final savedId = remembered.modelId;
  final savedModel = savedId == null
      ? null
      : catalog.models.where((m) => m.id == savedId).firstOrNull;
  final droppedModel = savedId != null && savedModel == null;
  final baseId = catalog.selection.modelId;
  final target =
      savedModel ??
      (baseId == null
          ? null
          : catalog.models.where((m) => m.id == baseId).firstOrNull);
  final effort =
      !droppedModel &&
          remembered.effort != null &&
          target?.variants.contains(remembered.effort) == true
      ? remembered.effort
      : null;
  return Selection(modelId: savedModel?.id, effort: effort, modeId: validMode);
}

Selection _merge(Selection current, Selection change) {
  _validateSelection(change);
  final model = change.modelId ?? current.modelId;
  final effort =
      change.effort ??
      change.modelVariant ??
      (model == current.modelId ? current.effort : null);
  final mode = change.modeId ?? change.permissionMode ?? current.modeId;
  return Selection(
    modelId: model,
    modelProviderId: model == null ? null : antigravityProviderId,
    modelVariant: effort,
    effort: effort,
    permissionMode: mode,
    modeId: mode,
  );
}

final class _Unavailable implements Exception {
  const _Unavailable(this.reason);
  final String reason;
}

CommandReceipt _accepted(SessionRef ref, CommandId id, [String? nativeRef]) =>
    CommandReceipt.accepted(
      id: id,
      owner: SessionOwner(ref),
      nativeRef: nativeRef,
    );
CommandReceipt _failure(SessionRef ref, CommandId id, Object error) {
  if (error is _Unavailable) {
    return CommandReceipt.unavailable(
      id: id,
      owner: SessionOwner(ref),
      unavailable: CapabilityUnavailable('session.live', reason: error.reason),
    );
  }
  if (error == AntigravitySendOutcome.uncertain || error is TimeoutException) {
    return CommandReceipt.uncertain(
      id: id,
      owner: SessionOwner(ref),
      reason: 'channelDropped',
    );
  }
  return CommandReceipt.rejected(
    id: id,
    owner: SessionOwner(ref),
    error: ErrorInfo(
      kind: const OpenValue.known(ErrorKind.protocol),
      rawType: error is AntigravitySendOutcome ? error.name : 'requestRejected',
      rawMessage: 'Antigravity could not complete the request',
    ),
  );
}

final class _Watch {
  _Watch(this.ref, this.directory, this.title);
  final SessionRef ref;
  String? directory, title;
  int holds = 1;
  bool owned = false,
      heldExternally = false,
      scheduled = false,
      ticking = false,
      resumed = false;
  DateTime? heldStampedAt;
  int retryCount = 0;
  DateTime? retryAt;

  void resetRetry() {
    retryCount = 0;
    retryAt = null;
  }

  Duration deferRetry(DateTime now) {
    final delay = Duration(seconds: 1 << retryCount.clamp(0, 8));
    retryCount++;
    retryAt = now.add(delay);
    return delay;
  }

  AntigravityWatchPhase phase = AntigravityWatchPhase.reading;
  DateTime? syncedAt;
  Selection selection = const Selection();
  AntigravityModels? catalog;
  AntigravityFeatures? features;
  List<CatalogEntry> commands = const [];
  AntigravityRun? run;
  AntigravityEvents? events;
  AntigravityAttachment? attachment;
  AntigravityJournal? journal;
  int historyLength = 0;
  Future<void> queue = Future.value();
  final controls = <Object, AcpRequest>{};

  /// Keep a delayed tail notification from overtaking a local send, and
  /// finish one model/thinking/mode transaction before starting the next.
  Future<T> serial<T>(Future<T> Function() body) {
    final result = queue.then((_) => body());
    queue = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  Future<void> detach() async {
    final a = attachment;
    attachment = null;
    await a?.close();
  }
}

extension _Engine on AntigravitySessions {
  bool _current(_Watch w) => !_closed && identical(_watches[w.ref], w);
  void _check(_Watch w) {
    if (!_current(w)) throw const _Unavailable('notWatched');
  }

  void _mark(_Watch w) {
    if (_current(w)) _changed.add(w.ref);
  }

  StreamPosition _next() =>
      StreamPosition(id: 'antigravity', epoch: 'acp', seq: BigInt.from(++_seq));
  EventMeta _meta(_Watch w, String type) => EventMeta(
    owner: SessionOwner(w.ref),
    position: _next(),
    receivedAt: _now(),
    source: SourceProvenance(
      harness: harness,
      version: version,
      nativeType: type,
    ),
  );
  void _choose(_Watch w, Selection selection) {
    _check(w);
    w.catalog?.reapply(w.ref.nativeId, selection);
    w.selection = selection;
    store.apply(
      w.ref,
      SelectionChanged(meta: _meta(w, 'selection'), selection: selection),
    );
    _mark(w);
  }

  SessionInfo _info(_Watch w) {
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

  Future<void> _hydrate(_Watch w, {AntigravityHistoryPage? page}) async {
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
      w.run = null;
      w.events = null;
      w.journal = null;
      w.controls.clear();
      w.resumed = false;
      w.owned = (await runs.owned(ref.nativeId)).contains(ref.nativeId);
      final cwd = (await runs.directories())[ref.nativeId] ?? w.directory;
      if (cwd == null) throw const _Unavailable('projectDirectoryUnavailable');
      w.directory = _directories[ref.nativeId] = cwd;
      final loaded = page ?? await history.newest(ref.nativeId, directory: cwd);
      _check(w);
      w.title = loaded.title ?? w.title;
      w.features = loaded.features;
      w.commands = loaded.commands;
      w.catalog = loaded.catalog;
      if (w.syncedAt == null) {
        final remembered = w.owned ? await _rememberedSelection(w) : null;
        w.selection = _merge(
          w.catalog?.selection ?? const Selection(),
          remembered == null
              ? const Selection()
              : _compatibleRemembered(w.catalog, remembered),
        );
      }
      w.historyLength = loaded.items.length;
      AntigravityJournal? journal;
      var hasLive = false;
      if (w.owned) {
        final live = (await runs.listRuns(
          ref.nativeId,
        )).where((r) => r.alive && r.sessionId == ref.nativeId).firstOrNull;
        if (live != null) {
          hasLive = true;
          final run = await runs.open(
            sessionId: ref.nativeId,
            runId: live.runId,
          );
          try {
            journal = await run.journal();
            w.run = run;
          } on AntigravityRunException catch (e) {
            if (e.exitCode != 5) rethrow;
            // Missing log: show history, but never admit a second writer.
          } on FormatException {
            // A truncated log cannot prove a prompt or permission is open.
          }
          if (journal == null) w.deferRetry(_now());
        }
      }
      final held = (await runs.held([ref.nativeId])).contains(ref.nativeId);
      w.heldExternally = held;
      w.heldStampedAt = held ? _now() : null;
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
        SessionSnapshot(
          ref: ref,
          hydrationGeneration: boundary.hydrationGeneration,
          info: SnapshotValue(value: _info(w), boundary: boundary),
          selection: SnapshotValue(value: w.selection, boundary: boundary),
          timeline: SnapshotCollection(
            values: loaded.items.take(length),
            boundary: boundary,
          ),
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
      _check(w);
      w.syncedAt = _now();
      w.phase = AntigravityWatchPhase.live;
      if (w.run == null && journal == null && !hasLive) w.resetRetry();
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

  Future<Selection?> _rememberedSelection(_Watch w) async {
    final result = await runs.shell.run(antigravitySelectionScript, [
      w.ref.nativeId,
    ], timeout: const Duration(seconds: 15));
    if (result.exitCode != 0 || result.stdout.length > 16384) return null;
    try {
      final value = object(jsonDecode(utf8.decode(result.stdout)));
      String? field(String name) =>
          value[name] is String ? value[name] as String : null;
      return Selection(
        modelId: field('model'),
        effort: field('effort'),
        modeId: field('mode'),
      );
    } on FormatException {
      return null;
    }
  }

  Future<void> _rememberSelection(_Watch w, Selection selection) async {
    final result = await runs.shell.run(antigravitySelectionScript, [
      w.ref.nativeId,
      jsonEncode({
        'model': selection.modelId,
        'effort': selection.effort,
        'mode': selection.modeId,
      }),
    ], timeout: const Duration(seconds: 15));
    if (result.exitCode != 0) {
      throw AntigravityRunException('save selection', result.exitCode);
    }
  }

  void _projector(_Watch w, int first) {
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

  void _stampOwnership(_Watch w) {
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

  void _markHeld(_Watch w) {
    w.heldExternally = true;
    _stampOwnership(w);
  }

  Future<void> _claim(_Watch w, String cwd) async {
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
      throw const _Unavailable('heldExternally');
    }
  }

  Future<void> _ensureRun(_Watch w) async {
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
      }
    }
    _check(w);
    if (w.phase != AntigravityWatchPhase.live) {
      throw const _Unavailable('ownershipUnavailable');
    }
    if (w.heldExternally) {
      throw const _Unavailable('heldExternally');
    }
    if (w.run != null) {
      if ((await runs.held([w.ref.nativeId])).contains(w.ref.nativeId)) {
        _check(w);
        _markHeld(w);
        throw const _Unavailable('heldExternally');
      }
      _check(w);
      if (!w.resumed || w.attachment == null) {
        throw const _Unavailable('runNotReady');
      }
      return;
    }
    if (w.features?.resume != true) {
      throw const _Unavailable('resumeUnavailable');
    }
    final cwd = await _resolve(w.directory);
    _check(w);
    if (!w.owned) await _claim(w, cwd);
    final chosen = w.selection;
    final AntigravityRun run;
    try {
      run = await runs.launch(
        agyPath: agyPath,
        sessionId: w.ref.nativeId,
        projectDir: cwd,
        historyLength: w.historyLength,
      );
    } on AntigravityRunException catch (error) {
      if (error.exitCode == 9) {
        _markHeld(w);
        throw const _Unavailable('heldExternally');
      }
      rethrow;
    }
    if (!run.launched) {
      await _hydrate(w);
      if (!w.resumed || w.attachment == null) {
        throw const _Unavailable('runNotReady');
      }
      return;
    }
    try {
      _check(w);
      w.run = run;
      _projector(w, w.historyLength);
      await _control(w, AcpRequest.initialize(_ids.next()));
      if (w.features?.resume != true) {
        throw const _Unavailable('resumeUnavailable');
      }
      await _control(
        w,
        AcpRequest(_ids.next(), AcpMethod.resume, {
          'sessionId': w.ref.nativeId,
          'cwd': cwd,
          'mcpServers': [],
        }),
      );
      final calls = w.catalog?.reapply(w.ref.nativeId, chosen) ?? [];
      for (final call in calls) {
        await _control(w, AcpRequest(_ids.next(), call.method, call.params));
      }
      _choose(w, _merge(w.selection, chosen));
      await _follow(w);
      _check(w);
      store.apply(
        w.ref,
        SessionInfoChanged(meta: _meta(w, 'launch'), info: _info(w)),
      );
      _lists.add(AntigravityListChange.runs);
      _mark(w);
    } on Object {
      w.selection = chosen;
      w.run = null;
      await w.detach();
      try {
        await run.stop();
      } on Object {
        // The run may already be gone; keep the original failure.
      }
      rethrow;
    }
  }

  Future<void> _control(_Watch w, AcpRequest call) async {
    _check(w);
    final run = w.run!;
    final outcome = await run.sendLine(call.encode());
    if (outcome != AntigravitySendOutcome.written) throw outcome;
    final clock = Stopwatch()..start();
    while (clock.elapsed < controlAnswerTimeout) {
      _check(w);
      final journal = await run.journal(w.journal);
      await _consume(w, journal);
      for (final entry in journal.entries) {
        final msg = entry.message;
        if (!entry.sent && msg is AcpResponse && msg.id == call.id) {
          if (msg.error != null) {
            throw AntigravityRunException(call.method, msg.error!.code);
          }
          return;
        }
      }
      await Future<void>.delayed(const Duration(milliseconds: 80));
    }
    throw TimeoutException('ACP control timeout');
  }

  Future<CommandReceipt> _send(_Watch w, CommandId id, AcpMessage msg) async {
    _check(w);
    final run = w.run;
    if (run == null || w.attachment == null) {
      throw const _Unavailable('notAttached');
    }
    final outcome = msg is AcpResponse
        ? await run.sendAnswer(msg.id, msg.encode())
        : await run.sendLine(msg.encode());
    if (outcome == AntigravitySendOutcome.dead) {
      await _hydrate(w);
      throw const _Unavailable('runDead');
    }
    if (_current(w)) await _sync(w);
    if (outcome != AntigravitySendOutcome.written) throw outcome;
    return _accepted(w.ref, id, msg is AcpRequest ? '${msg.id}' : null);
  }

  Future<void> _consume(_Watch w, AntigravityJournal journal) async {
    _check(w);
    final events = w.events!;
    final unknown = <AcpRequest>[];
    for (final entry in journal.entries) {
      final m = entry.message;
      if (entry.sent && m is AcpRequest && m.method != AcpMethod.prompt) {
        w.controls[m.id] = m;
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
        // Some replies only acknowledge the change, without a fresh catalog.
        if (call != null &&
            call.method == AcpMethod.setConfigOption &&
            m.error == null &&
            !object(m.result).containsKey('configOptions')) {
          final value = nonempty(call.params['value']);
          acknowledged = switch (call.params['configId']) {
            'model' => Selection(modelId: value),
            'thought_level' => Selection(effort: value),
            'mode' when value != 'auto' => Selection(modeId: value),
            _ => null,
          };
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
        w.selection = _merge(w.selection, acknowledged);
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
  }

  Future<void> _sync(_Watch w) async {
    if (!_current(w) || w.run == null) return;
    try {
      await _consume(w, await w.run!.journal(w.journal));
    } on Object {
      await _hydrate(w);
    }
  }

  Future<void> _follow(_Watch w) async {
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
            if (w.attachment == a) await _sync(w);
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
            final held = (await runs.held([
              w.ref.nativeId,
            ])).contains(w.ref.nativeId);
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
            final states = await runs.listRuns(w.ref.nativeId);
            final live = states.where((r) => r.alive).firstOrNull;
            if (live?.runId != w.run?.runId ||
                w.phase == AntigravityWatchPhase.failed ||
                (live != null && w.attachment == null)) {
              await _hydrate(w);
            } else if (live != null &&
                (live.inSize != w.journal?.inSize ||
                    live.outSize != w.journal?.outSize)) {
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
