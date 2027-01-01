import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show TextEditingValue, TextSelection;

import '../../platform/sessions/attachment_staging_store.dart';
import '../../platform/sessions/model_preference_store.dart';
import '../../platform/sessions/project_workspace_store.dart';
import '../../platform/sessions/session_draft_store.dart';
import '../../platform/sessions/workspace_draft_store.dart';
import '../../shared/sessions/command_ids.dart';
import '../../shared/sessions/session_actions.dart';
import '../../shared/sessions/session_catalog_source.dart';
import '../../shared/sessions/session_composer_catalog.dart';
import '../hosts/endpoint_health_controller.dart';
import 'composer_attachments_controller.dart';
import 'composer_text_controller.dart';
import 'sessions_controller.dart';
import 'workspace_draft_selection.dart';
import 'workspace_draft_worktree_flow.dart';

enum WorkspaceDraftNotice {
  none,
  fenceFailed,
  rejected,
  unavailable,
  uncertain,
  unreadable,
}

/// A first-send intent, kept only in this process. A relaunch never replays it.
final class WorkspaceFirstPrompt {
  const WorkspaceFirstPrompt({
    required this.key,
    required this.summary,
    required this.text,
    required this.commandId,
    required this.profile,
    this.attachments = const [],
    this.mentions = const [],
    this.dictated = false,
    this.serverCommand,
  });
  final WorkspaceDraftKey key;
  final SessionSummary summary;
  final String text;
  final CommandId commandId;
  final EndpointProfile profile;
  final List<AttachmentRef> attachments;
  final List<MentionRef> mentions;

  /// Whether the prompt goes with the dictation mark (#659).
  final bool dictated;
  final ({String name, String arguments, int argumentsOffset})? serverCommand;
  SessionRef get session => summary.info.ref;
  String get location =>
      Uri(pathSegments: ['', 's', session.host.value, session.nativeId]).path;
}

class WorkspaceDraftController extends ChangeNotifier {
  WorkspaceDraftController({
    required SessionsController catalog,
    required WorkspaceDraftStore store,
    this.health,
    CommandId Function()? commandIds,
    ModelPreferenceStore? modelPreferences,
    AttachmentStagingStore? attachmentStaging,
    ProjectWorkspaceStore? projects,
  }) : _catalog = catalog,
       _store = store,
       _commandIds = commandIds ?? mintCommandId,
       attachments = ComposerAttachmentsController(store: attachmentStaging) {
    selection = WorkspaceDraftSelection(
      canChange: () => !sending && isDraftActive,
      refresh: _refreshDefaults,
      profileId: () => _currentKey?.profileId,
      project: () => _currentKey?.canonicalDirectory,
      modelPreferences: modelPreferences,
    );
    worktree = WorkspaceDraftWorktreeFlow(
      store: _store,
      projects: projects,
      source: () => _catalog.directorySourceForBuild,
      entry: () => _entry,
      changed: _worktreeChanged,
    );
    _catalog.addListener(_catalogChanged);
    health?.addListener(_notify);
    draft.addListener(_draftChanged);
    attachments.addListener(_notify);
    _catalogChanged();
  }
  final SessionsController _catalog;
  final EndpointHealthController? health;
  EndpointHealthView get endpointHealth {
    final profile = _catalog.selectedProfile;
    return profile == null
        ? const EndpointHealthView()
        : health?.view(profile) ?? const EndpointHealthView();
  }

  bool get endpointOffline =>
      endpointHealth.status == EndpointHealthStatus.offline;
  final WorkspaceDraftStore _store;
  final CommandId Function() _commandIds;
  final draft = ComposerTextController();
  final ComposerAttachmentsController attachments;

