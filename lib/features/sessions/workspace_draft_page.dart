import 'dart:async';
import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:provider/provider.dart';

import '../../platform/sessions/workspace_draft_store.dart';
import '../../shared/l10n/l10n_context.dart';
import '../../shared/media/cue_sound.dart';
import '../../shared/sessions/dictation_mark.dart';
import '../../shared/sessions/session_actions.dart';
import '../../shared/theme/chat_appearance.dart';
import '../../shared/voice/speech_dictation.dart';
import '../../shared/widgets/app_snack_bar.dart';
import '../../shared/widgets/route_covered.dart';
import '../hosts/endpoint_health_view.dart';
import '../setup/tour.dart';
import '../voice/voice_mode_button.dart';
import '../voice/voice_mode_controller.dart';
import 'composer_attach_button.dart';
import 'composer_attachment_strip.dart';
import 'composer_completion_controller.dart';
import 'composer_drop_zone.dart';
import 'composer_input.dart';
import 'composer_large_actions.dart';
import 'composer_mention_picker.dart';
import 'composer_paste.dart';
import 'composer_quick_replies.dart';
import 'composer_send_countdown.dart';
import 'composer_text_controller.dart';
import 'composer_voice_button.dart';
import 'session_builtin_commands.dart';
import 'session_command_picker.dart';
import 'session_composer_controls.dart';
import 'session_composer_status.dart';
import 'session_tabs_controller.dart';
import 'sessions_controller.dart';
import 'sessions_page.dart' show sessionCatalogFailureText;
import 'workspace_draft_controller.dart';
import 'workspace_draft_worktree.dart';

bool canOpenWorkspaceDraft(SessionsController catalog) =>
    !catalog.hosts.loading &&
    !catalog.hosts.storageError &&
    catalog.selectedProfile != null &&
    !catalog.creating;

/// Starts locally: no create is sent by this navigation or by opening a drawer.
void openWorkspaceDraft(BuildContext context) {
  final controller = _toDraft(context);
  if (controller != null) unawaited(controller.openDraft());
}

/// The same, with [text] written in it for the user to read and send; false
/// when it was not written.
Future<bool> openWorkspaceDraftWith(BuildContext context, String text) async =>
    await _toDraft(context)?.openDraftWith(text) ?? false;

WorkspaceDraftController? _toDraft(BuildContext context) {
  final controller = context.read<WorkspaceDraftController?>();
  if (controller == null) return null;
  context.read<SessionTabsController?>()?.takeLaunchTab();
  Scaffold.maybeOf(context)?.closeDrawer();
  context.go('/sessions');
  return controller;
}

class WorkspaceDraftPage extends StatefulWidget {
  const WorkspaceDraftPage({required this.controller, super.key});
  final WorkspaceDraftController controller;
  @override
  State<WorkspaceDraftPage> createState() => _WorkspaceDraftPageState();
}

class _WorkspaceDraftPageState extends State<WorkspaceDraftPage> {
  final _voice = GlobalKey<ComposerVoiceButtonState>();
  final _directory = TextEditingController();
  final _composerFocus = FocusNode();
  late final ComposerCompletionController _completion =
      ComposerCompletionController(
        widget.controller.draft,
        onMentionsChanged: () =>
            widget.controller.setMentions(_completion.mentions),
      )..addListener(_completionChanged);
  late final _commands = SessionCommandMenu(
    widget.controller.draft,
    serverCommands: () => _completion.serverCommands,
  );

  late final _quick = ComposerQuickReplies(
    context: () => mounted ? context : null,
    host: () => widget.controller.selection,
    text: () => widget.controller.draft,
    completion: () => _completion,
    project: () => switch (widget.controller.currentKey) {
      final key? => (server: key.profileId, directory: key.canonicalDirectory),
      null => null,
    },
    server: () => widget.controller.currentKey?.profileId,
    canSend: () => _canSend(widget.controller),
    place: () => widget.controller.currentKey,
    staged: () =>
        widget.controller.attachments.items.map((item) => item.id).join(' '),
    send: (isCurrent) => _send(widget.controller, isCurrent: isCurrent),
    endDictation: () => _voice.currentState?.cancel(),
  );

