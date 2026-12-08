import 'dart:async';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart'
    show TextEditingController, TextEditingValue, TextSelection;
import '../../platform/sessions/attachment_staging_store.dart';
import '../../platform/sessions/model_preference_store.dart';
import '../../platform/sessions/session_draft_store.dart';
import '../../shared/sessions/command_ids.dart';
import '../../shared/sessions/permission_mode.dart';
import '../../shared/sessions/prompt_outbox.dart';
import '../../shared/sessions/session_attachments.dart';
import '../../shared/sessions/session_composer_catalog.dart';
import '../../shared/sessions/session_live_source.dart';
import '../../shared/sessions/session_permission_reply.dart';
import '../../shared/sessions/session_project_files.dart';
import '../../shared/sessions/session_selection.dart';
import '../../shared/sessions/session_shells.dart';
import '../../shared/sessions/session_stop.dart';
import '../../shared/sessions/session_terminal.dart';
import '../../shared/sessions/session_turn_actions.dart';
import '../../shared/sessions/session_unrestricted.dart';
import '../../shared/sessions/session_usage.dart';
import '../hosts/endpoint_health_controller.dart';
import '../hosts/hosts_controller.dart';
import 'composer_attachments_controller.dart';
import 'session_composer_controller.dart';
import 'session_input_history.dart';
import 'session_live_interaction_drafts.dart';
import 'session_live_scroll.dart';
import 'session_selection_cycle.dart';
import 'session_selection_host.dart';
import 'session_selection_memory.dart';
import 'session_subagent_capsule.dart';
import 'session_timeline_search.dart';
import 'session_turn_controller.dart';

enum SessionExecutionNotice { interrupted, unconfirmed }