  /// Whether the conversation starts in a new worktree (#699).
  late final WorkspaceDraftWorktreeFlow worktree;
  final _activeDraftContexts = <WorkspaceDraftKey>{};
  final _unscopedProfiles = <String>{};
  final _unscopedText = <String, SessionDraft>{};
  WorkspaceDraftKey? _currentKey;
  WorkspaceDraftEntry? _entry;
  WorkspaceDraftNotice _notice = WorkspaceDraftNotice.none;
  WorkspaceFirstPrompt? _handoff;
  String? _profile;
  EndpointProfile? _binding;
  bool _changingBinding = false;
  ({ProjectRef? project})? _choice;
  String _location = '';
  int _intent = 0;
  int _restoreGeneration = 0;
  int _edit = 0;

  /// The send under way, but for the making of its worktree: that one can
  /// take minutes, and other drafts stay usable meanwhile.
  Object? _send;
  bool _disposed = false, _applyingDraft = false, _loading = false;
  String _draftText = '';
  List<MentionRef> _mentions = const [];
  DraftDefaults _defaults = const DraftDefaults();
  WorkspaceDraftKey? _defaultsKey;
  int _defaultsGeneration = 0;
  Future<void>? _defaultsRead;
  int _refreshes = 0;

  WorkspaceDraftNotice get notice => _notice;
  bool get sending => _send != null || worktree.preparing(_currentKey);
  bool get loading => _loading;
  WorkspaceDraftKey? get currentKey => _currentKey;
  List<MentionRef> get mentions => _mentions;

  SessionComposerCatalog? get composerCatalog => _catalog.composerCatalog;

  void setMentions(List<MentionRef> next) {
    if (_disposed || _applyingDraft) return;
    _mentions = List<MentionRef>.unmodifiable(next);
    final key = _currentKey;
    if (key != null) {
      _store.save(
        key,
        draft.text,
        mentions: _mentions,
        dictated: draft.dictated,
      );
    }
  }

  /// The server's default agent and model for the draft's location: a
  /// read-only preview, empty until the read answers.
  DraftDefaults get defaults => _defaults;

  /// The agent, model and variant the first send applies, picked with the
  /// composer's chips.
  late final WorkspaceDraftSelection selection;
  WorkspaceDraftEntry? get entry => _entry;
  WorkspaceDraftStatus get status =>
      _entry?.status ?? WorkspaceDraftStatus.ready;
  bool get isDraftActive => _currentKey != null
      ? _activeDraftContexts.contains(_currentKey)
      : _profile != null && _unscopedProfiles.contains(_profile);
  bool get needsDirectory => _currentKey == null;
  bool _focusPending = false;

  /// Asks the draft composer for focus once, even when its page is built
  /// only after the request; a launch on a draft never raises the keyboard.
  void focusComposer() {
    if (_disposed) return;
    _focusPending = true;
    _notify();
  }

  /// Takes the pending focus request, so it is honoured once.
  bool takeFocusRequest() {
    final pending = _focusPending;
    _focusPending = false;
    return pending;
  }

  bool get canSend => canSendText(draft.text);

  /// Whether [text] in the field could go as the first prompt now.
  bool canSendText(String text) =>
      isDraftActive &&
      _currentKey != null &&
      !_loading &&
      !sending &&
      !worktree.blocksSend &&
      !endpointOffline &&
      _catalog.hosts.pendingBindingChange != _profile &&
      status == WorkspaceDraftStatus.ready &&
      !_store.isUnreadable(_currentKey!) &&
      (text.trim().isNotEmpty || attachments.isNotEmpty) &&
      // Never without the files still being prepared.
      !attachments.picking &&
      (_location.isEmpty || _location == '/' || _location == '/sessions') &&
      !_catalog.loading &&
      _catalog.createReason == SessionActionReason.none;

  WorkspaceDraftKey? _deriveKey([String? directory]) {
    final profile = _catalog.selectedProfile;
    if (profile == null) return null;
    final dir =
        directory ??
        _catalog.chosenProject?.project?.canonicalDirectory ??
        _catalog.selectedProject?.project?.canonicalDirectory;
    if (dir == null || dir.isEmpty) return null;
    return WorkspaceDraftKey(
      profileId: profile.id,
      harnessId: profile.id,
      canonicalDirectory: dir,
    );
  }

