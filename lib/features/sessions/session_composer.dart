import 'dart:async';
import 'dart:math';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/foundation.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:provider/provider.dart';

import '../../app/app_preferences_controller.dart';
import '../../platform/sessions/attachment_staging_store.dart';
import '../../platform/sessions/goal_seen_store.dart';
import '../../shared/l10n/generated/v2_localizations.dart';
import '../../shared/l10n/l10n_context.dart';
import '../../shared/media/cue_sound.dart';
import '../../shared/rendering/dictation_icon.dart';
import '../../shared/sessions/composer_mentions.dart';
import '../../shared/sessions/dictation_mark.dart';
import '../../shared/sessions/prompt_outbox.dart';
import '../../shared/sessions/session_live_source.dart';
import '../../shared/theme/chat_appearance.dart';
import '../../shared/voice/speech_dictation.dart';
import '../../shared/widgets/app_indeterminate_progress.dart';
import '../../shared/widgets/app_snack_bar.dart';
import '../../shared/widgets/route_covered.dart';
import '../hosts/endpoint_health_view.dart';
import '../voice/read_aloud_actions.dart';
import '../voice/voice_mode_controller.dart';
import 'composer_attach_button.dart';
import 'composer_attachment_strip.dart';
import 'composer_completion_controller.dart';
import 'composer_drop_zone.dart';
import 'composer_goal.dart';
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
import 'session_composer_controller.dart';
import 'session_composer_controls.dart';
import 'session_composer_status.dart';
import 'session_input_history.dart';
import 'session_move.dart';
import 'session_shell_mode.dart';
import 'session_stop_button.dart';

/// When [event] happened, on one clock for all key events. Flutter 3.50's
/// Android embedder sends `KeyEvent.getEventTime()` (milliseconds) where
/// dart:ui reads microseconds, so a native Android time is scaled back.
@visibleForTesting
Duration composerKeyTime(KeyEvent event) =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.android
    ? event.timeStamp * Duration.microsecondsPerMillisecond
    : event.timeStamp;

/// The live screen's composer: this device's sends that still need the user
/// (prompts the harness holds wait in the timeline, #502) and the text
/// field, whose Send button, held, chooses steer or queue (#470). It edits
/// the
/// session's draft, so typing never rebuilds the timeline, and a reopened
/// lease or a tab shown again keeps the text.
class SessionComposer extends StatefulWidget {
  const SessionComposer({
    super.key,
    required this.controller,
    required this.text,
    required this.maxHeight,
    this.focusNode,
    this.voiceKey,
    this.onlyGoal = false,
  });
  final SessionComposerController controller;

  /// Owned by the session's live controller, so a draft outlives a reopened
  /// lease and the page. It must be that session's draft
  /// (`SessionLiveController.draft`): a taken-back message returns there.
  final TextEditingController text;

  /// The most the composer may take of the page body, which already
  /// excludes the keyboard; past it the composer scrolls.
  final double maxHeight;

  /// The field's focus, so the page's shortcuts can focus it.
  final FocusNode? focusNode;

  /// The mic's key, so the page can start a dictation (#621).
  final GlobalKey<ComposerVoiceButtonState>? voiceKey;

  /// A conversation without a prompt outbox can still expose its goal.
  final bool onlyGoal;
  @override
  State<SessionComposer> createState() => _SessionComposerState();
}

class _SessionComposerState extends State<SessionComposer> {
  final _ownVoice = GlobalKey<ComposerVoiceButtonState>();
  GlobalKey<ComposerVoiceButtonState> get _voice =>
      widget.voiceKey ?? _ownVoice;
  TextEditingController get _text => widget.text;
  Duration? _escapeAt;
  late ComposerCompletionController _completion;
  late SessionCommandMenu _commands;
  late SessionComposerShellMode _shellMode;

  late final _quick = ComposerQuickReplies(
    context: () => mounted ? context : null,
    host: () => widget.controller.live,
    text: () => _text,
    completion: () => _completion,
    project: () => switch (widget.controller.live.projectDirectory) {
      final directory? => (
        server: widget.controller.live.profile.id,
        directory: directory,
      ),
      null => null,
    },
    server: () => widget.controller.live.profile.id,
    canSend: () => _canSend,
    send: (isCurrent) => _send(isCurrent: isCurrent),
    endDictation: () => _voice.currentState?.cancel(),
    insertOnly: () => _shellMode.active,
    writing: (change) => _shellMode.writing(change),
    place: () => widget.controller.live,
    staged: () => widget.controller.live.attachments.items
        .map((item) => item.id)
        .join(' '),
    interrupted: () {
      final live = widget.controller.live;
      return live.phase != SessionLivePhase.live || (live.view?.stale ?? true);
    },
    prompts: () {
      final live = widget.controller.live;
      return live.draftSettled
          ? earlierPrompts(live.state?.timeline ?? const [])
          : const [];
    },
    promptsLeftOut: () => widget.controller.live.state?.hasMoreHistory ?? false,
    leaveRecall: () => widget.controller.live.recall.leave(),
  );

  late final _goal = ComposerGoal(
    live: () => widget.controller.live,
    seen: () => mounted ? context.read<GoalSeenStore?>() : null,
  );

