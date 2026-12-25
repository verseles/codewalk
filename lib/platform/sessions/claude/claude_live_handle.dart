import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_claude/harness_claude.dart' show isClaudeUuid;

import '../../../shared/sessions/command_ids.dart';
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
import '../../../shared/sessions/session_work_stop.dart';
import 'claude_attachments.dart';
import 'claude_composer_catalog.dart';
import 'claude_goal_port.dart';
import 'claude_mentions.dart';
import 'claude_models.dart';
import 'claude_project_files.dart';
import 'claude_side_question_port.dart';
import 'claude_slot.dart';
import 'claude_terminal.dart';
import 'claude_turn_port.dart';
import 'claude_work_output.dart';
import 'claude_work_stop.dart';

/// One screen's lease on a watched Claude Code session.
final class ClaudeLiveHandle
    implements
        SessionLiveHandle,
        SessionComposerCatalogSource,
        SessionCommandSource,
        SessionCommandPort,
        SessionPlanSource,
        SessionGoalSource,
        SessionTurnActionSource,
        SessionUsageSource,
        SessionWorkStopSource,
        SessionAttachmentSource,
        SessionProjectFilesSource,
        SessionMentionFilesSource,
        SessionOutputMediaSource,
        SessionProjectFileWriteSource,
        SessionTerminalSource,
        SessionWorkOutputSource,
        SessionSideQuestionSource {
  ClaudeLiveHandle(this._slot, this.session, {required this.watching});

  final ClaudeSlot _slot;
  final bool watching;
  @override
  final SessionRef session;
  final _views = StreamController<SessionLiveView>.broadcast();
  bool _closed = false;

  void emit(SessionLiveView view) {
    if (!_closed) _views.add(view);
  }

  void detach() {
    if (_closed) return;
    _closed = true;
    _views.add(current);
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

  bool get _mutable => !_closed && !_slot.readOnly(session);

  @override
  PromptOutbox? get outbox => _mutable ? _slot.outbox : null;

  @override
  SessionStopState get stopState =>
      _closed ? const SessionStopState() : _slot.stopState(session);
  @override
  bool get canStop => _mutable && _slot.canStop(session);
  @override
  Future<void> stop({required CommandId id}) async {
    if (canStop) await _slot.stop(session, id);
  }

  @override
  bool get supportsReplies => _mutable;
  @override
  SessionPermissionReplyState replyState(
    InteractionId id, {
    SessionRef? owner,
  }) {
    // A sub-agent's request is answered in its conversation (#715).
    final known =
        owner == null ||
        owner == session ||
        _slot.sessions.interaction(session, id)?.owner ==
            SessionOwner(owner, origin: session);
    return _closed || !known
        ? const SessionPermissionReplyState()
        : _slot.replyState(session, id);
  }

  @override
  bool canReply(InteractionRequest request) =>
      _mutable && _slot.canReply(session, request);

  @override
  Future<void> reply({
    required InteractionRequest request,
    required ApprovalResponse response,
    required CommandId id,
  }) async {
    if (canReply(request) &&
        request.choices.any((choice) => choice.id == response.choiceId)) {
      await _slot.reply(
        session,
        request,
        response,
        id,
        allowed: () => !_closed,
      );
    }
  }

  @override
  bool canReplyForm(InteractionRequest request) =>
      request.form != null && canReply(request);
  @override
  Future<void> replyForm({
    required InteractionRequest request,
    required FormResponse response,
    required CommandId id,
  }) async {
    if (canReplyForm(request)) {
      await _slot.reply(
        session,
        request,
        response,
        id,
        allowed: () => !_closed,
      );
    }
  }

  @override
  Future<void> dismissForm({
    required InteractionRequest request,
    required CommandId id,
  }) async {
    if (canReplyForm(request)) {
      await _slot.reply(
        session,
        request,
        ApprovalResponse('deny'),
        id,
        allowed: () => !_closed,
      );
    }
  }

  @override
  SessionUnrestrictedControl get unrestrictedControl =>
      SessionUnrestrictedControl.autoApprove;
  @override
  bool get supportsUnrestricted => false;
  @override
  SessionUnrestrictedState get unrestrictedState =>
      const SessionUnrestrictedState(
        phase: SessionUnrestrictedPhase.unavailable,
      );
  @override
  bool get canEnableUnrestricted => false;
  @override
  bool get canDisableUnrestricted => false;
  @override
  bool get canRefreshUnrestricted => false;
  @override
  Future<void> enableUnrestricted({required CommandId id}) async {}
  @override
  Future<void> disableUnrestricted({required CommandId id}) async {}
  @override
  Future<void> refreshUnrestricted() async {}

  @override
  bool get supportsSelection => _mutable;
  @override
  SessionSelectionState get selectionState => _mutable
      ? _slot.selectionState(session)
      : const SessionSelectionState(agentsSupported: false);
  @override
  bool get canChangeSelection => _mutable && _slot.canChangeSelection(session);

  @override
  Future<void> selectModel({
    required String modelId,
    required String providerId,
    String? variant,
    required CommandId id,
  }) async {
    if (!canChangeSelection || providerId != claudeProvider) return;
    final model = selectionState.models
        .where((model) => model.id == modelId)
        .firstOrNull;
    if (model == null ||
        (variant != null && !model.variants.contains(variant))) {
      return;
    }
    await _slot.changeSelection(session, () async {
      final receipt = await _slot.sessions.setModel(session, modelId, id);
      if (receipt.state.known != ReceiptState.accepted) return receipt;
      return _slot.sessions.setEffort(session, variant, id);
    }, picked: (model: modelId, effort: variant));
  }

  @override
  Future<void> selectAgent({
    required String agentId,
    required CommandId id,
  }) async {
    if (!canChangeSelection) return;
    final state = selectionState;
    if (state.modes.any((entry) => entry.id == agentId)) {
      await _slot.changeSelection(
        session,
        () => _slot.sessions.setPermissionMode(session, agentId, id),
      );
    } else if (state.agents.any((entry) => entry.id == agentId)) {
      await _slot.changeSelection(
        session,
        () => _slot.sessions.setAgent(session, agentId, id),
      );
    }
  }

  @override
  Future<void> refreshSelection() async {
    if (_mutable) await _slot.refreshSelection(session);
  }

  @override
  SessionOlderHistoryState get olderHistory =>
      _closed ? const SessionOlderHistoryState() : _slot.older(session);
  @override
  bool get canLoadOlderHistory =>
      !_closed && _slot.sessions.canLoadOlder(session);
  @override
  Future<void> loadOlderHistory() async {
    if (canLoadOlderHistory) await _slot.loadOlder(session);
  }

  @override
  String? nativeMessageOf(ItemId id) =>
      _slot.sessions.store.peek(session)?.item(id) is UserInput
      ? id.value
      : null;

  bool _inProject(String root) {
    if (_closed) return false;
    final view = _slot.view(session);
    if (view.phase == SessionLivePhase.closed ||
        view.phase == SessionLivePhase.evicted) {
      return false;
    }
    final project =
        _slot.directoryOf(session) ??
        view.state?.info?.project?.canonicalDirectory;
    return project == null || project == root;
  }

  (String, ClaudeProjectFiles)? _files;
  _MentionProjectFiles? _mentionFiles;
  (String, SessionTerminalPort)? _terminal;
  String? _lastRoot;

  ClaudeProjectFiles? _filesFor(String root) {
    if (_closed || !_inProject(root)) return null;
    final known = _files;
    if (known != null && known.$1 == root) return known.$2;
    final files = _slot.projectFilesFor(root, () => _inProject(root));
    _files = (root, files);
    return files;
  }

  late final _mentions = ClaudeFileMentions(
    (directory) => _closed ? null : _filesFor(directory),
  );
  late final _catalog = ClaudeComposerCatalog(
    () => _slot.catalogFor(session),
    mentions: _mentions,
    mentionFilesAvailable: () => !_closed,
  );
  @override
  SessionComposerCatalog? get composerCatalog => _closed ? null : _catalog;

  @override
  ProjectFiles? projectFiles(String root) {
    final files = _filesFor(root);
    if (files != null) _lastRoot = root;
    return files;
  }

  @override
  ProjectFiles? mentionFiles(String root) {
    final files = _filesFor(root);
    if (files == null) return null;
    final known = _mentionFiles;
    if (known != null && identical(known.inner, files)) return known;
    return _mentionFiles = _MentionProjectFiles(files);
  }

  @override
  Map<String, Capability> get fileCapabilities {
    if (_closed) return const {};
    final root = _slot.directoryOf(session) ?? _lastRoot;
    if (root == null) return const {};
    return _filesFor(root)?.fileCapabilities ?? const {};
  }

  @override
  ProjectFileWriter? projectFileWriter(String root) {
    if (_closed || !_inProject(root)) return null;
    final files = _filesFor(root);
    if (files == null ||
        files.fileCapabilities[FileCapabilities.write]?.isAvailable != true) {
      return null;
    }
    _lastRoot = root;
    return files;
  }

  @override
  Map<String, Capability> get terminalCapabilities =>
      _closed ? const {} : ClaudeTerminals.capabilities(available: true);

  @override
  SessionTerminalPort? terminalFor(String root) {
    if (_closed || !_inProject(root)) return null;
    final known = _terminal;
    if (known != null && known.$1 == root) return known.$2;
    final port = _slot.terminals.port(root, () => _inProject(root));
    _terminal = (root, port);
    return port;
  }

  /// The pictures its tools return (#695).
  @override
  Map<String, Capability> get mediaCapabilities =>
      _closed ? const {} : {MediaCapabilities.output: claudeNativeCapability};

  /// No notice of it names a file.
  @override
  OutputMediaFile? outputMediaFile(AttachmentRef ref) => null;

  @override
  ClaudeAttachments? get attachments {
    if (_closed || _slot.attachments.attachments == null) return null;
    return _slot.attachments;
  }

  @override
  bool get supportsStageUpload =>
      !_closed && _slot.attachments.supportsStageUpload;

  @override
  bool get supportsMediaRead => !_closed && _slot.attachments.supportsMediaRead;

  @override
  Map<String, Capability> get planCapabilities => _closed
      ? const {}
      : {for (final key in PlanCapabilities.keys) key: claudeNativeCapability};

  late final _turn = ClaudeTurnPort(_slot, session, () => _mutable);
  @override
  SessionTurnActionPort? get turnActions => _mutable ? _turn : null;

  late final _goalPort = ClaudeGoalPort(_slot, session, () => !_closed);
  @override
  SessionGoalPort? get goals => _closed ? null : _goalPort;

  late final _workStop = ClaudeWorkStopPort(
    _slot,
    session,
    () => _mutable && _slot.isLive(session),
  );
  late final _workOutput = ClaudeWorkOutputPort(
    _slot,
    session,
    () => !_closed && current.phase == SessionLivePhase.live,
    () => workStop,
  );

  @override
  SessionShellPort? get workOutput => _closed ? null : _workOutput;

  @override
  SessionWorkStopPort? get workStop =>
      _mutable && _slot.isLive(session) ? _workStop : null;

  late final Map<String, Capability> _usageCapabilities = {
    for (final key in const [
      UsageCapabilities.tokens,
      UsageCapabilities.cost,
      UsageCapabilities.context,
    ])
      key: claudeNativeCapability,
  };

  @override
  Map<String, Capability> get usageCapabilities =>
      _closed ? const {} : _usageCapabilities;

  /// Also of a conversation held elsewhere: its copy leaves it alone. A
  /// sub-agent's cannot be resumed.
  @override
  SessionSideQuestionPort? get sideQuestions =>
      _closed || !isClaudeUuid(session.nativeId)
      ? null
      : ClaudeSideQuestionPort(
          _slot,
          session,
          () => !_closed && current.phase == SessionLivePhase.live,
        );

  @override
  SessionCommandPort? get commands =>
      _mutable &&
          _catalog.composerCapabilities().containsKey(
            ComposerCapabilities.commands,
          )
      ? this
      : null;

  @override
  bool get canRun => _mutable && _slot.canSend(session);

  @override
  Future<SessionCommandOutcome> run({
    required String name,
    String arguments = '',
    Delivery? delivery,
    List<MentionRef> mentions = const [],
  }) async {
    if (!canRun) return SessionCommandOutcome.unavailable;
    final catalog = _slot.catalogFor(session);
    if (catalog?.commands.any((command) => command.name == name) != true) {
      return SessionCommandOutcome.notFound;
    }
    try {
      final receipt = await _slot.sessions.send(
        session,
        mintCommandId(),
        text: arguments.isEmpty ? '/$name' : '/$name $arguments',
      );
      return switch (receipt.state.known) {
        ReceiptState.accepted => SessionCommandOutcome.accepted,
        ReceiptState.rejected => SessionCommandOutcome.rejected,
        ReceiptState.unavailable => SessionCommandOutcome.unavailable,
        _ => SessionCommandOutcome.uncertain,
      };
    } on Object {
      return SessionCommandOutcome.unavailable;
    }
  }

  @override
  void close() {
    if (_closed) return;
    detach();
    _slot.release(this);
  }
}

/// The live composer's view of the project: mention-filtered search with
/// directory paths ending in `/`, matching the composer catalog.
final class _MentionProjectFiles implements ProjectFiles {
  _MentionProjectFiles(this.inner);

  final ClaudeProjectFiles inner;

  @override
  String get root => inner.root;

  @override
  bool get canFind => inner.canFind;

  @override
  ProjectFileRead<List<FileEntry>> list({String? path}) => path == null
      ? _MentionFindRead(inner.findMentions('', limit: 200))
      : inner.list(path: path);

  @override
  ProjectFileRead<List<FileEntry>> find(String query) =>
      _MentionFindRead(inner.findMentions(query, limit: 200));

  @override
  ProjectFileRead<ProjectFileBytes> read(
    String path, {
    required int maxBytes,
  }) => inner.read(path, maxBytes: maxBytes);
}

final class _MentionFindRead implements ProjectFileRead<List<FileEntry>> {
  _MentionFindRead(this._inner);

  final ProjectFileRead<List<FileEntry>> _inner;

  @override
  Future<List<FileEntry>> get result => _inner.result.then(
    (entries) => [
      for (final entry in entries)
        if (entry.kind.known == FileKind.directory &&
            !entry.ref.path.endsWith('/'))
          FileEntry(
            ref: FileRef(
              project: entry.ref.project,
              path: '${entry.ref.path}/',
            ),
            kind: entry.kind,
          )
        else
          entry,
    ],
  );

  @override
  void cancel() => _inner.cancel();
}