  /// Runs after a dictation that ended with a send word (#669).
  late final _countdown = ComposerSendCountdown(
    onLost: () {
      if (mounted && widget.controller.draft.text == _counted) _lost();
    },
    onSend: () {
      final c = widget.controller;
      final sent = c.draft.text;
      unawaited(
        _send(
          c,
          isCurrent: () => mounted && c.draft.text == sent,
          dictated: true,
        ),
      );
    },
  );

  /// Whether [text] can go as a prompt a spoken word sends: `/` commands
  /// wait for a press on Send.
  bool _takesSpokenSend(String text) =>
      !slashLike(text) && widget.controller.canSendText(text);

  void _countDown() {
    final c = widget.controller;
    final text = _counted = c.draft.text;
    final key = c.currentKey;
    _countdown.start(
      () =>
          mounted &&
          c.draft.text == text &&
          c.currentKey == key &&
          _takesSpokenSend(text) &&
          !_quick.extras.open &&
          !routeCovered(context),
    );
  }

  void _lost() => context.read<VoiceModeController?>()?.cue(CueSound.failed);

  /// The text the last countdown was for.
  String? _counted;

  Widget _mic(
    WorkspaceDraftController c, {
    bool large = false,
    double size = composerActionSize,
  }) => ComposerVoiceButton(
    key: _voice,
    size: size,
    stopSends: large,
    onSendLost: _lost,
    text: c.draft,
    enabled: !c.sending && !c.endpointOffline,
    onListening: _listening,
    takesSend: _takesSpokenSend,
    onSendRequested: _countDown,
    onHeard: () => composerRevealCaret(_composerFocus, c.draft),
  );

  Widget _sendButton(
    BuildContext context,
    WorkspaceDraftController c,
    VoidCallback press, {
    double size = composerActionSize,
  }) => TourAnchor(
    TourTarget.send,
    child: ComposerSendButton(
      buttonKey: const ValueKey('workspace-draft-send'),
      size: size,
      tooltip: c.sending
          ? context.v2L10n.composerSending
          : context.v2L10n.composerSend,
      onPressed: _canSend(c) ? press : null,
    ),
  );

  /// The live composer's one large button (#667).
  Widget _largeActions(BuildContext context, WorkspaceDraftController c) =>
      ListenableBuilder(
        listenable: _countdown,
        builder: (context, _) => ComposerLargeActions(
          mic: context.read<SpeechDictation?>()?.supported ?? false
              ? (size) => _mic(c, large: true, size: size)
              : null,
          send: _sendButton(context, c, () {
            if (c.draft.hasDictation && _takesSpokenSend(c.draft.text)) {
              if (!composerAlwaysOpen) _composerFocus.unfocus();
              _countDown();
            } else {
              unawaited(_send(c));
            }
          }, size: composerLargeActionSize),
          stop: null,
          sending: c.sending,
          counting: _countdown.running,
          listening: _dictating,
          hasContent:
              c.draft.text.trim().isNotEmpty || c.attachments.isNotEmpty,
          onCancel: _countdown.cancel,
        ),
      );

  /// The draft the quick reply in hand, if any, was tapped in.
  WorkspaceDraftKey? _quickKey;

  void _completionChanged() {
    _commands.catalogChanged();
    if (mounted) setState(() {});
  }

  void _bindCompletion({bool notify = true}) {
    final c = widget.controller;
    _completion.bind(
      catalog: c.composerCatalog,
      directory: c.currentKey?.canonicalDirectory,
      connectedVersion: c.endpointHealth.assessment?.version,
      notify: notify,
    );
    if (c.mentions.isNotEmpty && _completion.mentions.isEmpty) {
      _completion.replaceMentions(c.mentions, notify: notify);
    }
  }

  /// A dictation is under way: the composer opens and shows its words, as
  /// the live one does (#546).
  bool _dictating = false;

  /// Guards `_send` while awaiting a lazy command catalog load (#292).
  bool _resolvingCommand = false;

  void _listening(bool listening) {
    if (listening) _countdown.cancel();
    // Told once the tree is free: a dictation can end while it builds.
    scheduleMicrotask(() {
      if (mounted && _dictating != listening) {
        setState(() => _dictating = listening);
      }
    });
  }

  /// The field row's height, which the `/` picker above it leaves free.
  double _fieldHeight = composerActionSize;

  void _fieldMeasured(double height) {
    if (mounted && height != _fieldHeight) {
      setState(() => _fieldHeight = height);
    }
  }

