import 'package:codewalk_core/codewalk_core.dart';

import 'claude_history_pages.dart';
import 'claude_images.dart';
import 'claude_initialize.dart';
import 'claude_mutations.dart';
import 'claude_protocol.dart';
import 'claude_runs.dart';
import 'claude_session_core.dart';
import 'claude_session_cut.dart';
import 'claude_session_observed.dart';
import 'claude_session_support.dart';
import 'claude_session_unattended.dart';

/// Follows the live sessions of one Claude Code server: hydrates each watched
/// session from its transcript, attaches and follows CodeWalk's live run and
/// mutates it through the server scripts.
final class ClaudeSessions {
  ClaudeSessions({
    required ClaudeRuns runs,
    required HarnessRef harness,
    required ClaudeHistoryPages history,
    required String claudePath,
    Future<String?> Function(String directory)? resolveLaunchDirectory,
    ClaudeRememberImage? rememberImage,
    void Function(ClaudeInitialize)? onInitializeCatalog,
    String version = '2.1.350',
    int maxSessions = 64,
    DateTime Function()? now,
    Duration stopRequestTimeout = const Duration(seconds: 10),
    Duration controlAnswerTimeout = const Duration(seconds: 5),
    Duration attachRetryDelay = const Duration(milliseconds: 100),
    Duration uncertainRetryDelay = const Duration(milliseconds: 50),
    Duration idleUnwatchedLimit = const Duration(hours: 2),
    Duration idleSweepInterval = const Duration(minutes: 10),
    int rotateOutBytes = 64 * 1024 * 1024,
    Duration ownershipInterval = const Duration(seconds: 60),
    Duration runCheckInterval = const Duration(seconds: 5),
    bool startTimers = true,
    bool Function(SessionRef ref)? skipPermissions,
    void Function(RateLimitEvent event)? onLimits,
    Map<SessionRef, ClaudeCut>? cuts,
  }) : _core = ClaudeSessionsCore(
         runs: runs,
         harness: harness,
         history: history,
         claudePath: claudePath,
         resolveLaunchDirectory: resolveLaunchDirectory,
         rememberImage: rememberImage,
         onInitializeCatalog: onInitializeCatalog,
         version: version,
         maxSessions: maxSessions,
         now: now,
         stopRequestTimeout: stopRequestTimeout,
         controlAnswerTimeout: controlAnswerTimeout,
         attachRetryDelay: attachRetryDelay,
         uncertainRetryDelay: uncertainRetryDelay,
         idleUnwatchedLimit: idleUnwatchedLimit,
         idleSweepInterval: idleSweepInterval,
         rotateOutBytes: rotateOutBytes,
         ownershipInterval: ownershipInterval,
         runCheckInterval: runCheckInterval,
         startTimers: startTimers,
       ) {
    _core
      ..skipPermissions = skipPermissions
      ..onLimits = onLimits
      ..cuts = cuts ?? {};
  }

  final ClaudeSessionsCore _core;

  ClaudeRuns get runs => _core.runs;
  HarnessRef get harness => _core.harness;
  ClaudeHistoryPages get history => _core.history;
  String get claudePath => _core.claudePath;
  SessionStore get store => _core.store;
  String get version => _core.version;

  /// A watched session whose state or phase changed.
  Stream<SessionRef> get changed => _core.changed;

  /// Changes a session list can use.
  Stream<ClaudeListChange> get listChanges => _core.listChanges;