  /// Runs after a dictation that ended with a send word (#669).
  late final _countdown = ComposerSendCountdown(
    // A driver does not look at the field: a send that will not go is heard.
    onLost: () {
      if (mounted && _text.text == _counted) {
        widget.controller.live.voiceMode?.cue(CueSound.failed);
      }
    },
    onSend: () {
      final sent = _text.text;
      unawaited(
        _send(isCurrent: () => mounted && _text.text == sent, dictated: true),
      );
    },
  );

  /// The text the last countdown was for.
  String? _counted;

  /// Whether [text] can go as a prompt a spoken word sends: the shell and
  /// `/` commands wait for a press on Send.
  bool _takesSpokenSend(String text) =>
      !_shellMode.active &&
      !slashLike(text) &&
      widget.controller.canSend &&
      !_preparing &&
      (text.trim().isNotEmpty || widget.controller.live.attachments.isNotEmpty);

  /// The mode's reading waits while the mic listens or a spoken send counts
  /// down (#667); told late when it ends, since that can happen in a build.
  bool _listening = false;

  void _hearing(bool listening) {
    _listening = listening;
    if (listening) {
      widget.controller.live.micBusy.value = true;
    } else {
      _hushed();
    }
  }

  void _hushed() {
    final live = widget.controller.live;
    scheduleMicrotask(() {
      if (live.disposed) return;
      live.micBusy.value =
          mounted &&
          identical(live, widget.controller.live) &&
          (_listening || _countdown.running);
    });
  }

  void _countDown() {
    final text = _text.text;
    _counted = text;
    _countdown.start(
      () =>
          mounted &&
          _text.text == text &&
          _takesSpokenSend(text) &&
          !_quick.extras.open &&
          !routeCovered(context),
    );
  }

  /// The field's focus: the page's, or the composer's own.
  FocusNode? _ownFocus;
  FocusNode get _focus => widget.focusNode ?? (_ownFocus ??= FocusNode());
  final _sendAnchor = GlobalKey();

  /// The field row's height, which the `/` picker above it leaves free.
  double _fieldHeight = composerActionSize;

  /// The room the composer leaves above its field, less the picker's 4 dp
  /// gap: the scroll above keeps the field, so a taller list is clipped.
  double get _pickerRoom => widget.maxHeight - _fieldHeight - 4;

  void _fieldMeasured(double height) {
    if (mounted && height != _fieldHeight) {
      setState(() => _fieldHeight = height);
    }
  }