  bool _invalidPath = false;

  @override
  void initState() {
    super.initState();
    _composerFocus.addListener(_composerFocusChanged);
    widget.controller.draft.addListener(_countdown.recheck);
    _quick.extras.addListener(_countdown.recheck);
    _bindCompletion(notify: false);
  }

  @override
  void dispose() {
    _composerFocus.removeListener(_composerFocusChanged);
    widget.controller.draft.removeListener(_countdown.recheck);
    _quick.extras.removeListener(_countdown.recheck);
    _countdown.dispose();
    _directory.dispose();
    _composerFocus.dispose();
    _quick.dispose();
    _completion
      ..removeListener(_completionChanged)
      ..dispose();
    _commands.dispose();
    super.dispose();
  }

  void _chooseDirectory() {
    final path = _directory.text.trim();
    if (!(path.startsWith('/') || RegExp(r'^[A-Za-z]:[\\/]').hasMatch(path)) ||
        path.length > 4096 ||
        utf8.encode(path).length > 4096 ||
        path.contains(String.fromCharCode(0))) {
      setState(() => _invalidPath = true);
      return;
    }
    setState(() => _invalidPath = false);
    unawaited(widget.controller.openDraft(directory: path));
  }

  /// A local command runs whenever no send is pending.
  static bool _canSend(WorkspaceDraftController c) =>
      parseSessionBuiltinCommand(c.draft.text) != null ? !c.sending : c.canSend;

  /// Runs a local `/` command, which never becomes the first prompt (#137).
  void _run(SessionBuiltinCommand command) {
    widget.controller.draft.clear();
    unawaited(
      runSessionBuiltinCommand(
        context,
        command,
        selection: widget.controller.selection,
      ),
    );
  }

  void _pickServerCommand(CatalogEntry command) {
    _completion.insertServerCommand(command);
    _commands.close();
    _composerFocus.requestFocus();
  }

  /// Sends the first prompt, then opens the session it created. A dictation
  /// in flight ends first, so nothing it hears lands after the prompt is
  /// read.
  /// [isCurrent] withdraws a send nobody pressed Send for, up to the moment
  /// its session is created.
  Future<void> _send(
    WorkspaceDraftController c, {
    bool Function()? isCurrent,
    bool? dictated,
  }) async {
    _voice.currentState?.cancel();
    // Send pressed while it counts down is still the spoken send (#669).
    if (_countdown.running) dictated ??= true;
    _countdown.cancel();
    final sent = c.draft.text;
    final command = parseSessionBuiltinCommand(sent);
    if (command != null) return _run(command);
    if (_resolvingCommand) return;
    final key = c.currentKey;
    if (_completion.supportsCommands &&
        RegExp(r'^\s*/\S+').hasMatch(sent) &&
        !_completion.commandsLoaded) {
      _resolvingCommand = true;
      try {
        await _completion.ensureCommandsLoaded(retryOnFailure: true);
      } finally {
        _resolvingCommand = false;
      }
      if (!mounted ||
          c.draft.text != sent ||
          !(isCurrent?.call() ?? true) ||
          c.currentKey != key) {
        return;
      }
    }
    if (_completion.isAmbiguousSlashCommand(sent)) {
      showAppSnackBar(
        ScaffoldMessenger.maybeOf(context),
        context.v2L10n.composerCommandCatalogFailed,
      );
      return;
    }
    final serverCmd = _completion.parseServerCommand(sent);
    if (serverCmd != null) {
      if (c.attachments.isNotEmpty) {
        showAppSnackBar(
          ScaffoldMessenger.maybeOf(context),
          context.v2L10n.composerCommandRejected,
        );
        return;
      }
      return _sendPrompt(
        c,
        isCurrent: isCurrent,
        mentions: _completion.mentions,
        serverCommand: (
          name: serverCmd.name,
          arguments: serverCmd.arguments,
          argumentsOffset: serverCmd.argumentsOffset,
        ),
      );
    }
    return _sendPrompt(
      c,
      isCurrent: isCurrent,
      dictated: dictated,
      mentions: _completion.mentions,
    );
  }

