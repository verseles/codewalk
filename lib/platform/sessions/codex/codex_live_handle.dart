import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_codex/harness_codex.dart';

import '../../../shared/sessions/prompt_outbox.dart';
import '../../../shared/sessions/session_attachments.dart';
import '../../../shared/sessions/session_composer_catalog.dart';
import '../../../shared/sessions/session_goal.dart';
import '../../../shared/sessions/session_live_source.dart';
import '../../../shared/sessions/session_output_media.dart';
import '../../../shared/sessions/session_permission_reply.dart';
import '../../../shared/sessions/session_plan.dart';
import '../../../shared/sessions/session_project_files.dart';
import '../../../shared/sessions/session_selection.dart';
import '../../../shared/sessions/session_shells.dart';
import '../../../shared/sessions/session_side_question.dart';
import '../../../shared/sessions/session_stop.dart';
import '../../../shared/sessions/session_terminal.dart';
import '../../../shared/sessions/session_turn_actions.dart';
import '../../../shared/sessions/session_unrestricted.dart';
import '../../../shared/sessions/session_usage.dart';
import 'codex_files.dart';
import 'codex_shell_ports.dart';
import 'codex_slot.dart';
import 'codex_turn_port.dart';

/// One screen's lease on a conversation of a [CodexSlot].
final class CodexLiveHandle
    implements
        SessionLiveHandle,
        SessionGoalSource,
        SessionSideQuestionSource,
        SessionTurnActionSource,
        SessionShellSource,
        SessionShellRunSource,
        SessionTerminalSource,
        SessionAttachmentSource,
        SessionProjectFilesSource,
        SessionProjectFileWriteSource,
        SessionComposerCatalogSource,
        SessionPlanSource,
        SessionOutputMediaSource,
        SessionUsageSource {
  CodexLiveHandle(this._slot, this.session, {required this.watching});

  final CodexSlot _slot;
  final bool watching;
  @override
  final SessionRef session;
  final _views = StreamController<SessionLiveView>.broadcast();
  bool _closed = false;

  SessionOlderHistoryState _older = const SessionOlderHistoryState();

  void emit(SessionLiveView view) {
    if (!_closed) _views.add(view);
  }

  void detach() {
    if (_closed) return;
    _closed = true;
    _views.add(
      SessionLiveView(session: session, phase: SessionLivePhase.closed),
    );
    unawaited(_views.close());
  }

  @override
  SessionLiveView get current => _closed
      ? SessionLiveView(session: session, phase: SessionLivePhase.closed)
      : _slot.view(session);

  @override
  Stream<SessionLiveView> get updates => Stream.multi((listener) {
    listener.add(current);
    final subscription = _views.stream.listen(
      listener.add,
      onDone: listener.close,
    );
    listener.onCancel = subscription.cancel;
  });

  @override
  void prioritize() {
    if (!_closed) _slot.sessions.prioritize(session);
  }

  @override
  void deprioritize() {}

  @override
  PromptOutbox? get outbox => _closed ? null : _slot.outbox;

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
  bool get supportsReplies => !_closed;
  @override
  SessionPermissionReplyState replyState(
    InteractionId id, {
    SessionRef? owner,
  }) => _closed ? const SessionPermissionReplyState() : _slot.replyState(id);
  @override
  bool canReply(InteractionRequest request) =>
      !_closed && _slot.canReply(session, request);
  @override
  Future<void> reply({
    required InteractionRequest request,
    required ApprovalResponse response,
    required CommandId id,
  }) async {
    if (!_closed) _slot.reply(session, request, response, id);
  }

  @override
  bool canReplyForm(InteractionRequest request) => canReply(request);
  @override
  Future<void> replyForm({
    required InteractionRequest request,
    required FormResponse response,
    required CommandId id,
  }) async {
    if (!_closed) _slot.reply(session, request, response, id);
  }

  @override
  Future<void> dismissForm({
    required InteractionRequest request,
    required CommandId id,
  }) async {
    if (!_closed) _slot.reply(session, request, null, id);
  }

  @override
  SessionUnrestrictedControl get unrestrictedControl =>
      SessionUnrestrictedControl.separateWithoutSandbox;
  @override
  bool get supportsUnrestricted => !_closed && _slot.unrestricted.supported;
  @override
  SessionUnrestrictedState get unrestrictedState => _closed
      ? const SessionUnrestrictedState()
      : _slot.unrestricted.state(session);
  @override
  bool get canEnableUnrestricted =>
      !_closed && _slot.unrestricted.canChange(session, enable: true);
  @override
  bool get canDisableUnrestricted =>
      !_closed && _slot.unrestricted.canChange(session, enable: false);
  @override
  bool get canRefreshUnrestricted =>
      !_closed && _slot.unrestricted.canRefresh(session);
  @override
  Future<void> enableUnrestricted({required CommandId id}) async {
    if (!_closed) await _slot.unrestricted.change(session, id, enable: true);
  }

  @override
  Future<void> disableUnrestricted({required CommandId id}) async {
    if (!_closed) await _slot.unrestricted.change(session, id, enable: false);
  }

  @override
  Future<void> refreshUnrestricted() async {
    if (!_closed) await _slot.unrestricted.refresh(session);
  }

  @override
  bool get supportsSelection => !_closed;
  @override
  SessionSelectionState get selectionState =>
      _closed ? const SessionSelectionState() : _slot.selectionState(session);
  @override
  bool get canChangeSelection => !_closed && _slot.canChangeSelection(session);
  @override
  Future<void> selectModel({
    required String modelId,
    required String providerId,
    String? variant,
    required CommandId id,
  }) async {
    if (_closed) return;
    await _slot.changeSettings(
      session,
      (now) => Selection(
        modelId: modelId,
        modelProviderId: providerId,
        modelVariant: variant,
        modeId: now.modeId,
      ),
      id,
    );
  }

  @override
  Future<void> selectAgent({
    required String agentId,
    required CommandId id,
  }) async {
    if (_closed) return;
    await _slot.changeSettings(
      session,
      (now) => Selection(
        modelId: now.modelId,
        modelProviderId: now.modelProviderId,
        modelVariant: now.modelVariant,
        modeId: agentId,
      ),
      id,
    );
  }

  @override
  Future<void> refreshSelection() async {
    if (!_closed) await _slot.refreshSelection(session);
  }

  @override
  SessionOlderHistoryState get olderHistory => _closed
      ? const SessionOlderHistoryState()
      : SessionOlderHistoryState(
          loading: _slot.sessions.isLoadingOlder(session),
          failure: _older.failure,
          trimmed:
              (_slot.sessions.store.peek(session)?.timeline.length ?? 0) >=
              _slot.sessions.store.limits.maxItems,
        );
  @override
  bool get canLoadOlderHistory =>
      !_closed && _slot.sessions.canLoadOlder(session);
  @override
  Future<void> loadOlderHistory() async {
    if (!canLoadOlderHistory) return;
    _older = const SessionOlderHistoryState();
    try {
      await _slot.sessions.loadOlder(session);
    } on CodexCallException catch (error) {
      _older = SessionOlderHistoryState(
        failure: error.failure == CodexCallFailure.unanswered
            ? SessionLiveFailure.timeout
            : SessionLiveFailure.unavailable,
      );
      if (!_closed) _slot.publish(session);
    }
  }

  @override
  String? nativeMessageOf(ItemId id) =>
      codexClientIdOf(id) ??
      (id.value.startsWith('user|') ? id.value.split('|').last : null);

  @override
  SessionGoalPort? get goals =>
      _closed ? null : _slot.goalPort(session, () => !_closed);

  @override
  SessionSideQuestionPort? get sideQuestions =>
      _closed ? null : _slot.sideQuestionPort(session, () => !_closed);

  static Map<String, Capability> _native(Iterable<String> keys) => {
    for (final key in keys)
      key: Capability(
        support: const OpenValue.known(Support.native),
        verified: true,
      ),
  };

  late final _turn = CodexTurnPort(_slot, session, () => !_closed);
  @override
  SessionTurnActionPort? get turnActions => _closed ? null : _turn;

  late final _shells = CodexShellPort(_slot, session, () => !_closed);
  @override
  SessionShellPort? get shells => _closed ? null : _shells;

  late final _shellRun = CodexShellRunPort(_slot, session, () => !_closed);
  @override
  SessionShellRunPort? get shellRun => _closed ? null : _shellRun;

  @override
  Map<String, Capability> get terminalCapabilities => _closed
      ? const {}
      : _native(const [
          TerminalCapabilities.pty,
          TerminalCapabilities.userShell,
        ]);

  /// This lease, still open, on a thread that is still in [root].
  bool _inProject(String root) {
    if (_closed) return false;
    final view = _slot.view(session);
    final project = view.state?.info?.project?.canonicalDirectory;
    return view.phase != SessionLivePhase.evicted &&
        (project == null || project == root);
  }

  // One port per project, so its readers keep the same object.
  (String, SessionTerminalPort)? _terminal;
  (String, ProjectFiles)? _files;
  (String, ProjectFileWriter)? _writer;

  @override
  SessionTerminalPort? terminalFor(String root) {
    if (!_inProject(root)) return null;
    if (_terminal?.$1 != root) {
      _terminal = (root, _slot.terminals.port(root, () => _inProject(root)));
    }
    return _terminal!.$2;
  }

  @override
  ProjectFiles? projectFiles(String root) {
    if (!_inProject(root)) return null;
    if (_files?.$1 != root) {
      _files = (
        root,
        CodexProjectFiles(_slot.server, root, () => _inProject(root)),
      );
    }
    return _files!.$2;
  }

  @override
  Map<String, Capability> get fileCapabilities =>
      _closed ? const {} : _native(const [FileCapabilities.write]);

  @override
  ProjectFileWriter? projectFileWriter(String root) {
    if (!_inProject(root)) return null;
    if (_writer?.$1 != root) {
      _writer = (
        root,
        CodexFileWriter(_slot.server, root, () => _inProject(root)),
      );
    }
    return _writer!.$2;
  }

  /// The pictures its tools return (#695).
  @override
  Map<String, Capability> get mediaCapabilities =>
      _closed ? const {} : _native(MediaCapabilities.keys);

  /// No notice of it names a file.
  @override
  OutputMediaFile? outputMediaFile(AttachmentRef ref) => null;

  @override
  AttachmentFacet? get attachments => _closed ? null : _slot.attachments;
  @override
  bool get supportsStageUpload => !_closed;
  @override
  bool get supportsMediaRead => !_closed;

  @override
  SessionComposerCatalog? get composerCatalog =>
      _closed ? null : _slot.composerCatalog;

  @override
  Map<String, Capability> get planCapabilities =>
      _closed ? const {} : _native(PlanCapabilities.keys);

  @override
  Map<String, Capability> get usageCapabilities => _closed
      ? const {}
      : _native(const [UsageCapabilities.tokens, UsageCapabilities.context]);

  @override
  void close() {
    if (_closed) return;
    _slot.release(this);
    detach();
  }
}