  ClaudeWatchPhase phase(SessionRef ref) => _core.phase(ref);
  DateTime? syncedAt(SessionRef ref) => _core.syncedAt(ref);
  ClaudeInitialize? catalog(SessionRef ref) => _core.catalog(ref);
  ClaudeRun? liveRun(SessionRef ref) => _core.liveRun(ref);
  bool isAttached(SessionRef ref) => _core.isAttached(ref);
  bool isCatchingUp(SessionRef ref) => _core.isCatchingUp(ref);
  bool stopRequested(SessionRef ref) => _core.stopRequested(ref);
  bool isReadOnly(SessionRef ref) => _core.isReadOnly(ref);
  ClaudeExternalOwner? externalOwner(SessionRef ref) =>
      _core.externalOwner(ref);
  String? readOnlyReason(SessionRef ref) => _core.readOnlyReason(ref);
  OwnershipInfo? ownership(SessionRef ref) => _core.ownership(ref);
  PermissionRequest? request(SessionRef ref, InteractionId id) =>
      _core.request(ref, id);
  InteractionRequest? interaction(SessionRef ref, InteractionId id) =>
      _core.interaction(ref, id);
  Selection selection(SessionRef ref) => _core.selection(ref);
  bool canAutoApprove(SessionRef ref, InteractionId id) =>
      _core.canAutoApprove(ref, id);

  /// Follows [ref]; [directory] and [title] are what the session list knows
  /// of it, used until the transcript or the live run tells more.
  void watch(
    SessionRef ref, {
    String? directory,
    String? title,
    Selection? selection,
    bool relaunch = false,
    SessionRef? parent,
  }) => _core.watch(
    ref,
    directory: directory,
    title: title,
    selection: selection,
    relaunch: relaunch,
    parent: parent,
  );

  /// Shows what a followed sub-agent wrote since, without reading it anew;
  /// [running] is whether it still works.
  Future<bool> followSubagent(
    SessionRef ref, {
    required bool running,
    required bool grown,
  }) => _core.followSubagent(ref, running: running, grown: grown);

  bool isWatched(SessionRef ref) => _core.watches.containsKey(ref);

  /// Puts a live run in the mode the user's Allow all asks for, after it
  /// changed here.
  Future<bool> settlePermissions(SessionRef ref) =>
      _core.settlePermissions(ref);

  /// The file the background command [id] of [ref] prints to, when told.
  String? taskOutput(SessionRef ref, String id) =>
      _core.watches[ref]?.taskOutput(id);

  /// Taking prompts back out of the conversation (#724): where [boundary] and
  /// what follows would be cut, leaving that to the next prompt, and not.
  Future<ClaudeCutPoint?> findCut(SessionRef ref, ItemId boundary) =>
      _core.findCut(ref, boundary);
  Future<bool> stageCut(SessionRef ref, ClaudeCutPoint point) =>
      _core.stageCut(ref, point);
  Future<bool> dropCut(SessionRef ref) => _core.dropCut(ref);
  bool isSending(SessionRef ref) => _core.isSending(ref);

  /// Whether the choices of [ref] still wait for its next launch.
  bool relaunchPending(SessionRef ref) => switch (_core.watches[ref]) {
    final watch? =>
      watch.relaunchPending || watch.keptRelaunch || watch.effortOwed,
    null => false,
  };

  /// Drops the model, effort and agent of [ref], chosen elsewhere since;
  /// [reported] is the model its live run works with.
  void forgetChoice(SessionRef ref, {String? reported}) =>
      _core.forgetChoice(ref, reported);

  /// Updates a watched session with what the session list read for it.
  void observeListed(SessionRef ref, {String? title, String? directory}) =>
      _core.observeListed(ref, title: title, directory: directory);
  void unwatch(SessionRef ref) => _core.unwatch(ref);
  void prioritize(SessionRef? ref) => _core.prioritize(ref);
  Future<void> refresh(SessionRef ref, {bool replace = false}) =>
      _core.refresh(ref, replace: replace);
  Future<void> reattach(SessionRef ref) => _core.reattach(ref);
  void apply(SessionRef ref, SessionEvent Function(EventMeta meta) event) =>
      _core.apply(ref, event);
  bool canLoadOlder(SessionRef ref) => _core.canLoadOlder(ref);
  bool isLoadingOlder(SessionRef ref) => _core.isLoadingOlder(ref);
  Future<void> loadOlder(SessionRef ref) => _core.loadOlder(ref);
  Future<void> close() => _core.close();

