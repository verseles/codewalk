import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_opencode/harness_opencode.dart';
import '../../shared/sessions/prompt_outbox.dart';
import '../../shared/sessions/session_attachments.dart';
import '../../shared/sessions/session_composer_catalog.dart';
import '../../shared/sessions/session_goal.dart';
import '../../shared/sessions/session_live_source.dart';
import '../../shared/sessions/session_output_media.dart';
import '../../shared/sessions/session_permission_reply.dart';
import '../../shared/sessions/session_plan.dart';
import '../../shared/sessions/session_project_changes.dart';
import '../../shared/sessions/session_project_files.dart';
import '../../shared/sessions/session_prompt_index.dart';
import '../../shared/sessions/session_selection.dart';
import '../../shared/sessions/session_shells.dart';
import '../../shared/sessions/session_side_question.dart';
import '../../shared/sessions/session_stop.dart';
import '../../shared/sessions/session_terminal.dart';
import '../../shared/sessions/session_turn_actions.dart';
import '../../shared/sessions/session_unrestricted.dart';
import '../../shared/sessions/session_usage.dart';
import 'opencode_command_lane.dart';
import 'opencode_profile_slot.dart';
import 'opencode_project_files.dart';
import 'opencode_prompt_index_port.dart';

/// One live session's lease on an [OpenCodeProfileSlot]. It only delegates to
/// the slot, and lives in its own file so the slot stays below the
/// architecture guard's file-size limit.
final class OpenCodeLiveHandle
    implements
        SessionLiveHandle,
        SessionTurnActionSource,
        SessionShellSource,
        SessionTerminalSource,
        SessionShellRunSource,
        SessionCommandSource,
        SessionSideQuestionSource,
        SessionPromptIndexSource,
        SessionGoalSource,
        SessionComposerCatalogSource,
        SessionAttachmentSource,
        SessionProjectFilesSource,
        SessionProjectFileWriteSource,
        SessionProjectChangesSource,
        SessionOutputMediaSource,
        SessionPlanSource,
        SessionUsageSource,
        SessionSubagentCostSource {
  OpenCodeLiveHandle(this._slot, this.session, {this.watching = true});
  final OpenCodeProfileSlot _slot;

  /// Whether a screen holds this lease; one that does not never lets the
  /// session's requests be answered on the user's behalf (#542).
  final bool watching;
  @override
  final SessionRef session;
  final _controller = StreamController<SessionLiveView>.broadcast();
  bool _closed = false;

  @override
  SessionLiveView get current => _closed
      ? SessionLiveView(session: session, phase: SessionLivePhase.closed)
      : _slot.view(session);

  @override
  Stream<SessionLiveView> get updates => Stream.multi((listener) {
    listener.add(current);
    final subscription = _controller.stream.listen(
      listener.add,
      onDone: listener.close,
    );
    listener.onCancel = subscription.cancel;
  });

  @override
  PromptOutbox? get outbox => _closed ? null : _slot.outbox;

  @override
  SessionTurnActionPort? get turnActions =>
      _closed ? null : _slot.turns?.port(session, () => !_closed);

  @override
  SessionShellPort? get shells =>
      _closed ? null : _slot.shells?.port(session, () => !_closed);

  String? _cachedTerminalCapabilitiesVersion;
  bool? _cachedTerminalPtySupported;
  Map<String, Capability>? _cachedTerminalCapabilities;

  @override
  Map<String, Capability> get terminalCapabilities {
    if (_closed) return const {};
    final version = _slot.version;
    final ptySupported = _slot.ptySupported;
    if (_cachedTerminalCapabilities != null &&
        _cachedTerminalCapabilitiesVersion == version &&
        _cachedTerminalPtySupported == ptySupported) {
      return _cachedTerminalCapabilities!;
    }
    _cachedTerminalCapabilitiesVersion = version;
    _cachedTerminalPtySupported = ptySupported;
    return _cachedTerminalCapabilities = openCodeTerminalCapabilities(
      version,
      ptySupported: ptySupported,
    );
  }

  (String, SessionTerminalPort?)? _terminal;

  @override
  SessionTerminalPort? terminalFor(String root) {
    if (_closed || !_inProject(root)) return null;
    if (terminalCapabilities[TerminalCapabilities.pty]?.isAvailable != true) {
      return null;
    }
    final lane = _slot.terminals;
    if (lane == null) return null;
    final known = _terminal;
    if (known != null && known.$1 == root) return known.$2;
    final port = lane.portFor(
      directory: root,
      usable: () => _inProject(root),
      supportsPty: () =>
          terminalCapabilities[TerminalCapabilities.pty]?.isAvailable == true,
    );
    _terminal = (root, port);
    return port;
  }

  @override
  SessionShellRunPort? get shellRun {
    if (_closed) return null;
    if (terminalCapabilities[TerminalCapabilities.userShell]?.isAvailable !=
        true) {
      return null;
    }
    return _slot.runtimeLanes?.shellRunPort(
      session,
      () => !_closed && _slot.view(session).phase != SessionLivePhase.evicted,
    );
  }

  @override
  SessionSideQuestionPort? get sideQuestions {
    if (_closed) return null;
    final caps = openCodeComposerCapabilities(_slot.version);
    if (caps[ComposerCapabilities.sideQuestion]?.isAvailable != true) {
      return null;
    }
    return _slot.runtimeLanes?.sideQuestionPort(
      session,
      () => !_closed && _slot.view(session).phase != SessionLivePhase.evicted,
    );
  }

  @override
  SessionPromptIndexPort? get promptIndex {
    final reader = _closed ? null : _slot.composerReader;
    final version = _slot.version;
    return reader != null &&
            version != null &&
            openCodeHistoryCapabilities(
              version,
            )[HistoryCapabilities.promptIndex]!.isAvailable
        ? OpenCodePromptIndexPort.of(reader, session, version: version)
        : null;
  }

  @override
  SessionGoalPort? get goals =>
      _closed ? null : _slot.runtimeLanes?.goalPort(session, () => !_closed);

  @override
  SessionCommandPort? get commands {
    if (_closed) return null;
    final caps = openCodeComposerCapabilities(_slot.version);
    if (caps[ComposerCapabilities.commands]?.isAvailable != true) {
      return null;
    }
    return _slot.commandPort(
      session,
      () => !_closed && _slot.view(session).phase != SessionLivePhase.evicted,
    );
  }

  OpenCodeSessionReader? _composerCatalogReader;
  OpenCodeComposerCatalog? _composerCatalog;

  @override
  SessionComposerCatalog? get composerCatalog {
    final reader = _closed ? null : _slot.composerReader;
    if (reader == null) return null;
    if (identical(reader, _composerCatalogReader) && _composerCatalog != null) {
      return _composerCatalog;
    }
    _composerCatalogReader = reader;
    return _composerCatalog = OpenCodeComposerCatalog(
      reader: reader,
      connectedVersion: () => _slot.version,
    );
  }

  String? _cachedUsageCapabilitiesVersion;
  Map<String, Capability>? _cachedUsageCapabilities;

  @override
  Map<String, Capability> get usageCapabilities {
    if (_closed) return const {};
    final version = _slot.version;
    if (_cachedUsageCapabilities != null &&
        _cachedUsageCapabilitiesVersion == version) {
      return _cachedUsageCapabilities!;
    }
    _cachedUsageCapabilitiesVersion = version;
    return _cachedUsageCapabilities = openCodeUsageCapabilities(version);
  }

  @override
  Future<Cost?> subagentCost({required bool Function() wanted}) async {
    final reader = _closed ? null : _slot.composerReader;
    return reader == null
        ? null
        : readOpenCodeSubagentCost(
            reader,
            session,
            wanted: () => !_closed && wanted(),
          );
  }

  String? _cachedPlanCapabilitiesVersion;
  Map<String, Capability>? _cachedPlanCapabilities;

  @override
  Map<String, Capability> get planCapabilities {
    if (_closed) return const {};
    final version = _slot.version;
    if (_cachedPlanCapabilities != null &&
        _cachedPlanCapabilitiesVersion == version) {
      return _cachedPlanCapabilities!;
    }
    _cachedPlanCapabilitiesVersion = version;
    return _cachedPlanCapabilities = openCodePlanCapabilities(version);
  }

  @override
  AttachmentFacet? get attachments => _closed ? null : _slot.attachments;

  String? _cachedFileCapabilitiesVersion;
  Map<String, Capability>? _cachedFileCapabilities;

  @override
  Map<String, Capability> get fileCapabilities {
    if (_closed) return const {};
    final version = _slot.version;
    if (_cachedFileCapabilities != null &&
        _cachedFileCapabilitiesVersion == version) {
      return _cachedFileCapabilities!;
    }
    _cachedFileCapabilitiesVersion = version;
    return _cachedFileCapabilities = openCodeFileCapabilities(version);
  }

  @override
  Map<String, Capability> get mediaCapabilities =>
      _closed ? const {} : openCodeMediaCapabilities(_slot.version);

  @override
  OutputMediaFile? outputMediaFile(AttachmentRef ref) {
    final path = _closed ? null : openCodeGeneratedPath(ref);
    if (path == null) return null;
    final place = openCodeOutputPlace(
      path,
      project: _slot.view(session).state?.info?.project?.canonicalDirectory,
      temporary: _slot.attachments?.temporaryPath,
    );
    if (place == null) return null;
    final files = place.inProject
        ? projectFiles(place.root)
        : _slot.files.forRoot(place.root, usable: () => !_closed);
    return files == null
        ? null
        : (files: files, path: place.path, inProject: place.inProject);
  }

  /// One port per project root, so its readers keep the same object.
  (String, ProjectFiles?)? _files;
  (String, ProjectFileWriter?)? _fileWriter;

  @override
  ProjectFiles? projectFiles(String root) {
    if (_closed || !_inProject(root)) return null;
    final known = _files;
    if (known != null && known.$1 == root) return known.$2;
    final files = _slot.files.forRoot(root, usable: () => _inProject(root));
    _files = (root, files);
    return files;
  }

  @override
  ProjectFileWriter? projectFileWriter(String root) {
    if (_closed || !_inProject(root)) return null;
    if (fileCapabilities[FileCapabilities.write]?.isAvailable != true) {
      return null;
    }
    final known = _fileWriter;
    if (known != null && known.$1 == root) return known.$2;
    final writer = _slot.files.writerForRoot(
      root,
      usable: () => _inProject(root),
      supportsWrite: () =>
          fileCapabilities[FileCapabilities.write]?.isAvailable == true,
    );
    _fileWriter = (root, writer);
    return writer;
  }

  (String, ProjectChanges?)? _changes;

  @override
  ProjectChanges? projectChanges(String root) {
    if (_closed || !_inProject(root)) return null;
    if (fileCapabilities[ChangeCapabilities.read]?.isAvailable != true) {
      return null;
    }
    final known = _changes;
    if (known != null && known.$1 == root) return known.$2;
    final changes = _slot.files.changesForRoot(
      root,
      usable: () => _inProject(root),
    );
    _changes = (root, changes);
    return changes;
  }

  /// This lease, still open, on a session the server still has and that is
  /// still in [root] once known.
  bool _inProject(String root) {
    if (_closed) return false;
    final view = _slot.view(session);
    if (view.phase == SessionLivePhase.evicted) return false;
    final project = view.state?.info?.project?.canonicalDirectory;
    return project == null || project == root;
  }

  @override
  bool get supportsStageUpload =>
      !_closed && (_slot.attachments?.supportsStageUpload ?? false);

  @override
  bool get supportsMediaRead =>
      !_closed && (_slot.attachments?.supportsMediaRead ?? false);

  @override
  SessionStopState get stopState =>
      _closed ? const SessionStopState() : _slot.stopState(session);

  @override
  bool get canStop => !_closed && _slot.canStop(session);

  @override
  Future<void> stop({required CommandId id}) async {
    if (!_closed) await _slot.stop(session, id);
  }

  @override
  SessionOlderHistoryState get olderHistory =>
      _closed ? const SessionOlderHistoryState() : _slot.olderHistory(session);

  @override
  bool get canLoadOlderHistory =>
      !_closed && _slot.canLoadOlderHistory(session);

  @override
  Future<void> loadOlderHistory() async {
    if (!_closed) await _slot.loadOlderHistory(session);
  }

  @override
  SessionUnrestrictedControl get unrestrictedControl =>
      SessionUnrestrictedControl.autoApprove;
  @override
  bool get supportsUnrestricted => !_closed && _slot.supportsUnrestricted;

  @override
  SessionUnrestrictedState get unrestrictedState => _closed
      ? const SessionUnrestrictedState()
      : _slot.unrestrictedState(session);

  @override
  bool get canEnableUnrestricted =>
      !_closed && _slot.canEnableUnrestricted(session);

  @override
  bool get canDisableUnrestricted =>
      !_closed && _slot.canDisableUnrestricted(session);

  @override
  bool get canRefreshUnrestricted =>
      !_closed && _slot.canRefreshUnrestricted(session);

  @override
  Future<void> enableUnrestricted({required CommandId id}) async {
    if (!_closed) await _slot.enableUnrestricted(session, id);
  }

  @override
  Future<void> disableUnrestricted({required CommandId id}) async {
    if (!_closed) await _slot.disableUnrestricted(session, id);
  }

  @override
  Future<void> refreshUnrestricted() async {
    if (!_closed && _slot.canRefreshUnrestricted(session)) {
      await _slot.refreshUnrestricted(session);
    }
  }

  @override
  bool get supportsSelection => !_closed && _slot.selection != null;

  @override
  SessionSelectionState get selectionState => _closed
      ? const SessionSelectionState()
      : _slot.selection?.state(session) ??
            SessionSelectionState(selection: current.state?.selection);

  @override
  bool get canChangeSelection =>
      !_closed && (_slot.selection?.canChange(session) ?? false);

  @override
  Future<void> selectModel({
    required String modelId,
    required String providerId,
    String? variant,
    required CommandId id,
  }) async {
    if (_closed) return;
    await _slot.selection?.selectModel(
      session,
      modelId: modelId,
      providerId: providerId,
      variant: variant,
      id: id,
    );
  }

  @override
  Future<void> selectAgent({
    required String agentId,
    required CommandId id,
  }) async {
    if (_closed) return;
    await _slot.selection?.selectAgent(session, agentId: agentId, id: id);
  }

  @override
  Future<void> refreshSelection() async {
    if (!_closed) await _slot.selection?.refresh(session);
  }

  @override
  bool get supportsReplies => !_closed && _slot.supportsReplies;

  @override
  SessionPermissionReplyState replyState(
    InteractionId id, {
    SessionRef? owner,
  }) => _closed
      ? const SessionPermissionReplyState()
      : _slot.replyState(session, id, owner: owner);

  @override
  bool canReply(InteractionRequest request) =>
      !_closed && _slot.canReply(session, request);

  @override
  Future<void> reply({
    required InteractionRequest request,
    required ApprovalResponse response,
    required CommandId id,
  }) async {
    if (!_closed) {
      await _slot.reply(
        ref: session,
        request: request,
        response: response,
        id: id,
      );
    }
  }

  @override
  bool canReplyForm(InteractionRequest request) =>
      !_closed && _slot.canReplyForm(session, request);

  @override
  Future<void> replyForm({
    required InteractionRequest request,
    required FormResponse response,
    required CommandId id,
  }) async {
    if (!_closed) {
      await _slot.replyForm(
        ref: session,
        request: request,
        response: response,
        id: id,
      );
    }
  }

  @override
  Future<void> dismissForm({
    required InteractionRequest request,
    required CommandId id,
  }) async {
    if (!_closed) {
      await _slot.dismissForm(ref: session, request: request, id: id);
    }
  }

  @override
  String? nativeMessageOf(ItemId id) => openCodeMessageIdOf(id, session);

  void emit(SessionLiveView view) {
    if (!_closed) _controller.add(view);
  }

  void detach() {
    if (_closed) return;
    _controller.add(
      SessionLiveView(session: session, phase: SessionLivePhase.closed),
    );
    _closed = true;
    unawaited(_controller.close());
  }

  @override
  void prioritize() {
    if (!_closed) _slot.priority.ask(this, session);
  }

  @override
  void deprioritize() {
    if (!_closed) _slot.priority.withdraw(this, session);
  }

  @override
  void close() {
    if (_closed) return;
    _slot.release(this);
    detach();
  }
}