  Future<void> openDraft({String? directory}) async {
    if (_disposed || _catalog.selectedProfile == null || _send != null) return;
    // The draft on screen goes on by itself once its worktree is ready.
    if (isDraftActive &&
        worktree.preparing(_currentKey) &&
        _deriveKey(directory) == _currentKey) {
      return;
    }
    final carry = _currentKey == null
        ? (text: draft.text, dictated: draft.dictated)
        : _noDraft;
    _intent++;
    _handoff = null;
    _restoreGeneration++;
    // A newly opened draft must not reuse defaults from an earlier visit.
    _defaultsGeneration++;
    _defaultsKey = null;
    _setCurrentKey(_deriveKey(directory));
    _entry = null;
    _profile = _catalog.selectedProfile?.id;
    _choice = _catalog.chosenProject;
    _notice = WorkspaceDraftNotice.none;
    final key = _currentKey;
    if (key == null) {
      _unscopedProfiles.add(_profile!);
      _loading = false;
      _notify();
      return;
    }
    _activeDraftContexts.add(key);
    _loading = true;
    _notify();
    await _restoreDraft(key, carry: carry);
  }

  /// Opens the draft with [text] after what is written there already. False
  /// when it was not written: the draft is on its way out, or another one took
  /// its place meanwhile.
  Future<bool> openDraftWith(String text) async {
    if (sending || worktree.preparing(_currentKey)) return false;
    final opening = openDraft();
    final generation = _restoreGeneration;
    final key = _currentKey;
    await opening;
    if (_disposed ||
        generation != _restoreGeneration ||
        key != _currentKey ||
        !isDraftActive ||
        sending ||
        (key != null && _store.isUnreadable(key))) {
      return false;
    }
    if (draft.text.contains(text)) return true;
    final kept = draft.text.trimRight();
    final next = kept.isEmpty ? text : '$kept\n\n$text';
    draft.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: next.length),
    );
    return true;
  }

  void exitDraft() {
    if (_disposed) return;
    _intent++;
    _restoreGeneration++;
    _loading = false;
    _handoff = null;
    if (_currentKey != null) _activeDraftContexts.remove(_currentKey);
    if (_profile != null) _unscopedProfiles.remove(_profile);
    _notice = WorkspaceDraftNotice.none;
    _notify();
  }

  /// Capture the incoming URI in the router's synchronous intent listener.
  /// The one route change caused by binding is allowed; any other navigation
  /// invalidates the pending send even when it returns to the same context.
  void locationChanged(String location) {
    if (_disposed || location == _location) return;
    _location = location;
    if (_handoff?.location == location) return;
    _intent++;
    _handoff = null;
    if (location.startsWith('/s/')) {
      if (_currentKey != null) _activeDraftContexts.remove(_currentKey);
      if (_profile != null) _unscopedProfiles.remove(_profile);
    }
  }

  WorkspaceFirstPrompt? firstPromptFor(SessionRef ref) =>
      _handoff?.session == ref && _handoff?.location == _location
      ? _handoff
      : null;
  bool owns(WorkspaceFirstPrompt handoff) =>
      identical(_handoff, handoff) &&
      !endpointOffline &&
      !_catalog.hosts.loading &&
      !_catalog.hosts.storageError &&
      _catalog.hosts.pendingBindingChange != handoff.profile.id &&
      _catalog.selectedProfile?.sameBinding(handoff.profile) == true &&
      _location == handoff.location &&
      _currentKey == handoff.key;

  Future<void> finishHandoff(
    WorkspaceFirstPrompt handoff, {
    required bool recorded,
  }) async {
    if (identical(_handoff, handoff)) _handoff = null;
    if (recorded) {
      await _store.finishAttempt(
        handoff.key,
        handoff.commandId.value,
        handoff.text,
      );
      if (handoff.attachments.isNotEmpty) {
        await attachments.clearScope(
          'ws:${handoff.key.storageKey}',
          handoff.attachments,
        );
      }
    }
    if (!_disposed && _currentKey == handoff.key) {
      final generation = _restoreGeneration;
      final entry = await _store.read(handoff.key, shown: false);
      if (!_disposed &&
          _currentKey == handoff.key &&
          generation == _restoreGeneration) {
        _entry = entry;
        _notify();
      }
    }
  }

  Future<void> flush({bool leaving = false}) => _store.flush(leaving: leaving);

  void _catalogChanged() {
    if (_disposed) return;
    final selected = _catalog.selectedProfile;
    final profile = selected?.id;
    final changing =
        profile != null && _catalog.hosts.pendingBindingChange == profile;
    final invalidated =
        (changing && !_changingBinding) ||
        (_binding != null &&
            selected != null &&
            !_binding!.sameBinding(selected));
    if (invalidated) {
      _intent++;
      _handoff = null;
      // The server behind the draft changed: its defaults no longer apply.
      _defaultsGeneration++;
      _defaultsKey = null;
      _defaults = const DraftDefaults();
      selection.reset(_defaults, loading: false);
    }
    // A source that became ready, or a server that changed, answers the draft
    // now. This runs after the invalidation above, so its answer is current.
    final draftKey = _currentKey;
    if (draftKey != null &&
        draftKey.profileId == selected?.id &&
        !_sameDraft(draftKey, _defaultsKey)) {
      unawaited(_loadDefaults(draftKey));
    }
    worktree.sourceChanged();
    _changingBinding = changing;
    _binding = selected;
    final choice = _catalog.chosenProject;
    // A changed row order or a temporarily absent group is not a context
    // switch. Only an explicit choice or another server changes a draft.
    final changed =
        profile != _profile || (choice != null && choice != _choice);
    if (!changed && (isDraftActive || _handoff != null)) {
      if (invalidated) _notify();
      return;
    }
    final key = _deriveKey();
    if (profile == _profile && key == _currentKey) return;
    if (_profile != null && _currentKey == null) {
      _unscopedText[_profile!] = (text: draft.text, dictated: draft.dictated);
    }
    unawaited(_store.flush());
    _intent++;
    _handoff = null;
    _profile = profile;
    _choice = choice;
    _restoreGeneration++;
    _setCurrentKey(key);
    _entry = null;
    _notice = WorkspaceDraftNotice.none;
    _setText(key == null ? _unscopedText[profile] ?? _noDraft : _noDraft);
    if (key != null && _activeDraftContexts.contains(key)) {
      _loading = true;
      unawaited(_restoreDraft(key));
    } else {
      _loading = false;
    }
    _notify();
  }

  static const SessionDraft _noDraft = (text: '', dictated: false);

  void _setText(SessionDraft next) {
    final text = next.text;
    _applyingDraft = true;
    draft.dictated = next.dictated;
    draft.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    _draftText = text;
    _applyingDraft = false;
  }

  /// Reads what the store now holds of the draft's worktree.
  Future<void> _worktreeChanged(WorkspaceDraftKey key) async {
    if (_disposed || _currentKey != key) return;
    final entry = await _store.read(key, shown: false);
    if (_disposed || _currentKey != key) return;
    _entry = entry;
    _notify();
  }

  void _setCurrentKey(WorkspaceDraftKey? key) {
    worktree.bind(key);
    final previous = _currentKey;
    if (previous != null) _store.detach(previous, _draftForgotten);
    _currentKey = key;
    if (key != null) _store.attach(key, _draftForgotten);
    unawaited(
      attachments.bindScope(key == null ? null : 'ws:${key.storageKey}'),
    );
    unawaited(_loadDefaults(key));
  }

  /// Whether two draft keys name the same profile and location.
  static bool _sameDraft(WorkspaceDraftKey? a, WorkspaceDraftKey? b) =>
      a?.profileId == b?.profileId &&
      a?.canonicalDirectory == b?.canonicalDirectory;

  /// Reads the server's default agent and model for the draft's profile and
  /// location, once per draft. A source that is not ready yet leaves the draft
  /// to be asked again. Every change starts a new generation, so an answer
  /// that arrives after the draft moved on is dropped, even when it came from
  /// the same location as the draft's current one.
  Future<void> _loadDefaults(WorkspaceDraftKey? key) {
    if (_sameDraft(key, _defaultsKey)) return _defaultsRead ?? Future.value();
    final generation = ++_defaultsGeneration;
    _defaultsKey = key;
    _defaults = const DraftDefaults();
    selection.reset(_defaults, loading: key != null);
    if (key == null) return Future.value();
    final read = _readDefaults(key, generation);
    _defaultsRead = read;
    return read.whenComplete(() {
      if (identical(_defaultsRead, read)) _defaultsRead = null;
    });
  }

  Future<void> _readDefaults(WorkspaceDraftKey key, int generation) async {
    final loaded = await _catalog.draftDefaults(key.canonicalDirectory);
    if (_disposed || generation != _defaultsGeneration) return;
    if (loaded == null) {
      _defaultsKey = null;
      selection.reset(_defaults, loading: false);
      return;
    }
    _defaults = loaded;
    selection.reset(loaded, loading: false);
    _notify();
    unawaited(_applyNewer(loaded, generation));
  }

  /// Replaces last known lists once the server answers, keeping what the
  /// chips show, unless a picker read them again or a send began meanwhile.
  Future<void> _applyNewer(DraftDefaults shown, int generation) async {
    final loaded = await shown.newer;
    if (_disposed ||
        loaded == null ||
        generation != _defaultsGeneration ||
        !identical(shown, _defaults) ||
        sending) {
      return;
    }
    _defaults = loaded;
    selection.refreshed(loaded);
    _notify();
  }

  /// The pick menus read the lists again on open; the user's pick stays.
  Future<void> _refreshDefaults() async {
    final key = _defaultsKey;
    if (key == null || _defaultsRead != null || sending) return;
    final generation = _defaultsGeneration;
    final refresh = ++_refreshes;
    final loaded = await _catalog.draftDefaults(key.canonicalDirectory);
    // Only the newest read for this draft applies, and never during a send.
    if (_disposed ||
        loaded == null ||
        generation != _defaultsGeneration ||
        refresh != _refreshes ||
        sending) {
      return;
    }
    _defaults = loaded;
    selection.refreshed(loaded);
    _notify();
    unawaited(_applyNewer(loaded, generation));
  }

  void _draftForgotten(String text) {
    if (_disposed || draft.text != text) return;
    _setText(_noDraft);
    _notify();
  }

  Future<void> _restoreDraft(
    WorkspaceDraftKey key, {
    SessionDraft carry = _noDraft,
  }) async {
    final edit = _edit;
    final generation = _restoreGeneration;
    final entry = await _store.read(key);
    if (_disposed || _currentKey != key || generation != _restoreGeneration) {
      return;
    }
    _entry = entry;
    _loading = false;
    worktree.restored(key);
    if (edit == _edit) {
      _mentions = entry?.mentions ?? const [];
      _setText(
        entry == null ? carry : (text: entry.text, dictated: entry.dictated),
      );
    }
    if (_store.isUnreadable(key)) _notice = WorkspaceDraftNotice.unreadable;
    if (entry == null && carry.text.isNotEmpty) {
      _store.save(
        key,
        carry.text,
        mentions: _mentions,
        dictated: carry.dictated,
      );
    }
    _notify();
  }

  void _draftChanged() {
    final text = draft.text;
    if (text == _draftText) return;
    _draftText = text;
    if (_applyingDraft || _disposed) return;
    _edit++;
    final key = _currentKey;
    if (key != null) {
      _store.save(key, text, mentions: _mentions, dictated: draft.dictated);
    } else if (_profile != null) {
      _unscopedText[_profile!] = (text: text, dictated: draft.dictated);
    }
    _notify();
  }

  Future<void> discardAttempt() async {
    final key = _currentKey;
    if (key == null || _disposed || sending) return;
    final intent = ++_intent;
    _handoff = null;
    // A session may already be in the worktree of an uncertain attempt; one
    // that surely was not made leaves its worktree for the next.
    final tree = _entry?.worktree;
    if (!(tree != null &&
            tree.name != null &&
            status != WorkspaceDraftStatus.failed
        ? await _store.setWorktree(
            key,
            DraftWorktree(branch: tree.branch),
            status: WorkspaceDraftStatus.ready,
          )
        : await _store.updateStatus(key, WorkspaceDraftStatus.ready))) {
      if (!_disposed && _currentKey == key && intent == _intent) {
        _notice = WorkspaceDraftNotice.fenceFailed;
        _notify();
      }
      return;
    }
    if (_disposed || _currentKey != key || intent != _intent) return;
    final entry = await _store.read(key, shown: false);
    if (_disposed || _currentKey != key || intent != _intent) return;
    _entry = entry;
    _notice = WorkspaceDraftNotice.none;
    _notify();
  }

  /// [dictated] overrides the draft's own record, for a send that a spoken
  /// word asked for (#669).
  Future<bool> sendFirstPrompt({
    required void Function(
      SessionRef session,
      String prompt,
      CommandId commandId,
    )
    onBound,
    List<MentionRef>? mentions,
    ({String name, String arguments, int argumentsOffset})? serverCommand,
    bool Function()? isCurrent,
    bool? dictated,
  }) async {
    final key = _currentKey;
    final profile = _catalog.selectedProfile;
    if (!canSend || key == null || profile == null || _disposed) return false;
    final intent = _intent;
    final credential = _catalog.hosts.credentialFor(profile);
    bool wanted() =>
        !_disposed &&
        !endpointOffline &&
        _intent == intent &&
        _currentKey == key &&
        isDraftActive &&
        _catalog.selectedProfile?.sameBinding(profile) == true &&
        _catalog.hosts.pendingBindingChange != profile.id &&
        !_catalog.hosts.loading &&
        credential?.matches(_catalog.hosts.credentialFor(profile)) == true;
    // Until the session is created a send its caller withdraws is dropped
    // whole, and the draft stays as it was.
    bool going() => wanted() && (isCurrent?.call() ?? true);
    final text = draft.text;
    final marked = dictated ?? draft.dictated;
    final id = _commandIds();
    var send = _send = Object();
    var fenced = false;
    _notice = WorkspaceDraftNotice.none;
    _notify();
    try {
      final sendMentions = List<MentionRef>.unmodifiable(mentions ?? _mentions);
      Future<bool> fence() async {
        var refused = WorkspaceDraftNotice.fenceFailed;
        if (!await _store.setAttemptFence(
          key,
          commandId: id.value,
          text: text,
          mentions: sendMentions,
          dictated: marked,
          sentElsewhere: () => refused = WorkspaceDraftNotice.uncertain,
        )) {
          if (wanted()) _notice = refused;
          return false;
        }
        fenced = true;
        if (going()) {
          _entry = await _store.read(key, shown: false);
          _notify();
          if (going()) return true;
        }
        await _store.updateStatus(key, WorkspaceDraftStatus.ready);
        return false;
      }

      // While its worktree is made nothing was sent: an app closed there
      // finds the draft as it was, not a send in doubt (#720).
      final tree = _entry?.worktree;
      if (tree == null && !await fence()) return false;
      await _loadDefaults(key);
      if (!going()) {
        if (fenced) {
          await _store.updateStatus(key, WorkspaceDraftStatus.ready);
        }
        return false;
      }
      final String? directory;
      if (tree != null) {
        // What was just typed is kept, should the app close meanwhile.
        await _store.flush();
        _send = null;
        directory = await worktree.prepare(
          key,
          tree,
          bound: () => _catalog.hosts.profiles.any(
            (saved) => saved.id == profile.id && saved.sameBinding(profile),
          ),
        );
        // Left meanwhile, or not made: the draft waits, with what is known.
        if (directory == null || !going()) return false;
        // The project now lists the worktree too, and is read again for it:
        // no session is created before that ends.
        await worktree.hold(key, () async {
          _notify();
          for (
            var waited = 0;
            waited < 120 &&
                going() &&
                _catalog.createReason != SessionActionReason.none;
            waited++
          ) {
            await Future<void>.delayed(const Duration(milliseconds: 250));
          }
        });
        if (!going() || _catalog.createReason != SessionActionReason.none) {
          if (going()) _notice = WorkspaceDraftNotice.unavailable;
          return false;
        }
        send = _send = Object();
        _notify();
        if (!await fence()) return false;
      } else {
        directory = key.canonicalDirectory;
      }
      final result = await _catalog.create(
        directory: directory,
        initialSelection: selection.selection,
      );
      final ref = result.session;
      final validRef =
          ref != null &&
              ref.host.value == key.profileId &&
              ref.harness.value == key.harnessId
          ? ref
          : null;
      if (result.outcome != SessionActionOutcome.accepted || validRef == null) {
        final state =
            const {
              SessionActionOutcome.rejected,
              SessionActionOutcome.unavailable,
            }.contains(result.outcome)
            ? WorkspaceDraftStatus.failed
            : WorkspaceDraftStatus.uncertain;
        await _store.updateStatus(
          key,
          state,
          createdSession: state == WorkspaceDraftStatus.uncertain
              ? validRef
              : null,
        );
        if (wanted()) {
          _entry = await _store.read(key, shown: false);
          _notice = state == WorkspaceDraftStatus.uncertain
              ? WorkspaceDraftNotice.uncertain
              : result.outcome == SessionActionOutcome.rejected
              ? WorkspaceDraftNotice.rejected
              : WorkspaceDraftNotice.unavailable;
        }
        return false;
      }
      if (!await _store.updateStatus(
        key,
        WorkspaceDraftStatus.confirming,
        createdSession: validRef,
      )) {
        if (wanted()) _notice = WorkspaceDraftNotice.fenceFailed;
        return false;
      }
      if (!wanted()) {
        await _store.updateStatus(key, WorkspaceDraftStatus.uncertain);
        return false;
      }
      final task = _catalog.read(validRef);
      SessionSummary? summary;
      try {
        summary = await task?.result;
      } on Object {
        /* Keep the fenced text. */
      }
      if (summary?.info.ref != validRef || !wanted()) {
        await _store.updateStatus(key, WorkspaceDraftStatus.uncertain);
        if (wanted()) {
          _entry = await _store.read(key, shown: false);
          _notice = WorkspaceDraftNotice.uncertain;
        }
        return false;
      }
      if (!await _store.updateStatus(
            key,
            WorkspaceDraftStatus.bound,
            createdSession: validRef,
          ) ||
          !wanted()) {
        return false;
      }
      _entry = await _store.read(key, shown: false);
      if (!wanted()) return false;
      _handoff = WorkspaceFirstPrompt(
        key: key,
        summary: summary!,
        text: text,
        commandId: id,
        profile: profile,
        attachments: attachments.toAttachmentRefs(),
        mentions: sendMentions,
        dictated: marked,
        serverCommand: serverCommand,
      );
      _activeDraftContexts.remove(key);
      onBound(validRef, text, id);
      return true;
    } on Object {
      if (fenced) {
        await _store.updateStatus(key, WorkspaceDraftStatus.uncertain);
      }
      if (wanted()) {
        _entry = await _store.read(key, shown: false);
        _notice = fenced
            ? WorkspaceDraftNotice.uncertain
            : WorkspaceDraftNotice.unavailable;
      }
      return false;
    } finally {
      if (!_disposed && _currentKey == key && isDraftActive) {
        final current = await _store.read(key, shown: false);
        if (!_disposed && _currentKey == key) _entry = current;
      }
      if (identical(_send, send)) _send = null;
      _notify();
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _intent++;
    _restoreGeneration++;
    _handoff = null;
    if (_currentKey case final key?) _store.detach(key, _draftForgotten);
    unawaited(_store.flush());
    _catalog.removeListener(_catalogChanged);
    health?.removeListener(_notify);
    draft.removeListener(_draftChanged);
    attachments.removeListener(_notify);
    draft.dispose();
    attachments.dispose();
    selection.dispose();
    worktree.dispose();
    super.dispose();
  }
}