  Future<ClaudeCreateResult> create({
    required ProjectRef project,
    Selection? selection,
    ClaudeInitialize? catalog,
    CommandId? id,
    String? title,
  }) => _core.create(
    project: project,
    selection: selection,
    catalog: catalog,
    id: id,
    title: title,
  );

  Future<void> finishCreating(SessionRef ref) => _core.finishCreating(ref);

  Future<ClaudeCreateResult> fork(
    SessionRef source, {
    required String title,
    ItemId? upTo,
    String? directory,
    Selection? selection,
    CommandId? id,
  }) => _core.fork(
    source,
    title: title,
    upTo: upTo,
    directory: directory,
    selection: selection,
    id: id,
  );

  Future<ClaudeMutationOutcome> rename(SessionRef ref, String title) =>
      _core.rename(ref, title);

  Future<ClaudeMutationOutcome> delete(SessionRef ref) => _core.delete(ref);

  Future<CommandReceipt> stopTask(SessionRef ref, CommandId id, WorkId task) =>
      _core.stopTask(ref, id, task);

  /// Restores files at the user message's checkpoint; keeps the conversation.
  Future<CommandReceipt> rewindFiles(
    SessionRef ref,
    CommandId id,
    ItemId checkpoint,
  ) => _core.rewindFiles(ref, id, checkpoint);

  Future<CommandReceipt> send(
    SessionRef ref,
    CommandId id, {
    String text = '',
    Iterable<ClaudeImage> images = const [],
    ClaudePriority? priority,
  }) async {
    final receipt = await _core.whileSending(
      ref,
      () => _core.send(ref, id, text: text, images: images, priority: priority),
    );
    final said = _core.takeMoved(ref);
    if (said == null || receipt.state.known == ReceiptState.accepted) {
      return receipt;
    }
    // A prompt whose first answer was lost is what the conversation went on
    // with.
    final uuid = claudeMessageUuid(id);
    return said.contains(uuid)
        ? claudeAccepted(id, ref, nativeRef: uuid)
        : claudeUnavailable(id, ref, 'session.send', 'conversationMoved');
  }

  Future<CommandReceipt> cancelQueued(
    SessionRef ref,
    CommandId id,
    ItemId input,
  ) => _core.cancelQueued(ref, id, input);

  Future<CommandReceipt> interrupt(SessionRef ref, CommandId id) =>
      _core.interrupt(ref, id);

  Future<CommandReceipt> stopRun(SessionRef ref, CommandId id) =>
      _core.stopRun(ref, id);

  Future<CommandReceipt> answer(
    SessionRef ref,
    InteractionId id,
    InteractionResponse? response, {
    CommandId? command,
    bool Function()? isCurrent,
  }) => _core.answer(ref, id, response, command: command, isCurrent: isCurrent);

  Future<List<CommandReceipt>> allowAll(
    SessionRef ref, {
    required bool clientAttached,
  }) => _core.allowAll(ref, clientAttached: clientAttached);

  Future<CommandReceipt> setPermissionMode(
    SessionRef ref,
    String mode,
    CommandId id,
  ) => _core.setPermissionMode(ref, mode, id);

  Future<CommandReceipt> setModel(SessionRef ref, String model, CommandId id) =>
      _core.setModel(ref, model, id);

  Future<CommandReceipt> setEffort(
    SessionRef ref,
    String? effort,
    CommandId id,
  ) => _core.setEffort(ref, effort, id);

  Future<CommandReceipt> setAgent(SessionRef ref, String agent, CommandId id) =>
      _core.setAgent(ref, agent, id);

  Future<CommandReceipt> select(
    SessionRef ref,
    SelectionChange change,
    CommandId id,
  ) => _core.select(ref, change, id);

  Future<bool> refreshOwnership(SessionRef ref) => _core.refreshOwnership(ref);

  Future<ClaudeSweepResult> sweepIdleRuns() => _core.sweepIdleRuns();
}