  Future<void> _sendPrompt(
    WorkspaceDraftController c, {
    bool Function()? isCurrent,
    bool? dictated,
    List<MentionRef>? mentions,
    ({String name, String arguments, int argumentsOffset})? serverCommand,
  }) => c.sendFirstPrompt(
    isCurrent: isCurrent,
    dictated: dictated,
    mentions: mentions,
    serverCommand: serverCommand,
    onBound: (ref, _, _) {
      if (mounted) {
        context.go(
          Uri(pathSegments: ['', 's', ref.host.value, ref.nativeId]).toString(),
        );
      }
    },
  );

  /// The greeting steps aside while the field has the focus, so it follows the
  /// focus.
  void _composerFocusChanged() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final catalog = context.watch<SessionsController?>();
    final l10n = context.v2L10n;
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final c = widget.controller;
        _bindCompletion(notify: false);
        if (_quickKey != c.currentKey) {
          _quickKey = c.currentKey;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _quick.reset();
          });
        }
        if (!c.loading &&
            !c.sending &&
            !c.needsDirectory &&
            c.takeFocusRequest()) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _composerFocus.requestFocus();
          });
        }
        final uncertain =
            (c.status == WorkspaceDraftStatus.creating && !c.sending) ||
            const {
              WorkspaceDraftStatus.uncertain,
              WorkspaceDraftStatus.confirming,
              WorkspaceDraftStatus.bound,
            }.contains(c.status);
        final failed = c.status == WorkspaceDraftStatus.failed;
        // The one answer to whether files go in: for +, a drop and a paste.
        final attaches = !c.sending && !c.endpointOffline;
        final notice = uncertain
            ? c.status == WorkspaceDraftStatus.bound ||
                      (c.status == WorkspaceDraftStatus.creating &&
                          c.entry?.createdSession != null)
                  ? l10n.composerNotConfirmed
                  : l10n.workspaceDraftUncertain
            : switch (c.notice) {
                WorkspaceDraftNotice.fenceFailed => l10n.composerNoticeNotSaved,
                // Another tab sent this very text, or is sending it.
                WorkspaceDraftNotice.uncertain => l10n.workspaceDraftUncertain,
                WorkspaceDraftNotice.rejected => l10n.sessionsActionFailed,
                WorkspaceDraftNotice.unavailable =>
                  l10n.composerNoticeUnavailable,
                WorkspaceDraftNotice.unreadable =>
                  l10n.composerNoticeUnreadable,
                _ => null,
              };
        final unavailable = switch (catalog?.createReason) {
          null || SessionActionReason.none => null,
          SessionActionReason.versionUnverified =>
            l10n.sessionsActionUnavailableVersion,
          SessionActionReason.unsupportedPlatform =>
            l10n.sessionsActionUnavailablePlatform,
          SessionActionReason.authenticationRequired =>
            l10n.sessionsActionUnavailableAuth,
          SessionActionReason.unavailable =>
            l10n.sessionsActionUnavailableServer,
          // A failed read says what failed; only a list that is catching up
          // promises the sync (#532).
          SessionActionReason.listNotCurrent => switch (catalog?.failure) {
            final failure? => sessionCatalogFailureText(l10n, failure),
            null => l10n.sessionsActionUnavailableList,
          },
          SessionActionReason.commandInFlight =>
            l10n.sessionsActionUnavailableBusy,
          SessionActionReason.noIdleMarker =>
            l10n.sessionsActionUnavailableMarker,
        };
        return LayoutBuilder(
          builder: (context, box) {
            // The field scrolls into view with the keyboard open; the `/`
            // picker keeps above it in what is left: less the field's 20 dp
            // scroll margin, the page's 16 and the picker's own 4.
            final pickerRoom =
                box.maxHeight -
                MediaQuery.paddingOf(context).bottom -
                _fieldHeight -
                40;
            return SingleChildScrollView(
              key: const ValueKey('workspace-draft'),
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: box.maxHeight),
                child: SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              l10n.chatNewChat,
                              style: Theme.of(context).textTheme.titleLarge,
                            ),
                            const SizedBox(height: 12),
                            if (c.needsDirectory) ...[
                              TourAnchor(
                                TourTarget.folder,
                                child: TextField(
                                  key: const ValueKey(
                                    'workspace-draft-directory',
                                  ),
                                  controller: _directory,
                                  textDirection: TextDirection.ltr,
                                  decoration: InputDecoration(
                                    labelText: l10n.sessionsCreateProject,
                                    hintText: l10n.sessionsCreateDirectoryHint,
                                    errorText: _invalidPath
                                        ? l10n.sessionsCreateDirectoryAbsolute
                                        : null,
                                  ),
                                  onSubmitted: (_) => _chooseDirectory(),
                                ),
                              ),
                              Align(
                                alignment: AlignmentDirectional.centerEnd,
                                child: TextButton(
                                  key: const ValueKey(
                                    'workspace-draft-project-confirm',
                                  ),
                                  onPressed: _chooseDirectory,
                                  child: Text(l10n.sessionsCreateProject),
                                ),
                              ),
                            ] else
                              Text(
                                c.currentKey!.canonicalDirectory,
                                textDirection: TextDirection.ltr,
                                overflow: TextOverflow.ellipsis,
                              ),
                            if (!c.needsDirectory && !c.loading)
                              WorkspaceDraftWorktree(controller: c),
                            if (notice != null)
                              Padding(
                                padding: const EdgeInsets.only(top: 12),
                                child: Text(
                                  notice,
                                  key: const ValueKey('workspace-draft-notice'),
                                ),
                              ),
                            if (uncertain || failed)
                              Align(
                                alignment: AlignmentDirectional.centerStart,
                                child: TextButton(
                                  key: const ValueKey('workspace-draft-reset'),
                                  onPressed: c.sending
                                      ? null
                                      : c.discardAttempt,
                                  child: Text(l10n.workspaceDraftReset),
                                ),
                              ),
                            if (c.loading) Text(l10n.sessionsLoading),
                            if (c.endpointOffline &&
                                c.health != null &&
                                catalog?.selectedProfile != null)
                              EndpointHealthRecovery(
                                profile: catalog!.selectedProfile!,
                                health: c.health!,
                              ),
                            if (!c.needsDirectory &&
                                !c.loading &&
                                unavailable != null &&
                                !c.sending)
                              Text(unavailable),
                          ],
                        ),
                        // The v1 greeting of an empty conversation, in the space
                        // above the field: a draft has no items yet. It steps
                        // aside while the field has the focus, so the keyboard
                        // leaves the field whole.
                        Visibility(
                          visible: !_composerFocus.hasFocus,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 24),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Symbols.waving_hand,
                                  size: 64,
                                  color: Theme.of(context).colorScheme.primary,
                                ),
                                const SizedBox(height: 16),
                                Text(
                                  l10n.chatHelloAssistant,
                                  textAlign: TextAlign.center,
                                  style: Theme.of(
                                    context,
                                  ).textTheme.titleMedium,
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  l10n.chatWelcomeSubmessage,
                                  textAlign: TextAlign.center,
                                  style: Theme.of(context).textTheme.bodyMedium
                                      ?.copyWith(
                                        color: Theme.of(
                                          context,
                                        ).colorScheme.onSurfaceVariant,
                                      ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.only(top: 24),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              // Told with the first prompt (#667); a phone's
                              // keyboard needs its place.
                              if (composerAlwaysOpen ||
                                  !_composerFocus.hasFocus)
                                for (final child in [
                                  if (context
                                          .watch<VoiceModeController?>()
                                          ?.notice !=
                                      null)
                                    const Padding(
                                      padding: EdgeInsets.only(bottom: 8),
                                      child: VoiceModeBalloon(),
                                    ),
                                  const VoiceModeButton(),
                                ])
                                  Align(
                                    alignment: AlignmentDirectional.centerEnd,
                                    child: child,
                                  ),
                              // The live composer's status slot, so the
                              // composer sits where it will after the first
                              // send.
                              const SizedBox(
                                height: SessionComposerStatus.height,
                              ),
                              MetaData(
                                metaData: ComposerDropZone.closed,
                                child: SessionCommandPicker(
                                  menu: _commands,
                                  onRun: _run,
                                  onPickServerCommand: _pickServerCommand,
                                  maxHeight: pickerRoom,
                                ),
                              ),
                              MetaData(
                                metaData: ComposerDropZone.closed,
                                child: ComposerMentionPicker(
                                  completion: _completion,
                                  maxHeight: pickerRoom,
                                ),
                              ),
                              ComposerSendCountdownBar(countdown: _countdown),
                              SessionFieldHeightReporter(
                                onHeight: _fieldMeasured,
                                child: TourAnchor(
                                  TourTarget.message,
                                  child: ComposerFrame(
                                    attachTooltip: l10n.composerAttach,
                                    anchor: (bubble) => ComposerDropZone(
                                      attachments: c.attachments,
                                      accepts: attaches,
                                      child: _quick.anchor(
                                        bubble,
                                        attachments: c.attachments,
                                        fieldFocus: _composerFocus,
                                      ),
                                    ),
                                    attach: ComposerAttachButton(
                                      extras: _quick.extras,
                                      attachments: c.attachments,
                                      enabled: attaches,
                                    ),
                                    attachmentsStrip: ComposerAttachmentStrip(
                                      attachments: c.attachments,
                                      enabled: !c.sending,
                                    ),
                                    voiceTooltip: l10n.composerVoiceUnavailable,
                                    voice: _mic(c),
                                    largeActions:
                                        context
                                                .watch<VoiceModeController?>()
                                                ?.largeMic ??
                                            false
                                        ? _largeActions(context, c)
                                        : null,
                                    listening: _dictating,
                                    hasText: c.draft.text.isNotEmpty,
                                    chipBuilder: (_, open) => SessionModelChip(
                                      live: c.selection,
                                      active: open,
                                    ),
                                    field: (context, open) => Focus(
                                      // A physical Enter sends; Shift+Enter
                                      // breaks the line (#174).
                                      onKeyEvent: (_, event) {
                                        if (_quick.extras.handleKey(event) ==
                                            KeyEventResult.handled) {
                                          return KeyEventResult.handled;
                                        }
                                        if (_commands.handleKey(
                                              event,
                                              l10n,
                                              _run,
                                              onServerCommand:
                                                  _pickServerCommand,
                                              shown:
                                                  sessionCommandPickerHeight(
                                                    context,
                                                    pickerRoom,
                                                  ) >
                                                  0,
                                            ) ==
                                            KeyEventResult.handled) {
                                          return KeyEventResult.handled;
                                        }
                                        if (_completion.handleMentionKey(
                                              event,
                                              shown:
                                                  sessionCommandPickerHeight(
                                                    context,
                                                    pickerRoom,
                                                  ) >
                                                  0,
                                            ) ==
                                            KeyEventResult.handled) {
                                          return KeyEventResult.handled;
                                        }
                                        if (!isComposerSendKey(
                                          event,
                                          c.draft.value,
                                        )) {
                                          return KeyEventResult.ignored;
                                        }
                                        if (_canSend(c)) _send(c);
                                        return KeyEventResult.handled;
                                      },
                                      child: ConversationTextScale(
                                        child: ComposerMentionPaint(
                                          controller: c.draft,
                                          child: ComposerPaste(
                                            attachments: c.attachments,
                                            accepts: attaches,
                                            focusNode: _composerFocus,
                                            builder: (context, menu, inserts) => TextField(
                                              key: const ValueKey(
                                                'workspace-draft-text',
                                              ),
                                              controller: c.draft,
                                              focusNode: _composerFocus,
                                              enabled: !c.sending,
                                              readOnly: c.endpointOffline,
                                              minLines: 1,
                                              // A closed phone composer stays
                                              // one line; dictated words show up
                                              // to three lines as they come, the
                                              // field keeping its focus limit
                                              // where it has the focus (#546).
                                              maxLines: !open
                                                  ? 1
                                                  : _dictating &&
                                                        !_composerFocus.hasFocus
                                                  ? 3
                                                  : 6,
                                              keyboardType:
                                                  TextInputType.multiline,
                                              textCapitalization:
                                                  TextCapitalization.sentences,
                                              autocorrect: composerSuggests(
                                                context,
                                              ),
                                              enableSuggestions:
                                                  composerSuggests(context),
                                              spellCheckConfiguration:
                                                  composerSpellCheckConfiguration(
                                                    context,
                                                    field: c.draft,
                                                  ),
                                              decoration: composerDecoration(
                                                context,
                                                open
                                                    ? l10n.composerHintCommands
                                                    : l10n.composerHint,
                                              ),
                                              contextMenuBuilder: menu,
                                              contentInsertionConfiguration:
                                                  inserts,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                    action: _sendButton(
                                      context,
                                      c,
                                      () => _send(c),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }
}