  /// Up and Down recall the session's prompts on a desktop keyboard, as in
  /// v1; a phone has no recall gesture.
  static bool get _desktop =>
      kIsWeb ||
      const {
        TargetPlatform.linux,
        TargetPlatform.macOS,
        TargetPlatform.windows,
      }.contains(defaultTargetPlatform);

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (_quick.extras.handleKey(event) == KeyEventResult.handled) {
      return KeyEventResult.handled;
    }
    if (_shellMode.handleKey(event, _text.value) == KeyEventResult.handled) {
      return KeyEventResult.handled;
    }
    final picking =
        !_shellMode.active &&
        sessionCommandPickerHeight(context, _pickerRoom) > 0;
    if (!_shellMode.active &&
        _commands.handleKey(
              event,
              context.v2L10n,
              _pick,
              onServerCommand: _pickServerCommand,
              shown: picking,
            ) ==
            KeyEventResult.handled) {
      return KeyEventResult.handled;
    }
    if (!_shellMode.active &&
        _completion.handleMentionKey(event, shown: picking) ==
            KeyEventResult.handled) {
      return KeyEventResult.handled;
    }
    if (isComposerSendKey(event, _text.value)) {
      // The key never breaks the line; with nothing to send it does nothing,
      // and the field keeps its focus either way (#174).
      if (_canSend) unawaited(_send());
      return KeyEventResult.handled;
    }
    final keyboard = HardwareKeyboard.instance;
    if (event is! KeyUpEvent &&
        (event.logicalKey == LogicalKeyboardKey.arrowUp ||
            event.logicalKey == LogicalKeyboardKey.arrowDown)) {
      return _arrow(up: event.logicalKey == LogicalKeyboardKey.arrowUp);
    }
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.escape ||
        keyboard.isControlPressed ||
        keyboard.isAltPressed ||
        keyboard.isMetaPressed ||
        keyboard.isShiftPressed ||
        !_text.value.composing.isCollapsed ||
        widget.controller.sending ||
        !widget.controller.live.canStop ||
        // An open search takes Escape first, so it never stops a turn (#462).
        widget.controller.live.search.open) {
      return KeyEventResult.ignored;
    }
    // Measure the presses, not how long the UI took to process them.
    final now = composerKeyTime(event);
    final previous = _escapeAt;
    _escapeAt = now;
    if (previous != null &&
        now >= previous &&
        now - previous <= const Duration(milliseconds: 500)) {
      _escapeAt = null;
      ScaffoldMessenger.maybeOf(context)?.hideCurrentSnackBar();
      widget.controller.live.stopCurrentTurn(fieldFree: _fieldFree());
    } else {
      showAppSnackBar(
        ScaffoldMessenger.maybeOf(context),
        context.v2L10n.liveStopEscapeHint,
        duration: const Duration(seconds: 1),
      );
    }
    return KeyEventResult.handled;
  }

  /// Tells whether a prompt stopped now may take this field (#682), later
  /// too: the session's draft outlives this composer.
  bool Function() _fieldFree() {
    final controller = widget.controller;
    final shell = _shellMode;
    return () =>
        controller.fieldFree &&
        !shell.active &&
        (!mounted ||
            !identical(widget.controller, controller) ||
            !_dictating &&
                !(_voice.currentState?.busy ?? false) &&
                !_quick.runner.running &&
                !_countdown.running);
  }

  KeyEventResult _arrow({required bool up}) {
    final keyboard = HardwareKeyboard.instance;
    final value = _text.value;
    if (!_desktop ||
        keyboard.isControlPressed ||
        keyboard.isAltPressed ||
        keyboard.isMetaPressed ||
        keyboard.isShiftPressed ||
        !value.composing.isCollapsed ||
        !value.selection.isCollapsed ||
        widget.controller.sending ||
        !widget.controller.live.draftSettled ||
        !_onEdgeLine(up: up)) {
      return KeyEventResult.ignored;
    }
    final recall = widget.controller.live.recall;
    final handled = up
        ? recall.up(
            value,
            () => sessionInputHistory(
              widget.controller.live.state?.timeline ?? const [],
            ),
          )
        : recall.down(value);
    return handled ? KeyEventResult.handled : KeyEventResult.ignored;
  }

  /// Whether the caret is on the field's first line (or last, going down),
  /// so the key would not move it within the text.
  bool _onEdgeLine({required bool up}) {
    final editable = FocusManager.instance.primaryFocus?.context
        ?.findAncestorStateOfType<EditableTextState>()
        ?.renderEditable;
    final selection = _text.selection;
    if (editable == null || !editable.hasSize || !selection.isValid) {
      return true;
    }
    final position = TextPosition(
      offset: selection.extentOffset.clamp(0, _text.text.length),
      affinity: selection.affinity,
    );
    final next = up
        ? editable.getTextPositionAbove(position)
        : editable.getTextPositionBelow(position);
    return editable.getLineAtOffset(position) == editable.getLineAtOffset(next);
  }

  /// The field is read-only: a text that a failed resend hands back needs it
  /// untouched until the send ends.
  bool get _held =>
      (widget.controller.holdsField && !_continuing) ||
      widget.controller.live.endpointOffline;

  void _bindCompletion({bool notify = true}) {
    final live = widget.controller.live;
    _completion.bind(
      // Without a message box nothing can be mentioned in it.
      catalog: widget.onlyGoal ? null : live.composerCatalog,
      projectFiles: live.mentionFiles,
      directory: live.state?.info?.project?.canonicalDirectory,
      shellMode: _shellMode.active,
      notify: notify,
    );
  }

  void _completionChanged() {
    _commands.catalogChanged();
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    _completion = ComposerCompletionController(_text, held: () => _held)
      ..addListener(_completionChanged);
    _commands = SessionCommandMenu(
      _text,
      serverCommands: () => _completion.serverCommands,
    );
    _shellMode = SessionComposerShellMode(
      live: widget.controller.live,
      text: _text,
    )..addListener(_textChanged);
    _bindCompletion(notify: false);
    _quick.extras.addListener(_countdown.recheck);
    _countdown.addListener(_hushed);
    _text.addListener(_textChanged);
    widget.controller.live.attachments.addListener(_textChanged);
  }

  @override
  void didUpdateWidget(covariant SessionComposer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller.live, widget.controller.live) ||
        !identical(oldWidget.text, widget.text)) {
      final live = oldWidget.controller.live;
      // Another conversation's field: told once the tree is free.
      scheduleMicrotask(() {
        if (mounted) _countdown.cancel();
        if (!live.disposed) live.micBusy.value = false;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _quick.reset();
        _goal.reset();
      });
      _completion
        ..removeListener(_completionChanged)
        ..dispose();
      _commands.dispose();
      _completion = ComposerCompletionController(_text, held: () => _held)
        ..addListener(_completionChanged);
      _commands = SessionCommandMenu(
        _text,
        serverCommands: () => _completion.serverCommands,
      );
      _shellMode
        ..removeListener(_textChanged)
        ..dispose();
      _shellMode = SessionComposerShellMode(
        live: widget.controller.live,
        text: _text,
      )..addListener(_textChanged);
      _bindCompletion(notify: false);
    }
    if (!identical(
      oldWidget.controller.live.attachments,
      widget.controller.live.attachments,
    )) {
      oldWidget.controller.live.attachments.removeListener(_textChanged);
      widget.controller.live.attachments.addListener(_textChanged);
    }
  }

  @override
  void dispose() {
    _hushed();
    _quick.extras.removeListener(_countdown.recheck);
    _quick.dispose();
    _goal.dispose();
    _countdown.dispose();
    _shellMode
      ..removeListener(_textChanged)
      ..dispose();
    _completion
      ..removeListener(_completionChanged)
      ..dispose();
    _text.removeListener(_textChanged);
    widget.controller.live.attachments.removeListener(_textChanged);
    _commands.dispose();
    _ownFocus?.dispose();
    super.dispose();
  }

  // The draft belongs to the session and outlives this widget, so a
  // finished send still updates it after an unmount.
  Future<void> _sendAgain(CommandId id) async {
    final draft = _text;
    final text = await widget.controller.sendAgain(id);
    if (text == null || draft.text.isNotEmpty) return;
    final split = splitDictated(text);
    draft.hasDictation = split.dictated;
    draft.text = split.text;
  }

  void _textChanged() {
    _countdown.recheck();
    setState(() {});
  }

  /// A local command runs whenever no send is pending; shell mode sends
  /// directly via [SessionShellRunPort]; text or staged attachments need a
  /// session that can take them.
  bool get _canSend => _shellMode.active
      ? widget.controller.canSendShell && _text.text.trim().isNotEmpty
      : parseSessionBuiltinCommand(_text.text) != null
      ? !widget.controller.sending
      : widget.controller.canSend &&
            !_preparing &&
            (_text.text.trim().isNotEmpty ||
                widget.controller.live.attachments.isNotEmpty);

  /// Files are still being prepared: a message never leaves without them.
  bool get _preparing => widget.controller.live.attachments.picking;

  void _pick(SessionBuiltinCommand command) {
    // `/btw` takes its question first; sent alone, it shows the ones asked
    // before (#617, #637).
    if (command == SessionBuiltinCommand.btw) {
      _text.value = const TextEditingValue(
        text: '/btw ',
        selection: TextSelection.collapsed(offset: 5),
      );
      _focus.requestFocus();
      return;
    }
    unawaited(_run(command));
  }

  void _pickServerCommand(CatalogEntry command) {
    _completion.insertServerCommand(command);
    _commands.close();
    _focus.requestFocus();
  }

  /// Runs a local `/` command in place of a send; the command leaves the
  /// field, as in v1 (#137).
  Future<void> _run(SessionBuiltinCommand command) {
    final arguments = sessionBuiltinArguments(_text.text);
    _text.clear();
    return runSessionBuiltinCommand(
      context,
      command,
      live: widget.controller.live,
      turnActions: widget.controller.live.turn,
      arguments: arguments,
    );
  }

  /// A double tap on the empty Send of a session the server reports idle
  /// continues it, once, through the same send as typed text (#82).
  bool get _canContinue =>
      !_shellMode.active &&
      widget.controller.canSend &&
      !_preparing &&
      _text.text.trim().isEmpty &&
      widget.controller.live.attachments.isEmpty &&
      widget.controller.live.state?.execution?.kind.known == ExecutionKind.idle;

  /// Whether a continue is being sent: the field stays editable meanwhile,
  /// since the send does not take its text.
  bool _continuing = false;

  /// A dictation is under way: the composer opens for it (#546).
  bool _dictating = false;

  /// Guards `_send` while awaiting a lazy command catalog load (#292).
  bool _resolvingCommand = false;

  Future<void> _continue() async {
    if (!_canContinue) return;
    if (!mounted) return;
    // A new prompt ends the conversation's reading (#541).
    stopReadingIn(context, widget.controller.live.session);
    setState(() => _continuing = true);
    try {
      // Text typed meanwhile is the next message, and keeps the keyboard.
      if (await widget.controller.send('continue', fromDraft: false) &&
          _text.text.isEmpty) {
        _letGo();
      }
    } finally {
      if (mounted) setState(() => _continuing = false);
    }
  }

  /// [isCurrent] withdraws a send nobody pressed Send for, up to the moment
  /// the prompt is recorded (#620).
  Future<void> _send({bool Function()? isCurrent, bool? dictated}) async {
    // A dictation in flight ends first, so nothing it hears lands after the
    // text is read.
    _voice.currentState?.cancel();
    // Send pressed while it counts down is still the spoken send (#669).
    if (_countdown.running) dictated ??= true;
    _countdown.cancel();
    // A new prompt ends the conversation's reading (#541).
    stopReadingIn(context, widget.controller.live.session);
    final draft = _text;
    final sent = draft.text;
    if (_shellMode.active) {
      if (!(isCurrent?.call() ?? true)) return;
      final accepted = await widget.controller.sendShell(sent);
      if (accepted) {
        if (draft.text == sent) {
          draft.clear();
        }
        if (draft.text.isEmpty) {
          _letGo();
        }
      }
      return;
    }
    final attachments = widget.controller.live.attachments;
    final command = parseSessionBuiltinCommand(sent);
    if (command != null) return _run(command);
    if (_resolvingCommand) return;
    final sessionRef = widget.controller.session;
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
          draft.text != sent ||
          !(isCurrent?.call() ?? true) ||
          widget.controller.session != sessionRef) {
        return;
      }
    }
    if (_completion.isAmbiguousSlashCommand(sent)) {
      widget.controller.reportCommandCatalogFailed();
      return;
    }
    if (!mounted || _preparing) return;
    final queue = context.read<AppPreferencesController?>()?.composerQueue;
    final delivery = queue == true ? Delivery.queue : Delivery.steer;
    final serverCmd = _completion.parseServerCommand(sent);
    if (serverCmd != null) {
      if (attachments.isNotEmpty) {
        widget.controller.reportCommandRejected();
        return;
      }
      final cmdMentions = rebaseMentionsForCommandArguments(
        _completion.mentions,
        argumentsOffset: serverCmd.argumentsOffset,
        arguments: serverCmd.arguments,
      );
      final accepted = await widget.controller.sendCommand(
        name: serverCmd.name,
        arguments: serverCmd.arguments,
        delivery: delivery,
        mentions: cmdMentions,
      );
      if (accepted) {
        if (draft.text == sent) {
          draft.clear();
          _completion.clearMentions();
        }
        if (draft.text.isEmpty) _letGo();
      }
      return;
    }
    final sentItems = List.of(attachments.items);
    final sentRefs = attachments.toAttachmentRefs();
    final sentMentions = List<MentionRef>.of(_completion.mentions);
    final staging = context.read<AttachmentStagingStore?>();
    final clear = await widget.controller.send(
      sent,
      attachments: sentRefs,
      mentions: sentMentions,
      delivery: delivery,
      isCurrent: isCurrent,
      dictated: dictated ?? draft.hasDictation,
    );
    // Text or attachments added while the send was pending stay untouched.
    if (clear) {
      if (draft.text == sent) {
        draft.clear();
        _completion.clearMentions();
      }
      if (sentItems.isNotEmpty) {
        await attachments.clearSent(sentItems, storeOverride: staging);
      }
      if (draft.text.isEmpty && attachments.isEmpty) {
        _letGo();
      }
    }
  }

  /// On a phone the keyboard steps aside once a message is away, so the
  /// composer folds and the reply has the room; a desktop keeps typing.
  void _letGo() {
    if (!_desktop && mounted) _focus.unfocus();
  }

  /// The mic, wherever it stands; [large] in the car and voice mode (#667).
  Widget _mic({
    required bool enabled,
    bool large = false,
    double size = composerActionSize,
  }) {
    final live = widget.controller.live;
    return ComposerVoiceButton(
      key: _voice,
      size: size,
      stopSends: large,
      onSendLost: () => live.voiceMode?.cue(CueSound.failed),
      text: _text,
      enabled: enabled,
      onHeard: () => composerRevealCaret(_focus, _text),
      takesSend: _takesSpokenSend,
      onSendRequested: _countDown,
      onListening: (listening) {
        _hearing(listening);
        if (listening) {
          _countdown.cancel();
          // The mic hears no voice but the user's (#667).
          stopReadingIn(context, live.session);
        }
        // Told once the tree is free: a dictation can end
        // while it builds, as when the server goes offline.
        scheduleMicrotask(() {
          if (mounted && _dictating != listening) {
            setState(() => _dictating = listening);
          }
        });
      },
    );
  }

  /// Send in the car and voice mode (#667): dictated words, which nobody read,
  /// can still be taken back; typed ones were seen.
  void _sendLarge() {
    if (_text.hasDictation && _takesSpokenSend(_text.text)) {
      // A phone's keyboard makes room for the countdown and its Cancel.
      _letGo();
      _countDown();
    } else {
      unawaited(_send());
    }
  }

  /// The delivery choice, opened from the Send button's own position: a hold,
  /// a right click, or the Menu key or Shift+F10 in the composer (#470).
  void _chooseSend(AppPreferencesController preferences) {
    final anchor = _sendAnchor.currentContext;
    if (anchor == null) return;
    unawaited(_chooseDelivery(anchor, preferences));
  }

  /// The default delivery menu, over the Send button: each choice says what
  /// it does, and the current one is checked.
  Future<void> _chooseDelivery(
    BuildContext anchor,
    AppPreferencesController preferences,
  ) async {
    unawaited(Feedback.forLongPress(anchor));
    final l10n = anchor.v2L10n;
    final box = anchor.findRenderObject()! as RenderBox;
    final overlay = Overlay.of(anchor).context.findRenderObject()! as RenderBox;
    final rect = box.localToGlobal(Offset.zero, ancestor: overlay) & box.size;
    final current = preferences.composerQueue ? Delivery.queue : Delivery.steer;
    PopupMenuItem<Delivery> item(
      Delivery delivery,
      String key,
      String label,
      String hint,
    ) => PopupMenuItem<Delivery>(
      key: ValueKey(key),
      value: delivery,
      child: ListTile(
        contentPadding: EdgeInsets.zero,
        leading: Icon(delivery == current ? Symbols.check : null),
        title: Text(label),
        subtitle: Text(hint),
      ),
    );
    final picked = await showMenu<Delivery>(
      context: anchor,
      position: RelativeRect.fromRect(rect, Offset.zero & overlay.size),
      items: [
        item(
          Delivery.steer,
          'live-delivery-steer',
          l10n.composerSteer,
          l10n.composerSteerHint,
        ),
        item(
          Delivery.queue,
          'live-delivery-queue',
          l10n.composerQueue,
          l10n.composerQueueHint,
        ),
      ],
    );
    if (picked == null) return;
    preferences.setComposerQueue(picked == Delivery.queue);
  }

  String? _notice(
    V2Localizations l10n,
    ComposerNotice notice,
  ) => switch (notice) {
    ComposerNotice.none => null,
    ComposerNotice.unconfirmed => l10n.composerNotConfirmed,
    ComposerNotice.notSaved => l10n.composerNoticeNotSaved,
    ComposerNotice.full => l10n.composerNoticeFull,
    ComposerNotice.unreadable => l10n.composerNoticeUnreadable,
    ComposerNotice.permissionsUnsettled =>
      l10n.composerNoticePermissionsUnsettled,
    ComposerNotice.unavailable => l10n.composerNoticeUnavailable,
    ComposerNotice.conflict => l10n.composerNoticeConflict,
    ComposerNotice.identityOccupied => l10n.composerNoticeIdentity,
    ComposerNotice.authRequired => l10n.hostsAuthRequired,
    ComposerNotice.rateLimited => l10n.sessionsRateLimited,
    ComposerNotice.sessionGone => l10n.liveEvicted,
    ComposerNotice.folderMissing => l10n.composerNoticeFolderMissing,
    ComposerNotice.rejected => l10n.composerNoticeRejected,
    ComposerNotice.cancelled => l10n.composerNoticeCancelled,
    ComposerNotice.deliveredFirst => l10n.composerNoticeDeliveredFirst,
    ComposerNotice.cancelPending => l10n.composerCancelling,
    ComposerNotice.switched => l10n.composerNoticeSwitched,
    ComposerNotice.switchNotApplied => l10n.composerNoticeSwitchNotApplied,
    ComposerNotice.changeFailed => l10n.composerNoticeChangeFailed,
    ComposerNotice.versionChanged => l10n.composerNoticeVersionChanged,
    ComposerNotice.sourceChanged => l10n.composerSourceChanged,
    ComposerNotice.sourceUnknown => l10n.composerSourceUnknown,
    ComposerNotice.attachmentTooLarge => l10n.composerAttachTooLarge,
    ComposerNotice.attachmentMissing => l10n.composerAttachReadFailed,
    ComposerNotice.unsupportedAttachment => l10n.composerAttachUnsupported,
    ComposerNotice.uploadFailed => l10n.composerAttachUploadFailed,
    ComposerNotice.uploadUnavailable => l10n.composerAttachUploadUnavailable,
    ComposerNotice.shellNotFound => l10n.composerShellNotFound,
    ComposerNotice.shellUnavailable => l10n.composerShellUnavailable,
    ComposerNotice.shellUncertain => l10n.composerShellUncertain,
    ComposerNotice.shellRejected => l10n.composerShellRejected,
    ComposerNotice.commandNotFound => l10n.composerCommandNotFound,
    ComposerNotice.commandUnavailable => l10n.composerCommandUnavailable,
    ComposerNotice.commandUncertain => l10n.composerCommandUncertain,
    ComposerNotice.commandRejected => l10n.composerCommandRejected,
    ComposerNotice.commandCatalogFailed => l10n.composerCommandCatalogFailed,
  };

  static String _preview(String text) {
    final head = text.runes.take(201).toList();
    return head.length > 200
        ? '${String.fromCharCodes(head.take(200))}…'
        : String.fromCharCodes(head);
  }

  Widget _row(BuildContext context, OutboxEntry entry) {
    final l10n = context.v2L10n;
    final c = widget.controller;
    final id = entry.commandId.value;
    final localIdle = !c.busy.contains(entry.commandId);
    final idle =
        localIdle && !c.live.stopping && entry.source == OutboxSource.current;
    final fenced = openFence(entry.fence);
    final status = switch (entry.state) {
      _ when entry.source == OutboxSource.changed => l10n.composerSourceChanged,
      _ when entry.source == OutboxSource.unknown => l10n.composerSourceUnknown,
      _ when fenced => l10n.composerCancelling,
      SubmissionKind.sending => l10n.composerSending,
      SubmissionKind.rejected => l10n.composerNotSent,
      _ => l10n.composerNotConfirmed,
    };
    final uncertain = entry.state == SubmissionKind.uncertain;
    return Padding(
      key: ValueKey('live-row-$id'),
      padding: const EdgeInsets.only(bottom: 4),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 4,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: Text.rich(
              () {
                final (:dictated, text: shown, mentions: _) = splitDictated(
                  entry.shownText,
                );
                // One that only the voice mode sent shows as it went (#667).
                final text = _preview(
                  shown.isEmpty && entry.attachments.isEmpty
                      ? entry.shownText
                      : shown,
                );
                final summary = entry.attachments.isEmpty
                    ? text
                    : text.isEmpty
                    ? l10n.attachmentCountLabel(entry.attachments.length)
                    : '$text · ${l10n.attachmentCountLabel(entry.attachments.length)}';
                return TextSpan(
                  children: [
                    if (entry.forwarded)
                      TextSpan(text: '${l10n.messageForwarded} · '),
                    if (dictated) dictationIconSpan(),
                    TextSpan(text: '$summary · $status'),
                  ],
                );
              }(),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (idle && (uncertain || fenced))
            TextButton(
              key: ValueKey('live-row-check-$id'),
              onPressed: () => c.checkAgain(entry.commandId),
              child: Text(l10n.composerCheckAgain),
            ),
          // A prompt the harness lists as waiting went: sending it again
          // would only duplicate it.
          if (idle &&
              uncertain &&
              !entry.forwarded &&
              !fenced &&
              !c.waiting(c.live.state, entry))
            TextButton(
              key: ValueKey('live-row-again-$id'),
              // Enabled only with an empty field, which gets the text back
              // if the new send does not take it.
              onPressed: c.canSend && _text.text.isEmpty
                  ? () => _sendAgain(entry.commandId)
                  : null,
              child: Text(l10n.composerSendAgain),
            ),
          if (localIdle && entry.source != OutboxSource.current)
            IconButton(
              key: ValueKey('live-row-inspect-$id'),
              tooltip: l10n.composerHint,
              icon: const Icon(Symbols.visibility),
              onPressed: () => showDialog<void>(
                context: context,
                builder: (context) => AlertDialog(
                  title: Text(l10n.composerHint),
                  content: SingleChildScrollView(
                    child: SelectableText(entry.shownText),
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: Text(l10n.commonCancel),
                    ),
                  ],
                ),
              ),
            ),
          // Forgetting an entry the harness lists as waiting would not
          // cancel it, only look like it.
          if (localIdle &&
              entry.state != SubmissionKind.sending &&
              !c.waiting(c.live.state, entry))
            TextButton(
              key: ValueKey('live-row-discard-$id'),
              onPressed: () => c.discard(entry.commandId),
              child: Text(l10n.composerDiscard),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller,
    builder: (context, _) {
      final c = widget.controller;
      _bindCompletion(notify: false);
      if (c.takePendingRestoredMentions() case final restored?) {
        _completion.mergeMentions(restored, notify: false);
      }
      final l10n = context.v2L10n;
      if (widget.onlyGoal) {
        context.watch<GoalSeenStore?>();
        return _goal.available
            ? ComposerAttachButton(
                attachments: c.live.attachments,
                onlyGoal: true,
                goal: _goal,
              )
            : const SizedBox.shrink();
      }
      final state = c.live.state;
      final chips = c.chips(state);
      final rows = c.rows(state, chips);
      final notice = _notice(l10n, c.notice);
      final canSend = _canSend;
      final waitingForLive =
          !c.canSend &&
          !c.live.endpointOffline &&
          !c.sending &&
          !c.unreadable &&
          !c.live.stopping;
      final preferences = context.watch<AppPreferencesController?>();
      final queue = preferences?.composerQueue ?? false;
      final status = liveStatus(c.live, l10n);
      // An idle session says so on Send, a check in place of the arrow, until
      // the user types or work resumes; the status bar stays quiet (owner,
      // beta.21). The button keeps its look otherwise.
      // Spaces alone are no text, as for Continue.
      final done =
          !_shellMode.active &&
          status?.kind == ComposerStatusKind.idle &&
          _text.text.trim().isEmpty &&
          c.live.attachments.isEmpty;
      final voiceEnabled =
          !(c.holdsField && !_continuing) && !c.live.endpointOffline;
      // On a phone or a small window the mic stands where the idle check
      // would be, and slides back beside Send once there is something to
      // send or work resumes (#501). Continue and the delivery choice return
      // with the check.
      final voiceTakesAction =
          done &&
          !waitingForLive &&
          !c.sending &&
          !c.live.stopping &&
          !c.live.canStop &&
          voiceEnabled &&
          composerVoiceMayTakeAction(context);
      context.watch<GoalSeenStore?>();
      final goal = _goal.available ? _goal : null;
      // The one answer to whether files go in: for +, a drop and a paste.
      final attaches =
          !(c.holdsField && !_continuing) && !c.live.endpointOffline;
      // A shell command takes no files.
      final takesFiles = attaches && !_shellMode.active;
      if (_goal.goal?.isComplete ?? false) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _goal.follow();
        });
      }
      final choose = preferences == null
          ? null
          : () => _chooseSend(preferences);
      Widget sendButton(double size, VoidCallback press) => KeyedSubtree(
        key: _sendAnchor,
        child: ComposerSendButton(
          size: size,
          buttonKey: const ValueKey('live-composer-send'),
          tooltip: done
              ? l10n.liveIdle
              : queue
              ? l10n.composerQueue
              : l10n.composerSend,
          icon: waitingForLive
              ? Symbols.hourglass_empty
              : done
              ? Symbols.check
              : queue
              ? Symbols.schedule_send
              : Symbols.arrow_upward,
          onPressed: canSend ? press : null,
          onDoubleTap: _canContinue ? _continue : null,
          onChoose: choose,
        ),
      );
      final hasContent =
          _text.text.trim().isNotEmpty || c.live.attachments.isNotEmpty;
      final largeActions =
          context.watch<VoiceModeController?>()?.largeMic ?? false
          ? ListenableBuilder(
              listenable: _countdown,
              builder: (context, _) => ComposerLargeActions(
                mic: context.read<SpeechDictation?>()?.supported ?? false
                    ? (size) =>
                          _mic(enabled: voiceEnabled, large: true, size: size)
                    : null,
                send: sendButton(composerLargeActionSize, _sendLarge),
                stop: c.live.stopping || c.live.canStop
                    ? SessionStopButton(live: c.live)
                    : null,
                sending: c.holdsField && !_continuing,
                counting: _countdown.running,
                listening: _dictating,
                hasContent: hasContent,
                onCancel: _countdown.cancel,
              ),
            )
          : null;
      return ConstrainedBox(
        constraints: BoxConstraints(maxHeight: max(0, widget.maxHeight)),
        child: SingleChildScrollView(
          reverse: true,
          child: Column(
            key: const ValueKey('live-composer'),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              ConstrainedBox(
                // Leaves room for the field with the keyboard open.
                constraints: BoxConstraints(
                  maxHeight: min(200, MediaQuery.sizeOf(context).height * 0.2),
                ),
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [for (final entry in rows) _row(context, entry)],
                  ),
                ),
              ),
              Semantics(
                liveRegion: true,
                container: true,
                child: Column(
                  key: const ValueKey('live-composer-notice'),
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (notice != null) Text(notice),
                    if (c.notice == ComposerNotice.folderMissing)
                      SessionMoveButton(live: c.live),
                    if (c.live.endpointOffline && c.live.health != null)
                      EndpointHealthRecovery(
                        profile: c.live.profile,
                        health: c.live.health!,
                      ),
                    SessionStopNotice(live: c.live),
                    if (c.unreadable)
                      Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: TextButton(
                          key: const ValueKey('live-composer-reload'),
                          onPressed: c.reload,
                          child: Text(l10n.composerCheckAgain),
                        ),
                      ),
                  ],
                ),
              ),
              SessionComposerStatus(
                activity: status,
                retryAt: liveRetryAt(c.live),
                now: c.live.clock,
              ),
              if (_shellMode.active)
                SessionComposerShellBadge(
                  onExit: _shellMode.exit,
                  hasStagedAttachments: c.live.attachments.isNotEmpty,
                )
              else ...[
                MetaData(
                  metaData: ComposerDropZone.closed,
                  child: SessionCommandPicker(
                    menu: _commands,
                    onRun: _pick,
                    onPickServerCommand: _pickServerCommand,
                    maxHeight: _pickerRoom,
                  ),
                ),
                MetaData(
                  metaData: ComposerDropZone.closed,
                  child: ComposerMentionPicker(
                    completion: _completion,
                    maxHeight: _pickerRoom,
                  ),
                ),
              ],
              ComposerSendCountdownBar(countdown: _countdown),
              SessionFieldHeightReporter(
                onHeight: _fieldMeasured,
                child: CallbackShortcuts(
                  bindings: {
                    if (choose != null) ...{
                      const SingleActivator(LogicalKeyboardKey.contextMenu):
                          choose,
                      const SingleActivator(
                        LogicalKeyboardKey.f10,
                        shift: true,
                      ): choose,
                    },
                  },
                  child: ComposerFrame(
                    attachTooltip: l10n.composerAttach,
                    anchor: (bubble) => ComposerDropZone(
                      attachments: c.live.attachments,
                      accepts: takesFiles,
                      child: _quick.anchor(
                        bubble,
                        attachments: c.live.attachments,
                        fieldFocus: _focus,
                        supportsAudio: c.live.supportsStageUpload,
                        goal: goal,
                        goalOnly: !attaches,
                      ),
                    ),
                    attach: ComposerAttachButton(
                      extras: _quick.extras,
                      attachments: c.live.attachments,
                      goal: goal,
                      enabled: attaches,
                      supportsAudio: c.live.supportsStageUpload,
                    ),
                    attachmentsStrip: ComposerAttachmentStrip(
                      attachments: c.live.attachments,
                      enabled: !(c.holdsField && !_continuing),
                      modelInputModalities: c.live.activeModelInputModalities,
                      supportsStageUpload: c.live.supportsStageUpload,
                    ),
                    voiceTooltip: l10n.composerVoiceUnavailable,
                    voice: _mic(enabled: voiceEnabled),
                    largeActions: largeActions,
                    voiceTakesAction: voiceTakesAction,
                    listening: _dictating,
                    hasText: _text.text.isNotEmpty,
                    chipBuilder: (_, open) =>
                        SessionModelChip(live: c.live, active: open),
                    field: (context, open) => Focus(
                      onKeyEvent: _key,
                      onFocusChange: (_) => _escapeAt = null,
                      child: ConversationTextScale(
                        child: ComposerMentionPaint(
                          controller: _text,
                          child: ComposerPaste(
                            attachments: c.live.attachments,
                            accepts: takesFiles,
                            focusNode: _focus,
                            shell: () => _shellMode.active,
                            builder: (context, menu, inserts) => TextField(
                              key: const ValueKey('live-composer-input'),
                              controller: _text,
                              focusNode: _focus,
                              readOnly: _held,
                              minLines: 1,
                              // A closed phone composer stays one line.
                              // Dictated words show up to three lines, as
                              // they come; a field with the focus keeps its
                              // own limit (#546).
                              maxLines: !open
                                  ? 1
                                  : _dictating && !_focus.hasFocus
                                  ? 3
                                  : 4,
                              keyboardType: TextInputType.multiline,
                              autocorrect: composerSuggests(context),
                              enableSuggestions: composerSuggests(context),
                              spellCheckConfiguration:
                                  composerSpellCheckConfiguration(
                                    context,
                                    field: _text,
                                  ),
                              decoration: composerDecoration(
                                context,
                                _shellMode.active
                                    ? l10n.composerShellHint
                                    : open
                                    ? l10n.composerHintCommands
                                    : l10n.composerHint,
                              ),
                              contextMenuBuilder: menu,
                              contentInsertionConfiguration: inserts,
                            ),
                          ),
                        ),
                      ),
                    ),
                    action: c.sending
                        ? SizedBox.square(
                            dimension: composerActionSize,
                            child: Center(
                              child: AppIndeterminateRing(
                                size: 18,
                                strokeWidth: 2,
                                semanticsLabel: l10n.composerSending,
                              ),
                            ),
                          )
                        : c.live.stopping ||
                              (c.live.canStop &&
                                  _text.text.trim().isEmpty &&
                                  c.live.attachments.isEmpty)
                        ? SessionStopButton(
                            live: c.live,
                            fieldFree: _fieldFree(),
                          )
                        // Holding Send, or a right click there, chooses how a
                        // prompt sent while the assistant works goes; the keys
                        // do the same from the composer (#470).
                        : sendButton(composerActionSize, _send),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}
