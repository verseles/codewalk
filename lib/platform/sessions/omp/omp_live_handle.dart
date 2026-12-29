import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';

import '../../../shared/sessions/prompt_outbox.dart';
import '../../../shared/sessions/session_attachments.dart';
import '../../../shared/sessions/session_composer_catalog.dart';
import '../../../shared/sessions/session_live_source.dart';
import '../../../shared/sessions/session_permission_reply.dart';
import '../../../shared/sessions/session_project_files.dart';
import '../../../shared/sessions/session_selection.dart';
import '../../../shared/sessions/session_stop.dart';
import '../../../shared/sessions/session_terminal.dart';
import '../../../shared/sessions/session_unrestricted.dart';
import '../../../shared/sessions/session_usage.dart';
import '../host/host_attachments.dart';
import '../host/host_mentions.dart';
import '../host/host_project_files.dart';
import '../host/host_terminal.dart';
import 'omp_catalog_source.dart';
import 'omp_models.dart';
import 'omp_slot.dart';

/// One screen's lease on a watched OMP session (#761).
final class OmpLiveHandle
    implements
        SessionLiveHandle,
        SessionComposerCatalogSource,
        SessionUsageSource,
        SessionAttachmentSource,
        SessionProjectFilesSource,
        SessionMentionFilesSource,
        SessionProjectFileWriteSource,
        SessionTerminalSource,
        SessionAccessSource {
  OmpLiveHandle(this._slot, this.session, {required this.watching});

  final OmpSlot _slot;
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
  void prioritize() {}

  @override
  void deprioritize() {}

  bool get _mutable => !_closed && !_slot.readOnly(session);

  @override
  PromptOutbox? get outbox => _mutable && !_slot.closed ? _slot.outbox : null;

  @override
  SessionStopState get stopState =>
      _closed ? const SessionStopState() : _slot.stopState(session);
  @override
  bool get canStop => !_closed && _slot.canStop(session);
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
  }) => _closed || (owner != null && owner != session)
      ? const SessionPermissionReplyState()
      : _slot.replyState(session, id);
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
      request.kind.known == InteractionKind.form && canReply(request);

  @override
  Future<void> replyForm({
    required InteractionRequest request,
    required FormResponse response,
    required CommandId id,
  }) async {
    if (request.form != null && canReplyForm(request)) {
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
        decline: true,
      );
    }
  }

  @override
  SessionAccessNotice get accessNotice =>
      _closed ? SessionAccessNotice.none : _slot.accessNotice(session);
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
  bool get supportsSelection =>
      _mutable || (!_closed && _slot.isLoading(session));
  @override
  SessionSelectionState get selectionState => supportsSelection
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
    if (!canChangeSelection) return;
    final model = selectionState.models
        .where((m) => m.id == modelId && m.providerId == providerId)
        .firstOrNull;
    if (model == null ||
        (variant != null &&
            variant != 'off' &&
            variant != 'auto' &&
            !model.variants.contains(variant))) {
      return;
    }
    await _slot.changeSelection(
      session,
      Selection(
        modelProviderId: providerId,
        modelId: modelId,
        effort: variant,
        modelVariant: variant,
      ),
      id,
    );
  }

  @override
  Future<void> selectAgent({
    required String agentId,
    required CommandId id,
  }) async {}

  @override
  Future<void> refreshSelection() async {
    if (_mutable) await _slot.refreshSelection(session);
  }

  @override
  SessionOlderHistoryState get olderHistory =>
      _closed ? const SessionOlderHistoryState() : _slot.older(session);
  @override
  bool get canLoadOlderHistory => false;
  @override
  Future<void> loadOlderHistory() async {}

  @override
  String? nativeMessageOf(ItemId id) => null;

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

  (String, HostProjectFiles)? _files;
  HostMentionProjectFiles? _mentionFiles;
  (String, SessionTerminalPort)? _terminal;
  String? _lastRoot;

  HostProjectFiles? _filesFor(String root) {
    if (_closed || !_inProject(root)) return null;
    final known = _files;
    if (known != null && known.$1 == root) return known.$2;
    final files = _slot.projectFilesFor(root, () => _inProject(root));
    _files = (root, files);
    return files;
  }

  late final _mentions = HostFileMentions(
    (directory) => _closed ? null : _filesFor(directory),
  );
  late final _catalog = OmpComposerCatalog(
    mentions: _mentions,
    available: () => !_closed,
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
    return _mentionFiles = HostMentionProjectFiles(files);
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
  Map<String, Capability> get terminalCapabilities => _closed
      ? const {}
      : HostTerminals.capabilities(available: _slot.server.hasTerminal);

  @override
  SessionTerminalPort? terminalFor(String root) {
    if (_closed || !_slot.server.hasTerminal || !_inProject(root)) return null;
    final known = _terminal;
    if (known != null && known.$1 == root) return known.$2;
    final port = _slot.terminals.port(root, () => _inProject(root));
    _terminal = (root, port);
    return port;
  }

  @override
  HostAttachments? get attachments {
    if (_closed || _slot.attachments.attachments == null) return null;
    return _slot.attachments;
  }

  @override
  bool get supportsStageUpload =>
      !_closed && _slot.attachments.supportsStageUpload;
  @override
  bool get supportsMediaRead => !_closed && _slot.attachments.supportsMediaRead;

  late final Map<String, Capability> _usageCapabilities = {
    for (final key in const [
      UsageCapabilities.tokens,
      UsageCapabilities.cost,
      UsageCapabilities.context,
    ])
      key: ompNativeCapability,
  };

  @override
  Map<String, Capability> get usageCapabilities =>
      _closed ? const {} : _usageCapabilities;

  @override
  void close() {
    if (_closed) return;
    detach();
    _slot.release(this);
  }
}