/// Owns one screen's live lease. Prompts and Stop require explicit user actions;
/// observing, reconnecting and closing never mutate the server.
class SessionLiveController extends ChangeNotifier
    implements SessionSelectionHost {
  SessionLiveController({
    required this.hosts,
    required this.profile,
    required SessionSummary summary,
    required this.directory,
    this.health,
    this.permissionModes,
    this.drafts,
    this.attachmentStaging,
    this.modelPreferences,
    DateTime Function()? now,
    CommandId Function()? commandIds,
  }) : _summary = summary,
       _now = now ?? DateTime.now,
       _commandIds = commandIds ?? mintCommandId,
       attachments = ComposerAttachmentsController(store: attachmentStaging) {
    hosts.addListener(_hostsChanged);
    _foreground = health?.foreground ?? true;
    health?.addListener(_healthChanged);
    permissionModes?.addListener(_policyChanged);
    modelPreferences?.addListener(_notify);
    draft.addListener(_draftChanged);
    drafts?.attach(session, _draftForgotten);
    unawaited(_restoreDraft());
    unawaited(attachments.bindScope(session.storageKey));
  }
  final HostsController hosts;
  final EndpointHealthController? health;
  EndpointHealthView get endpointHealth =>
      health?.view(profile) ?? const EndpointHealthView();
  bool get endpointOffline =>
      endpointHealth.status == EndpointHealthStatus.offline;
  final EndpointProfile profile;
  String get profileLabel =>
      hosts.profiles
          .where((saved) => saved.sameBinding(profile))
          .firstOrNull
          ?.label ??
      profile.label;
  SessionSummary _summary;

  /// The listed session. A session tab keeps this view open, so a later row
  /// of the same session, renamed say, replaces it.
  SessionSummary get summary => _summary;

  /// Takes the newer row of the same session; another session is ignored.
  void updateSummary(SessionSummary next) {
    if (_disposed || next.info.ref != session || identical(next, _summary)) {
      return;
    }
    _summary = next;
    _notify();
  }

  /// The timeline's place and follow state, kept with the session so a view
  /// shown again resumes where the reader left it.
  final scroll = SessionLiveScroll();

  /// Find in this conversation (#462), kept with the session like [scroll].
  final search = SessionTimelineSearch();

  /// The unsent prompt, kept with the session so switching tabs keeps it,
  /// and saved on this device through [drafts] so a relaunch restores it.
  final draft = TextEditingController();

  /// Where the session's draft is saved, when the app graph provides it.
  final SessionDraftStore? drafts;
  final AttachmentStagingStore? attachmentStaging;
  final ComposerAttachmentsController attachments;

  /// The session project's files, read-only (#289); null while the session
  /// or its project is unknown, the lease is down, or the harness offers
  /// none. The same instance for one project, across reconnects.
  ProjectFiles? get projectFiles {
    final root = _project;
    if (root == null || _leaseFiles(root) == null) return null;
    final known = _files;
    if (known != null && known.root == root) return known;
    return _files = ProjectFilesRelay(
      root,
      () => _project == root ? _leaseFiles(root) : null,
    );
  }

  ProjectFilesRelay? _files;

  /// The files [projectFiles] reads, kept while a reconnect takes the lease
  /// down so file links neither flicker nor go dead (their reads fail until
  /// it is back); null until files were readable or once the session closed.
  ProjectFiles? get keptProjectFiles {
    projectFiles;
    if (phase == SessionLivePhase.closed) return null;
    final known = _files;
    return known != null && known.root == _project ? known : null;
  }

  ProjectFiles? _leaseFiles(String root) {
    final handle = _handle;
    if (handle is! SessionProjectFilesSource) return null;
    return (handle as SessionProjectFilesSource).projectFiles(root);
  }

  final _fileWriters = ProjectFileWriterCache();

  /// Guarded writer for the active project (#290, ADR-067), kept across
  /// reconnects (writes fail as stale while the lease is down); null without
  /// `files.write`, a known project or an open session.
  ProjectFileWriter? get keptProjectFileWriter => _fileWriters.kept(
    project: () => _project,
    handle: () => _handle,
    closed: phase == SessionLivePhase.closed,
  );

  /// Canonical interactive terminal and `!` shell capabilities (#291).
  Map<String, Capability> get terminalCapabilities {
    final handle = _handle;
    return handle is SessionTerminalSource
        ? (handle as SessionTerminalSource).terminalCapabilities
        : const {};
  }

  /// Interactive PTY terminal port for the active project root (#291); null
  /// when unsupported (`terminal.pty` absent), no project root, or closed.
  SessionTerminalPort? get terminal {
    final root = _project;
    final handle = _handle;
    if (root == null || phase == SessionLivePhase.closed) return null;
    if (handle is! SessionTerminalSource) return null;
    return (handle as SessionTerminalSource).terminalFor(root);
  }

  /// Composer `!` one-shot shell runner (#291); null when unsupported
  /// (`terminal.userShell` absent) or closed.
  SessionShellRunPort? get shellRun {
    final handle = _handle;
    if (phase == SessionLivePhase.closed) return null;
    if (handle is! SessionShellRunSource) return null;
    return (handle as SessionShellRunSource).shellRun;
  }

  SessionCommandPort? get commands =>
      phase != SessionLivePhase.closed && _handle is SessionCommandSource
      ? (_handle! as SessionCommandSource).commands
      : null;
  SessionComposerCatalog? get composerCatalog =>
      phase != SessionLivePhase.closed &&
          _handle is SessionComposerCatalogSource
      ? (_handle! as SessionComposerCatalogSource).composerCatalog
      : null;

  AttachmentFacet? get attachmentFacet {
    final handle = _handle;
    return handle is SessionAttachmentSource
        ? (handle as SessionAttachmentSource).attachments
        : null;
  }

  bool get supportsStageUpload {
    final handle = _handle;
    return handle is SessionAttachmentSource &&
        (handle as SessionAttachmentSource).supportsStageUpload;
  }

  Map<String, bool?> get activeModelInputModalities =>
      selectionState.activeModelInputModalities;

  /// Canonical usage capabilities declared by the active live handle; empty
  /// when unavailable or before a handle is bound.
  Map<String, Capability> get usageCapabilities =>
      _handle?.usageCapabilities ?? const {};

  SessionState? _cachedUsageState;
  SessionSelectionState? _cachedUsageSelection;
  Map<String, Capability>? _cachedUsageCapabilities;
  SessionUsageView? _cachedUsageView;

  /// Canonical, harness-neutral view of context occupancy, tokens, cost and quota.
  SessionUsageView get usageView {
    final currentState = state;
    final currentSelection = selectionState;
    final currentCapabilities = usageCapabilities;
    final cached = _cachedUsageView;
    if (cached != null &&
        identical(_cachedUsageState, currentState) &&
        identical(_cachedUsageSelection, currentSelection) &&
        identical(_cachedUsageCapabilities, currentCapabilities)) {
      return cached;
    }
    _cachedUsageState = currentState;
    _cachedUsageSelection = currentSelection;
    _cachedUsageCapabilities = currentCapabilities;
    return _cachedUsageView = resolveLiveSessionUsage(
      state: currentState,
      selection: currentSelection,
      capabilities: currentCapabilities,
    );
  }

  String _draftText = '';
  bool _draftEdited = false;
  bool _draftRead = false;
  bool _applyingDraft = false;

  /// Whether the saved draft was read, or there is none to read: recalling
  /// a sent prompt before that would hide it.
  bool get draftSettled => drafts == null || _draftRead;

  /// The composer's state, kept with the session so a send that ends after
  /// its screen closed still clears the prompt it sent.
  SessionComposerController get composer =>
      _composer ??= SessionComposerController(live: this);
  SessionComposerController? _composer;

  /// The turn actions and draft provenance controller.
  late final turn = SessionTurnController(live: this, commandIds: _commandIds);

  /// When this session's shells were seen to start and end (#544).
  final shellSightings = ShellSightings();

  /// Whether the sub-agents and shells chip shows, so the timeline keeps
  /// room for it only then (#544).
  final capsuleShown = ValueNotifier<bool>(false);

  /// The stored draft is shown once it is read, unless the user has typed
  /// meanwhile: what they typed is theirs, and is saved from the first key.
  Future<void> _restoreDraft() async {
    final drafts = this.drafts;
    if (drafts == null) return;
    final text = await drafts.read(session);
    _draftRead = true;
    if (_disposed) return;
    if (!_draftEdited && text != null && draft.text.isEmpty) {
      _applyingDraft = true;
      draft.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      );
      _applyingDraft = false;
    }
    _notify();
  }

  void _draftChanged() {
    final text = draft.text;
    // A caret or selection move is not an edit.
    if (text == _draftText) return;
    _draftText = text;
    recall.changed(text);
    if (_applyingDraft) return;
    _draftEdited = true;
    // Saved before the stored draft is read too: the store reads first and
    // never writes over a record it could not read.
    drafts?.save(session, text);
  }

  /// A prompt sent after an earlier screen of this session closed was shown
  /// here again from the saved draft: it leaves the field unless edited.
  void _draftForgotten(String text) {
    if (!_disposed && draft.text == text) draft.clear();
  }

  /// A prompt the outbox took after the session's screen closed must not
  /// come back as its draft.
  void forgetDraft(String text) => drafts?.forget(session, text);

  Future<bool>? _pendingAttachmentRestore;

  /// Writes the draft (and any in-flight taken-back attachment restore) to
  /// this device now (#486), returning `false` only if attachment pinning
  /// failed so the caller can keep the outbox record and its blob pin.
  Future<bool> saveDraft() async {
    await drafts?.flush();
    final pending = _pendingAttachmentRestore;
    if (pending == null) return true;
    final ok = await pending;
    if (identical(_pendingAttachmentRestore, pending)) {
      _pendingAttachmentRestore = null;
    }
    return ok;
  }

  /// Puts the text (and any staged attachments) of a waiting message the user
  /// took back to edit (#486) into the draft, after anything already there.
  void takeBackDraft(
    String text, {
    List<AttachmentRef> restoredAttachments = const [],
  }) {
    if (text.isNotEmpty) {
      final current = draft.text;
      final next = current.isEmpty ? text : '$current\n$text';
      draft.value = TextEditingValue(
        text: next,
        selection: TextSelection.collapsed(offset: next.length),
      );
    }
    if (restoredAttachments.isNotEmpty) {
      final prior = _pendingAttachmentRestore;
      _pendingAttachmentRestore = () async {
        final priorOk = prior == null ? true : await prior;
        final nextOk = await attachments.restoreFromRefs(restoredAttachments);
        return priorOk && nextOk;
      }();
    }
  }

  /// Up and Down through the session's sent prompts, kept with the session
  /// so a tab shown again is still where it was. A recalled prompt is not
  /// saved as the draft: the saved draft stays what the user was writing.
  late final recall = SessionInputRecall(
    show: (value) {
      _applyingDraft = true;
      draft.value = value;
      _applyingDraft = false;
    },
  );

  /// True once disposed; a disposed view is never shown again.
  bool get disposed => _disposed;
  final SessionLiveDirectory directory;

  /// The acknowledged permission policy for this session, when the app graph
  /// provides one. The controller never owns or disposes it.
  @override
  final EditablePermissionModePolicy? permissionModes;
  final DateTime Function() _now;

  /// The clock a reported wait, such as a retry's, is counted down with.
  DateTime Function() get clock => _now;
  final CommandId Function() _commandIds;
  SessionRef get session => summary.info.ref;
  EndpointCredential? _credential;
  SessionLiveHandle? _handle;
  StreamSubscription<SessionLiveView>? _subscription;
  Timer? _expiry;
  bool _disposed = false;
  int _generation = 0;
  final _interactionDrafts = SessionInteractionDrafts();

  SessionLiveView? view;
  SessionLiveFailure? failure;
  bool opening = false;

  /// The last start opened nothing because the saved servers were loading,
  /// or a reload ran while it opened: it opens again once they are read
  /// (#564). Only that, so a server that is down is never probed again on
  /// each health check.
  bool _awaitingHosts = false;
  bool _reloadWhileOpening = false;

  /// The credential an open that a reload interrupted used: only it opens
  /// again by itself; a replaced one goes through the credential check.
  EndpointCredential? _awaitingCredential;
  bool _savingPermissionMode = false;
  bool _observedExecution = false;
  ItemId? _observedOutcome;
  ExecutionOutcome? _observedResult;
  String? _observedGeneration;
  ItemId? _noticePrompt;
  SessionExecutionNotice? _executionNotice;

  /// The server reported a step interruption after the last turn outcome.
  bool get hasInterruptedStep => _interruptedStep();

  /// The same, for the latest prompt's run only.
  bool get hasInterruptedLatestStep => _interruptedStep(sincePrompt: true);

  /// [sincePrompt] keeps an earlier prompt's interruption from standing for
  /// the latest prompt's run.
  bool _interruptedStep({bool sincePrompt = false}) {
    for (final item in (state?.timeline ?? const <TimelineItem>[]).reversed) {
      if (item is TurnOutcome || (sincePrompt && item is UserInput)) {
        return false;
      }
      if (item is Notice && item.kind.known == NoticeKind.interruption) {
        return true;
      }
    }
    return false;
  }

  /// A local observation, never an execution outcome or permission to resume.
  SessionExecutionNotice? get executionNotice {
    if (_interruptedStep(sincePrompt: true) ||
        state?.execution?.kind.known ==
            ExecutionKind.interruptedPendingResume) {
      return null;
    }
    final prompt = state?.timeline.whereType<UserInput>().lastOrNull?.id;
    return prompt == _noticePrompt ? _executionNotice : null;
  }

  void _observeExecution(SessionLiveView next) {
    final current = next.state;
    if (current == null || next.phase != SessionLivePhase.live || next.stale) {
      return;
    }
    final kind = current.execution?.kind.known;
    final result = current.execution?.lastOutcome;
    final outcome = current.timeline.whereType<TurnOutcome>().lastOrNull?.id;
    final prompt = current.timeline.whereType<UserInput>().lastOrNull?.id;
    void observe() {
      _observedOutcome = outcome;
      _observedResult = result;
      _observedGeneration = current.hydrationGeneration;
    }

    if (kind == ExecutionKind.interruptedPendingResume) {
      if (!_observedExecution) observe();
      _observedExecution = true;
      _executionNotice = SessionExecutionNotice.interrupted;
      _noticePrompt = prompt;
    } else if (kind != null &&
        kind != ExecutionKind.unknown &&
        kind != ExecutionKind.idle) {
      _observedExecution = true;
      observe();
      _executionNotice = null;
    } else if (kind == ExecutionKind.idle) {
      // A new outcome item, or a new last outcome reported in the same
      // hydration: a re-read rebuilds the last outcome without proving it is
      // this run's.
      final settled =
          (outcome != null && outcome != _observedOutcome) ||
          (current.hydrationGeneration == _observedGeneration &&
              !identical(result, _observedResult));
      if (settled) {
        _executionNotice = null;
      } else if (_observedExecution && _executionNotice == null) {
        _executionNotice = SessionExecutionNotice.unconfirmed;
        _noticePrompt = prompt;
      }
      _observedExecution = false;
      observe();
    }
  }

  /// The lease is open or opening, so a page shown again keeps it instead of
  /// opening another.
  bool get started => opening || _handle != null;

  /// The acknowledged effective mode, never a requested-in-flight value.
  @override
  SessionPermissionModeState get permissionModeState =>
      permissionModes?.effectiveFor(session) ??
      const SessionPermissionModeState.unavailable('noPolicy');

  @override
  int get pendingPermissions => (state?.interactions ?? const [])
      .where((i) => i.kind.known == InteractionKind.permission)
      .length;

  @override
  bool get savingPermissionMode => _savingPermissionMode;
  @override
  bool get canChangePermissionMode =>
      !_disposed &&
      permissionModes != null &&
      permissionModes!.loaded &&
      !permissionModes!.overridesUnreadable &&
      !_savingPermissionMode;

  /// Persists one session override. The returned value is the store's
  /// acknowledgement; nothing changes locally before it resolves. Picking
  /// Allow all while the app default already applies it is a no-op, so the
  /// session never silently pins standing approval authority; an explicit Ask
  /// is always stored, so a later default change cannot widen it.
  @override
  Future<bool> setPermissionMode(PermissionMode mode) {
    if (!canChangePermissionMode) return Future.value(false);
    final current = permissionModeState;
    if (mode == PermissionMode.allowAll &&
        current.source != PermissionModeSource.session &&
        current.mode == mode) {
      return Future.value(true);
    }
    return _changePermissionMode(
      () => permissionModes!.setSessionMode(session, mode),
    );
  }

  /// Drops this session's override so the global default applies again.
  Future<bool> useDefaultPermissionMode() =>
      _changePermissionMode(() => permissionModes!.clearSessionMode(session));

  Future<bool> _changePermissionMode(Future<bool> Function() write) async {
    if (!canChangePermissionMode) return false;
    _savingPermissionMode = true;
    notifyListeners();
    var applied = false;
    try {
      applied = await write();
    } on Object {
      applied = false;
    }
    if (_disposed) return applied;
    _savingPermissionMode = false;
    notifyListeners();
    return applied;
  }

  void _policyChanged() {
    if (_disposed) return;
    notifyListeners();
  }

  SessionState? get state => view?.state;
  PromptOutbox? get outbox => _handle?.outbox;
  SessionTurnActionPort? get turnActions => _handle?.turnActions;
  SessionShellPort? get shells => _handle?.shells;
  SessionStopState get stopState =>
      _handle?.stopState ?? const SessionStopState();
  bool get stopping => stopState.busy;
  bool get canStop =>
      !_disposed &&
      !opening &&
      _credential?.matches(_currentCredential()) == true &&
      phase == SessionLivePhase.live &&
      !(view?.stale ?? true) &&
      // A retry wait is still the same execution, so it can be stopped too.
      switch (state?.execution?.kind.known) {
        ExecutionKind.running || ExecutionKind.retrying => true,
        _ => false,
      } &&
      (_handle?.canStop ?? false);

  Future<void> stopCurrentTurn() async {
    final handle = _handle;
    if (!canStop || handle == null) return;
    final generation = _generation;
    final stopping = handle.stop(id: _commandIds());
    _notify();
    await stopping;
    if (_disposed || generation != _generation || !identical(handle, _handle)) {
      return;
    }
    _notify();
  }

  /// Older history pages into the window one page at a time; once the window
  /// cannot take more, the history viewer is the way back.
  SessionOlderHistoryState get olderHistory =>
      _handle?.olderHistory ?? const SessionOlderHistoryState();
  bool get canLoadOlderHistory =>
      !_disposed &&
      !opening &&
      _credential?.matches(_currentCredential()) == true &&
      phase == SessionLivePhase.live &&
      !(view?.stale ?? true) &&
      (_handle?.canLoadOlderHistory ?? false);

  /// More history exists than the window can page in: the window is full or
  /// lost rows in front, or a live, current window cannot page right now. A window that loaded its
  /// whole history, or one paused while not live, offers nothing here; a
  /// partial page keeps [SessionState.hasMoreHistory] set, so it alone does
  /// not tell.
  bool get olderHistoryBeyondWindow {
    final state = this.state;
    if (state == null || !state.hasMoreHistory || olderHistory.loading) {
      return false;
    }
    if (state.timeline.length >= state.limits.maxItems ||
        olderHistory.trimmed) {
      return true;
    }
    return state.nextHistoryCursor != null &&
        phase == SessionLivePhase.live &&
        !(view?.stale ?? true) &&
        !canLoadOlderHistory;
  }

  Future<void> loadOlderHistory() async {
    final handle = _handle;
    if (!canLoadOlderHistory || handle == null) return;
    final generation = _generation;
    final loading = handle.loadOlderHistory();
    _notify();
    await loading;
    if (_disposed || generation != _generation || !identical(handle, _handle)) {
      return;
    }
    _notify();
  }

  /// Unrestricted is the session's own server rule (ADR-059 §7), separate
  /// from [permissionModeState]; it changes only after explicit confirmation.
  @override
  bool get supportsUnrestricted =>
      !_disposed && (_handle?.supportsUnrestricted ?? false);
  @override
  SessionUnrestrictedState get unrestrictedState =>
      _handle?.unrestrictedState ?? const SessionUnrestrictedState();

  bool get _liveCurrent =>
      !_disposed &&
      !opening &&
      _credential?.matches(_currentCredential()) == true &&
      phase == SessionLivePhase.live &&
      !(view?.stale ?? true);

  @override
  bool get canEnableUnrestricted =>
      _liveCurrent && (_handle?.canEnableUnrestricted ?? false);
  @override
  bool get canDisableUnrestricted =>
      _liveCurrent && (_handle?.canDisableUnrestricted ?? false);
  @override
  bool get canRefreshUnrestricted =>
      _liveCurrent && (_handle?.canRefreshUnrestricted ?? false);

  @override
  Future<void> enableUnrestricted() => _act(
    canEnableUnrestricted,
    (handle) => handle.enableUnrestricted(id: _commandIds()),
  );

  @override
  Future<void> disableUnrestricted() => _act(
    canDisableUnrestricted,
    (handle) => handle.disableUnrestricted(id: _commandIds()),
  );

  @override
  Future<void> refreshUnrestricted() =>
      _act(canRefreshUnrestricted, (handle) => handle.refreshUnrestricted());

  /// True when [action] ran and its lease is still this view's.
  Future<bool> _act(
    bool allowed,
    Future<void> Function(SessionLiveHandle) action,
  ) async {
    final handle = _handle;
    if (!allowed || handle == null) return false;
    final generation = _generation;
    final running = action(handle);
    _notify();
    await running;
    if (_disposed || generation != _generation || !identical(handle, _handle)) {
      return false;
    }
    _notify();
    return true;
  }

  @override
  String? get quotaProfileId => profile.id;

  /// The session's model and agent. A pending or unconfirmed change holds
  /// this session's sends; the prompt itself never carries a selection.
  @override
  bool get supportsSelection =>
      !_disposed && (_handle?.supportsSelection ?? false);
  @override
  SessionSelectionState get selectionState =>
      _handle?.selectionState ??
      SessionSelectionState(selection: state?.selection);

  /// A sub-conversation runs with what its parent chose: its own selection
  /// is shown, never changed here.
  @override
  bool get isChild => _summary.info.lineage.parent != null;

  @override
  bool get canChangeSelection =>
      (_liveCurrent && !isChild && (_handle?.canChangeSelection ?? false)) ||
      // Back from the background, the pick is taken now and switched on the
      // server once the stream is live again (#503).
      // One pick at a time, as with a switch waiting for its report.
      (resumeGrace && !isChild && _pickedLive && _deferredPick == null);

  /// Whether a pick taken during the resume grace still waits for the
  /// stream: the next prompt waits for it, as for any switch (#503).
  bool get selectionDeferred => _deferredPick != null;

  /// Whether this lease could change the selection when it was last live.
  bool _pickedLive = false;

  /// The pick made while the resume grace masked a reconnect: the latest one
  /// is switched once the stream is live again, also after the grace ran
  /// out, so a pick the user saw taken is never lost (#503).
  Future<void> Function()? _deferredPick;

  DateTime? _pickDeadline;
  Timer? _pickTimer;

  /// Takes [pick] now when the lease is live, else keeps it for when it is.
  Future<void> _pick(Future<void> Function() pick) {
    if (_liveCurrent || !resumeGrace) return pick();
    _deferredPick = pick;
    final deadline = _graceEnd!.add(liveResumeGrace);
    _pickDeadline = deadline;
    _pickTimer?.cancel();
    _pickTimer = Timer(deadline.difference(_now().toUtc()), _notify);
    _notify();
    return Future.value();
  }

  void _runDeferredPick() {
    final pick = _deferredPick;
    if (pick == null || !_foreground || !_liveCurrent) return;
    if (!(_handle?.canChangeSelection ?? false)) {
      // Kept a while for the lease to read its selection; one that still
      // cannot switch a grace after the grace drops the pick, so it never
      // holds Send for good.
      if (!_now().toUtc().isBefore(_pickDeadline!)) _deferredPick = null;
      return;
    }
    _deferredPick = null;
    _pickTimer?.cancel();
    unawaited(pick());
  }

  /// Whether health last said the app was in the foreground.
  late bool _foreground;

  /// Whether this view was live when the app last left the foreground.
  bool _liveAtPause = false;
  DateTime? _graceEnd;
  Timer? _graceTimer;

  void _healthChanged() {
    final foreground = health?.foreground ?? true;
    if (foreground != _foreground) {
      _foreground = foreground;
      _graceTimer?.cancel();
      _graceEnd = null;
      if (!foreground) {
        _liveAtPause = _liveCurrent;
      } else if (_liveAtPause) {
        final now = _now().toUtc();
        final end = (health?.resumedAt ?? now).add(liveResumeGrace);
        _graceEnd = end;
        _graceTimer = Timer(end.difference(now), _notify);
      }
    }
    _notify();
  }

  /// Whether a return from the background still masks this view's reconnect
  /// (#503): for up to [liveResumeGrace] after the app comes back, a view
  /// that was live when it left looks live while its stream returns, so the
  /// composer and the pickers stay usable; a server confirmed Offline, a
  /// failure or a terminal phase ends it at once, and a cold open has none.
  bool get resumeGrace {
    final end = _graceEnd;
    if (end == null || _disposed || _liveCurrent) return false;
    if (!_now().toUtc().isBefore(end)) return false;
    if (endpointOffline || failure != null) return false;
    return switch (phase) {
      // A view reopened by the wake starts over from probing.
      SessionLivePhase.probing ||
      SessionLivePhase.connecting ||
      SessionLivePhase.hydrating ||
      SessionLivePhase.reconnecting ||
      SessionLivePhase.degraded ||
      SessionLivePhase.live => true,
      _ => false,
    };
  }

  /// The command id is taken with the gesture, for this lease's session.
  /// A switch the server took is remembered (recents, each agent's model),
  /// also when an unconfirmed switch is settled later.
  @override
  Future<void> selectModel(
    ModelEntry model, {
    String? variant,
    bool Function(SessionSelectionState state)? onlyIf,
    VoidCallback? onNotApplied,
  }) => _pick(() {
    if (isChild || (onlyIf != null && !onlyIf(selectionState))) {
      onNotApplied?.call();
      return Future.value();
    }
    return _switch(
      (project, before) => PendingSelectionSwitch.model(
        model,
        variant,
        project: project,
        before: before,
      ),
      (handle) => handle.selectModel(
        modelId: model.id,
        providerId: model.providerId,
        variant: variant,
        id: _commandIds(),
      ),
    );
  });

  /// Switching to an agent restores the model it last used in this project,
  /// with its variant when the model still lists it (#181), once the server
  /// reports the switch and a next one can be sent. A model changed since
  /// the switch began (by the server with the agent, or by another client),
  /// a refusal, another lease or a newer pick cancels it.
  @override
  Future<void> selectAgent(CatalogEntry agent) =>
      _pick(() => _selectAgent(agent));

  Future<void> _selectAgent(CatalogEntry agent) async {
    final before = selectionState.selection;
    final revision = _modelRevision;
    final generation = _generation;
    final attempt = await _switch(
      (project, before) =>
          PendingSelectionSwitch.agent(agent, project: project, before: before),
      (handle) => handle.selectAgent(agentId: agent.id, id: _commandIds()),
    );
    if (attempt == null ||
        attempt != _switchAttempt ||
        generation != _generation) {
      return;
    }
    _restore = (
      agent: agent.id,
      before: before,
      revision: revision,
      attempt: attempt,
      generation: generation,
    );
    await _restoreAgentModel();
  }

  /// An agent switch the server took, until its model is restored.
  ({
    String agent,
    Selection? before,
    int revision,
    int attempt,
    int generation,
  })?
  _restore;

  /// Counts the model changes this view observed, so a model set and then
  /// set back during an agent switch still cancels its restore.
  int _modelRevision = 0;
  (String?, String?, String?)? _seenModel;

  /// Reads each delivered view's own selection: updates arrive after the
  /// fact, so the latest state could hide a model set and set back.
  void _observeModel(Selection? selection) {
    if (selection == null) return;
    final model = (
      selection.modelProviderId,
      selection.modelId,
      selection.modelVariant,
    );
    if (_seenModel != null && _seenModel != model) _modelRevision++;
    _seenModel = model;
  }

  Future<void> _restoreAgentModel() async {
    final restore = _restore;
    if (restore == null || _disposed) return;
    final state = selectionState;
    final now = state.selection;
    final before = restore.before;
    if (restore.attempt != _switchAttempt ||
        restore.generation != _generation ||
        restore.revision != _modelRevision ||
        state.notice != SessionSelectionNotice.none ||
        now?.agentId != restore.agent ||
        now?.modelId != before?.modelId ||
        now?.modelProviderId != before?.modelProviderId ||
        now?.modelVariant != before?.modelVariant) {
      _restore = null;
      return;
    }
    // A switch the server took waits for its report before the next one.
    if (!canChangeSelection) return;
    _restore = null;
    final project = _project;
    final memory = project == null
        ? null
        : modelPreferences?.agentModel(profile.id, project, restore.agent);
    if (memory == null) return;
    final (key, remembered) = memory;
    final model = state.models
        .where((m) => modelPreferenceKey(m.providerId, m.id) == key)
        .firstOrNull;
    if (model == null) return;
    final variant = remembered != null && model.variants.contains(remembered)
        ? remembered
        : null;
    if (selectionModelKey(now) == key && now?.modelVariant == variant) return;
    await selectModel(model, variant: variant);
  }

  /// Sends one switch; returns its attempt when it was sent and settled
  /// accepted at once, null otherwise.
  Future<int?> _switch(
    PendingSelectionSwitch Function(String project, Selection? before) pending,
    Future<void> Function(SessionLiveHandle) action,
  ) async {
    final allowed = canChangeSelection;
    // Only a pick that sends a switch replaces the one waiting to settle,
    // and an earlier pick that ends after a newer one replaces nothing.
    final attempt = allowed ? ++_switchAttempt : _switchAttempt;
    final project = _project;
    final before = selectionState.selection;
    final sent = await _act(allowed, action);
    if (!sent || attempt != _switchAttempt) return null;
    _pending = project == null ? null : pending(project, before);
    return await _settleSwitch() ? attempt : null;
  }

  /// The last switch this lease sent, until it settles.
  PendingSelectionSwitch? _pending;
  int _switchAttempt = 0;

  /// True when the waiting switch settled as the server taking it.
  Future<bool> _settleSwitch() async {
    final pending = _pending;
    if (pending == null || _disposed) return false;
    final state = selectionState;
    if (state.holdsSend) return false;
    _pending = null;
    final selection = state.selection;
    if (state.notice != SessionSelectionNotice.none ||
        selection == null ||
        !pending.settledIn(selection)) {
      return false;
    }
    final store = modelPreferences;
    if (store != null) await pending.remember(store, profile.id, selection);
    return true;
  }

  /// Alt+Tab-style cycling of the model, agent and variant (#178, #179).
  late final _cycle = SelectionCycle(now: _now);

  /// The next model: favorites, then recents, then the current provider's
  /// models, like the retained reference's `mod+m`.
  Future<void> cycleModel() async {
    if (!canChangeSelection) return;
    final state = selectionState;
    final current = selectionModelKey(state.selection);
    final provider = state.selection?.modelProviderId;
    final offered = {
      for (final m in state.models) modelPreferenceKey(m.providerId, m.id): m,
    };
    final own = state.models.where((m) => m.providerId == provider).toList()
      ..sort((a, b) => a.id.toLowerCase().compareTo(b.id.toLowerCase()));
    final next = _cycle.next(
      SelectionCycleDomain.model,
      current: current,
      // A retired model is not offered, as in the pick (#515), unless the
      // session runs it.
      candidates: [
        for (final key in [
          ...favoriteModels,
          ...recentModels,
          for (final m in own) modelPreferenceKey(m.providerId, m.id),
        ])
          if (offered[key] case final m? when !m.deprecated || key == current)
            key,
      ],
      history: recentModels,
    );
    final model = offered[next];
    if (model == null || next == current) return;
    // With the variant last used with it, as a pick does (#547).
    final remembered = lastVariant(next!);
    await selectModel(
      model,
      variant: model.variants.contains(remembered) ? remembered : null,
    );
  }

  /// The next variant of the current model, Auto among them (`mod+t`).
  Future<void> cycleVariant() async {
    if (!canChangeSelection) return;
    final state = selectionState;
    final key = selectionModelKey(state.selection);
    final model = state.models
        .where((m) => modelPreferenceKey(m.providerId, m.id) == key)
        .firstOrNull;
    final project = _project;
    if (model == null || key == null || model.variants.isEmpty) return;
    const auto = ModelPreferenceStore.autoVariant;
    final current = state.selection?.modelVariant ?? auto;
    final next = _cycle.next(
      SelectionCycleDomain.variant,
      current: current,
      candidates: [auto, ...model.variants],
      history: project == null
          ? const []
          : modelPreferences?.variantRecents(profile.id, project, key) ??
                const [],
    );
    if (next == null || next == current) return;
    await selectModel(model, variant: next == auto ? null : next);
  }

  /// The next agent, or the previous one with [reverse].
  Future<void> cycleAgent({bool reverse = false}) async {
    if (!canChangeSelection) return;
    final state = selectionState;
    final project = _project;
    final current = state.selection?.agentId;
    final next = _cycle.next(
      SelectionCycleDomain.agent,
      current: current,
      candidates: [for (final a in state.agents) a.id],
      history: project == null
          ? const []
          : modelPreferences?.agentRecents(profile.id, project) ?? const [],
      reverse: reverse,
    );
    final agent = state.agents.where((a) => a.id == next).firstOrNull;
    if (agent == null || next == current) return;
    await selectAgent(agent);
  }

  /// Where the favorite and recent models are kept on this device, when the
  /// app graph provides it. The controller never owns or disposes it.
  @override
  final ModelPreferenceStore? modelPreferences;

  /// How [modelPreferences] names a model.
  static String modelKey(ModelEntry model) =>
      modelPreferenceKey(model.providerId, model.id);

  /// Recents are kept per project of this server.
  String? get _project =>
      state?.info?.project?.canonicalDirectory ??
      _summary.info.project?.canonicalDirectory;

  /// This server's favorite models, in the order they were starred.
  @override
  List<String> get favoriteModels =>
      modelPreferences?.favorites(profile.id) ?? const [];

  @override
  String? lastVariant(String modelKey) =>
      modelPreferences?.lastVariant(profile.id, modelKey);

  /// This project's recent models, newest first.
  @override
  List<String> get recentModels => switch (_project) {
    final project? =>
      modelPreferences?.recents(profile.id, project) ?? const [],
    null => const [],
  };

  /// A star can be saved now.
  @override
  bool get canFavoriteModels => modelPreferences?.writable ?? false;

  /// Stars or unstars [model] for this server; false when it was not saved.
  @override
  Future<bool> setFavoriteModel(ModelEntry model, {required bool favorite}) =>
      modelPreferences?.setFavorite(
        profile.id,
        modelKey(model),
        favorite: favorite,
      ) ??
      Future.value(false);

  @override
  Future<void> refreshSelection() => _act(
    _liveCurrent && supportsSelection,
    (handle) => handle.refreshSelection(),
  );

  /// [owner] is the owning session of a child's request shown here.
  SessionPermissionReplyState replyState(
    InteractionId id, {
    SessionRef? owner,
  }) =>
      _handle?.replyState(id, owner: owner) ??
      const SessionPermissionReplyState();

  bool replying(InteractionId id, {SessionRef? owner}) =>
      _handle?.replyState(id, owner: owner).busy ?? false;

  /// Whether this screen's lease can send replies at all. A resident card stays
  /// mounted (disabled) while the lease is not current, so a typed note and the
  /// pending request survive a reconnect instead of disappearing.
  bool get supportsReplies => !_disposed && (_handle?.supportsReplies ?? false);

  /// Manual permission replies need a live, current lease like Stop does, but
  /// never require a running execution: approvals arrive while Turn work runs.
  /// A busy request disables its actions until the stream settles it.
  bool canReply(InteractionRequest request) =>
      !_disposed &&
      !opening &&
      _credential?.matches(_currentCredential()) == true &&
      phase == SessionLivePhase.live &&
      !(view?.stale ?? true) &&
      !replying(request.id, owner: _childOwner(request)) &&
      (_handle?.canReply(request) ?? false);

  /// The owning child session of a request shown in this session, if any.
  SessionRef? _childOwner(InteractionRequest request) {
    final owner = request.owner;
    return owner is SessionOwner && owner.session != session
        ? owner.session
        : null;
  }

  Future<void> replyToPermission({
    required InteractionRequest request,
    required ApprovalResponse response,
  }) async {
    final handle = _handle;
    if (!canReply(request) || handle == null) return;
    final generation = _generation;
    final replying = handle.reply(
      request: request,
      response: response,
      id: _commandIds(),
    );
    _notify();
    await replying;
    if (_disposed || generation != _generation || !identical(handle, _handle)) {
      return;
    }
    _notify();
  }

  bool canReplyForm(InteractionRequest request) =>
      !_disposed &&
      !opening &&
      _credential?.matches(_currentCredential()) == true &&
      phase == SessionLivePhase.live &&
      !(view?.stale ?? true) &&
      !replying(request.id, owner: _childOwner(request)) &&
      (_handle?.canReplyForm(request) ?? false);

  Future<void> replyToForm({
    required InteractionRequest request,
    required FormAnswers answers,
  }) async {
    final handle = _handle;
    if (!canReplyForm(request) || handle == null) return;
    final generation = _generation;
    final replying = handle.replyForm(
      request: request,
      response: FormResponse(answers),
      id: _commandIds(),
    );
    _notify();
    await replying;
    if (_disposed || generation != _generation || !identical(handle, _handle)) {
      return;
    }
    _notify();
  }

  Future<void> dismissForm({required InteractionRequest request}) async {
    final handle = _handle;
    if (!canReplyForm(request) || handle == null) return;
    final generation = _generation;
    final dismissing = handle.dismissForm(request: request, id: _commandIds());
    _notify();
    await dismissing;
    if (_disposed || generation != _generation || !identical(handle, _handle)) {
      return;
    }
    _notify();
  }

  Map<String, dynamic> formDraft(InteractionId id, {SessionRef? owner}) =>
      _interactionDrafts.formDraft(id, owner: owner);

  void setFormFieldDraft(
    InteractionId id,
    String fieldKey,
    dynamic value, {
    SessionRef? owner,
  }) {
    if (_disposed) return;
    _interactionDrafts.setFormField(id, fieldKey, value, owner: owner);
    notifyListeners();
  }

  void clearFormDraft(InteractionId id, {SessionRef? owner}) {
    if (_disposed) return;
    _interactionDrafts.clearFormDraft(id, owner: owner);
    notifyListeners();
  }

  /// Local draft text for a request's rejection note. The card seeds its field
  /// from here and writes every edit back, so an explicit retry or a lease
  /// re-open cannot discard a note the user already typed.
  String permissionNote(InteractionId id, {SessionRef? owner}) =>
      _interactionDrafts.permissionNote(id, owner: owner);

  void setPermissionNote(InteractionId id, String value, {SessionRef? owner}) {
    if (_disposed) return;
    _interactionDrafts.setPermissionNote(id, value, owner: owner);
  }

  String? nativeMessageOf(ItemId id) => _handle?.nativeMessageOf(id);
  SessionLivePhase get phase => view?.phase ?? SessionLivePhase.probing;
  bool get loading =>
      opening ||
      const {
        SessionLivePhase.probing,
        SessionLivePhase.connecting,
        SessionLivePhase.hydrating,
      }.contains(view?.phase);

  /// A terminal state the transport will not recover from on its own.
  bool get canRetry =>
      !opening &&
      (failure != null ||
          const {
            SessionLivePhase.degraded,
            SessionLivePhase.authRequired,
            SessionLivePhase.incompatible,
            SessionLivePhase.evicted,
            SessionLivePhase.closed,
          }.contains(view?.phase));

  EndpointCredential? _currentCredential() {
    if (_disposed || hosts.loading || hosts.storageError) return null;
    for (final current in hosts.profiles) {
      if (current.sameBinding(profile) &&
          hosts.pendingBindingChange != profile.id &&
          !hosts.credentialUnreadable(current)) {
        final credential = hosts.credentialFor(current);
        if (credential != null &&
            (credential.expiresAt == null ||
                _now().toUtc().isBefore(credential.expiresAt!))) {
          return credential;
        }
      }
    }
    return null;
  }

  void _notify() {
    if (_disposed) return;
    _runDeferredPick();
    notifyListeners();
  }

  void _detach() {
    _generation++;
    _awaitingHosts = false;
    _reloadWhileOpening = false;
    _awaitingCredential = null;
    _observedExecution = false;
    _observedOutcome = null;
    _observedResult = null;
    _observedGeneration = null;
    _executionNotice = null;
    _noticePrompt = null;
    // Another lease starts without this one's switch: it settles nothing.
    _pending = null;
    _restore = null;
    _seenModel = null;
    unawaited(_subscription?.cancel());
    _subscription = null;
    _handle?.close();
    _handle = null;
    _expiry?.cancel();
    _expiry = null;
    opening = false;
  }

  SessionLiveFailure _missingCredential() => hosts.loading || hosts.storageError
      ? SessionLiveFailure.unavailable
      : SessionLiveFailure.authenticationRequired;

  void _hostsChanged() {
    // A reload of the saved servers is not a change of credential; the
    // session is checked against them once they are read again.
    if (_disposed) return;
    if (hosts.pendingBindingChange == profile.id ||
        (!hosts.loading &&
            !hosts.storageError &&
            hosts.profiles.any((saved) => saved.id == profile.id) &&
            !hosts.isCurrentProfile(profile))) {
      _detach();
      view = null;
      failure = SessionLiveFailure.sourceChanged;
      _notify();
      return;
    }
    if (hosts.loading) {
      if (opening) _reloadWhileOpening = true;
      return;
    }
    final credential = _currentCredential();
    if (credential != null &&
        _awaitingHosts &&
        _handle == null &&
        !opening &&
        (_awaitingCredential?.matches(credential) ?? true)) {
      unawaited(start());
      return;
    }
    if (credential == null || _credential?.matches(credential) != true) {
      // Servers that could not be read open the session again once they are,
      // but only one that was waiting, opening or open, and only with the
      // credential it had: a session that already failed stays as it is.
      final connected = opening || _handle != null;
      // A stream that already reported a terminal state stays as it is.
      final terminal = const {
        SessionLivePhase.authRequired,
        SessionLivePhase.incompatible,
        SessionLivePhase.evicted,
        SessionLivePhase.closed,
      }.contains(view?.phase);
      final recover =
          _awaitingHosts || (connected && failure == null && !terminal);
      final awaiting = _awaitingCredential ?? (connected ? _credential : null);
      _detach();
      view = null;
      failure = _missingCredential();
      if (hosts.storageError && recover) {
        _awaitingHosts = true;
        _awaitingCredential = awaiting;
      }
      _notify();
    } else if (_deferredPick != null) {
      // The credential checked again: a pick that waited may run now.
      _notify();
    }
  }

  Future<void> start() async {
    if (_disposed) return;
    // A wait for the servers keeps the credential it is bound to, whatever
    // starts again while they still cannot be read.
    final awaiting = _awaitingCredential;
    _detach();
    final credential = _currentCredential();
    if (credential == null) {
      view = null;
      failure = _missingCredential();
      _awaitingHosts = hosts.loading || hosts.storageError;
      if (_awaitingHosts) _awaitingCredential = awaiting;
      _notify();
      return;
    }
    _credential = credential;
    failure = null;
    opening = true;
    final generation = _generation;
    _notify();
    try {
      final handle = await directory.open(
        profile: profile,
        credential: credential,
        session: session,
      );
      if (_disposed || generation != _generation) {
        handle.close();
        return;
      }
      if (handle.session != session) {
        handle.close();
        throw const SessionLiveException(
          SessionLiveFailure.incompatibleResponse,
        );
      }
      _handle = handle;
      if (_shown) handle.prioritize();
      if (credential.expiresAt case final deadline?) {
        _expiry = Timer(deadline.difference(_now().toUtc()), _hostsChanged);
      }
      _subscription = handle.updates.listen((next) {
        if (_disposed || generation != _generation) return;
        _interactionDrafts.prune(next.state, _childOwner);
        _observeExecution(next);
        view = next;
        if (next.phase == SessionLivePhase.evicted) failure = next.failure;
        if (_liveCurrent) {
          _pickedLive = handle.canChangeSelection;
          _runDeferredPick();
        }
        _observeModel(next.state?.selection);
        unawaited(_settleSwitch());
        unawaited(_restoreAgentModel());
        _notify();
      });
    } on Object catch (error) {
      if (_disposed || generation != _generation) return;
      failure = error is SessionLiveException
          ? error.failure
          : SessionLiveFailure.connection;
      // A reload that ran meanwhile may be why this open lost its binding;
      // one that already ended sends no other notice, so the servers are
      // checked now. Any other failure keeps its own handling.
      final interrupted =
          _reloadWhileOpening &&
          (failure == SessionLiveFailure.sourceChanged ||
              failure == SessionLiveFailure.cancelled);
      _awaitingHosts = interrupted;
      _awaitingCredential = interrupted ? credential : null;
      if (interrupted && !hosts.loading) scheduleMicrotask(_hostsChanged);
    } finally {
      if (!_disposed && generation == _generation) {
        opening = false;
        _notify();
      }
    }
  }

  bool _shown = false;

  /// A screen shows this session: it catches up first when several do.
  void prioritize() {
    _shown = true;
    _handle?.prioritize();
  }

  /// No screen shows it any more.
  void leave() {
    _shown = false;
    _handle?.deprioritize();
  }

  /// Opens a fresh lease after a terminal state; reconnecting is the
  /// transport's job, so a live or reconnecting view is left alone.
  Future<void> retry() async {
    if (!canRetry) return;
    view = null;
    await start();
  }

  /// Reopens a view the transport gave up on when trying again may work: the
  /// app returned, the network changed or the server answers again (#467).
  /// A view that needs the user (a credential, a session that is gone, a
  /// changed server) stays as it is.
  void recover() {
    if (!canRetry) return;
    final passing = switch (failure) {
      null => view?.phase == SessionLivePhase.degraded,
      SessionLiveFailure.unavailable ||
      SessionLiveFailure.timeout ||
      SessionLiveFailure.connection ||
      SessionLiveFailure.rateLimited => true,
      _ => false,
    };
    if (passing) unawaited(retry());
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    hosts.removeListener(_hostsChanged);
    health?.removeListener(_healthChanged);
    _pickTimer?.cancel();
    _graceTimer?.cancel();
    permissionModes?.removeListener(_policyChanged);
    modelPreferences?.removeListener(_notify);
    _detach();
    scroll.dispose();
    search.dispose();
    capsuleShown.dispose();
    shellSightings.dispose();
    _composer?.dispose();
    turn.dispose();
    draft.removeListener(_draftChanged);
    drafts?.detach(session, _draftForgotten);
    unawaited(drafts?.flush());
    draft.dispose();
    attachments.dispose();
    super.dispose();
  }
}
