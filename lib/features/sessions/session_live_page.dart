import 'dart:async';
import 'dart:math';

import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:provider/provider.dart';

import '../../app/app_keyboard_shortcuts.dart';
import '../../app/app_preferences_controller.dart';
import '../../app/workspace_actions.dart';
import '../../platform/sessions/session_draft_store.dart';
import '../../shared/attention/attention.dart';
import '../../shared/l10n/generated/v2_localizations.dart';
import '../../shared/l10n/l10n_context.dart';
import '../../shared/rendering/markdown_image_loader.dart';
import '../../shared/rendering/markdown_image_scope.dart';
import '../../shared/rendering/markdown_link_opener.dart';
import '../../shared/rendering/reply_code.dart';
import '../../shared/sessions/dictation_mark.dart';
import '../../shared/sessions/session_actions.dart';
import '../../shared/sessions/session_history_source.dart';
import '../../shared/sessions/session_project_files.dart';
import '../../shared/sessions/session_stop.dart';
import '../../shared/shortcuts/shortcut_action.dart';
import '../../shared/theme/chat_appearance.dart';
import '../../shared/voice/speech_dictation.dart';
import '../../shared/widgets/app_indeterminate_progress.dart';
import '../../shared/widgets/app_snack_bar.dart';
import '../../shared/widgets/route_covered.dart';
import '../files/project_file_editor_controller.dart';
import '../files/project_file_export.dart';
import '../files/project_files_page.dart';
import '../terminal/terminal_controller.dart';
import '../terminal/terminal_fullscreen.dart';
import '../terminal/terminal_panel.dart';
import '../voice/read_aloud_actions.dart';
import '../voice/read_aloud_controller.dart';
import '../voice/voice_mode_button.dart';
import '../voice/voice_mode_controller.dart';
import 'composer_input.dart';
import 'composer_voice_button.dart';
import 'message_action_bar.dart';
import 'message_forward_dialog.dart';
import 'message_selection_bar.dart';
import 'message_selection_controller.dart';
import 'session_attachment_scope.dart';
import 'session_composer.dart';
import 'session_composer_status.dart';
import 'session_error_card.dart';
import 'session_form_card.dart';
import 'session_history_controller.dart';
import 'session_history_page.dart';
import 'session_interaction_cards.dart';
import 'session_live_controller.dart';
import 'session_live_timeline.dart';
import 'session_message_turn.dart';
import 'session_past_timeline.dart';
import 'session_permission_card.dart';
import 'session_plan_card.dart';
import 'session_quote.dart';
import 'session_search_bar.dart';
import 'session_selection_chip.dart';
import 'session_stop_button.dart';
import 'session_subagent_capsule.dart';
import 'session_switch_note.dart';
import 'session_tab_strip.dart';
import 'session_task_list.dart';
import 'session_timeline_projection.dart';
import 'session_timeline_width.dart';
import 'session_voice_mode.dart';
import 'sessions_controller.dart';
import 'subconversation_navigation.dart';
import 'subconversation_resolver.dart';

/// Minimum height the prompt composer keeps beside a resident permission card:
/// the open composer's field and controls rows (#484).
const double _composerFloor = 104;

/// Live view of one session: it observes the server and sends prompts only
/// through the composer's outbox. Stop is explicit; it never answers or reverts.
class SessionLivePage extends StatefulWidget {
  const SessionLivePage({
    super.key,
    required this.controller,
    this.leading,
    this.ownsController = true,
    this.workspaceChrome = false,
    this.bodyFrame,
  });
  final SessionLiveController controller;

  /// Whether the page disposes [controller] with itself. A session tab keeps
  /// its view open while other tabs are shown, so its page does not.
  final bool ownsController;
  final bool workspaceChrome;
  final Widget Function(BuildContext, Widget)? bodyFrame;

  /// The control before the title, such as the list drawer button of a
  /// compact window.
  final Widget? leading;
  @override
  State<SessionLivePage> createState() => _SessionLivePageState();
}

class _SessionLivePageState extends State<SessionLivePage>
    with WidgetsBindingObserver {
  /// The list told which session this page shows, so the endpoint's unread
  /// mark of that session is cleared while the user sees it.
  SessionsController? _catalog;
  ReadAloudController? _readAloud;

  /// The messages picked to forward together (#555).
  final _selection = MessageSelectionController();
  final _selectionFocus = FocusNode();
  var _selectionWasActive = false;
  var _forwardOpening = false;

  /// The composer field, which mod+L and a single Escape focus from anywhere
  /// in the workspace while this page is shown.
  final _composerFocus = FocusNode();
  WorkspaceActions? _shown;
  late SessionTerminalController _terminal;
  bool _confirmingTerminalLeave = false;

  void _focusComposer() => _composerFocus.requestFocus();

  /// The composer's mic, which Quote speaking starts (#621).
  final _voice = GlobalKey<ComposerVoiceButtonState>();

  /// Whether a quote may go into the draft now.
  bool _quotable() {
    if (!mounted) return false;
    final c = widget.controller;
    final hidden =
        _terminal.panelOpen &&
        !_terminal.maximized &&
        MediaQuery.sizeOf(context).width < 600;
    return c.outbox != null && !hidden && c.draftSettled;
  }

  void _quote(String selected) {
    _quoteTurn++;
    if (!_quotable()) return;
    if (insertQuoteIntoDraft(widget.controller.draft, selected)) {
      _focusComposer();
    }
  }

  /// The answer whose offered replies are buttons (#635): the last one,
  /// complete, with nothing from the user after it, while the session rests
  /// and the composer can send.
  String? _replyItem(
    List<TimelineItem> items,
    List<Object?> pinned,
    bool settled,
  ) {
    final c = widget.controller;
    AssistantText? last;
    for (final item in items.reversed) {
      if (item is UserInput) break;
      if (item is AssistantText) {
        last = item;
        break;
      }
    }
    // An answer replied to stays done, through any pause in the session,
    // until another one is last.
    if (last?.id.value != _repliedTo) _repliedTo = null;
    final eligible =
        settled &&
        pinned.isEmpty &&
        c.composer.canSend &&
        last != null &&
        last.complete &&
        hasReplyCode(last.text) &&
        last.id.value != _repliedTo;
    _replyFor = eligible ? last.id.value : null;
    return _replyFor;
  }

  /// Whether [answer] is still the last thing in a resting session, read
  /// from the controller at the tap: a prompt or a turn that began since the
  /// last build ends the offer.
  bool _stillOffered(SessionLiveController c, String answer) {
    final state = c.state;
    if (state?.execution?.kind.known != ExecutionKind.idle) return false;
    if ((state?.pending ?? const []).isNotEmpty) return false;
    if (c.composer.unseenPrompts(state).isNotEmpty) return false;
    for (final item in (state?.timeline ?? const <TimelineItem>[]).reversed) {
      if (item is UserInput) return false;
      if (item is AssistantText) return item.id.value == answer;
    }
    return false;
  }

  /// The answer whose replies are buttons as last built, and the one a reply
  /// was sent to, so a second tap before the timeline shows it sends nothing.
  String? _replyFor;
  String? _repliedTo;

  /// Sends a reply the agent offered, once, as the user's next message; the
  /// draft stays as it is.
  void _replyTap(String text) => unawaited(_reply(text));

  bool _replying = false;

  Future<void> _reply(String text) async {
    final c = widget.controller;
    final answer = _replyFor;
    if (_replying ||
        answer == null ||
        answer == _repliedTo ||
        !c.composer.canSend ||
        !_stillOffered(c, answer)) {
      return;
    }
    _replying = true;
    try {
      if (!mounted) return;
      // A new prompt ends the conversation's reading (#541).
      stopReadingIn(context, c.session);
      unawaited(HapticFeedback.selectionClick());
      final queue = context.read<AppPreferencesController?>()?.composerQueue;
      final sent = await c.composer.send(
        text,
        fromDraft: false,
        delivery: queue == true ? Delivery.queue : Delivery.steer,
      );
      if (sent && mounted && identical(c, widget.controller)) {
        setState(() {
          _repliedTo = answer;
          _replyFor = null;
        });
      }
    } finally {
      _replying = false;
    }
  }

  void _quoteSpeakingTap(String selected) =>
      unawaited(_quoteSpeaking(selected));

  /// Counts quotes, so one superseded while it waited does nothing more.
  int _quoteTurn = 0;

  /// Quotes, then dictates after the quote with the keyboard left closed;
  /// where the mic cannot listen, or the device refuses, it falls back to a
  /// plain Quote's focus. A stop or a send meanwhile opens no keyboard.
  Future<void> _quoteSpeaking(String selected) async {
    if (!_quotable()) return;
    final turn = ++_quoteTurn;
    final session = widget.controller.session;
    bool current() =>
        mounted &&
        turn == _quoteTurn &&
        widget.controller.session == session &&
        _quotable();
    void typeInstead() {
      if (current() && !routeCovered(context)) _focusComposer();
    }

    // A dictation already running ends first, so the quote is not taken for
    // the user's own edit and the new one listens after it.
    final running = _voice.currentState;
    if (running != null && running.busy) {
      final before = widget.controller.draft.text;
      await running.cancelAndWait();
      // A send, an edit or a sheet meanwhile takes the quote's place.
      if (!mounted ||
          !current() ||
          routeCovered(context) ||
          widget.controller.draft.text != before) {
        return;
      }
    }
    if (!current()) return;
    if (!insertQuoteIntoDraft(widget.controller.draft, selected)) return;
    final voice = _voice.currentState;
    if (voice == null || !voice.canStart) return typeInstead();
    final started = await voice.start(onRefused: typeInstead);
    // The field keeps no focus, so it shows where the words will go.
    if (started && current()) {
      composerRevealCaret(_composerFocus, widget.controller.draft);
    }
  }

  void _toggleTerminal() => _terminal.toggle();

  /// What the search reads: the items the timeline shows, and whether it
  /// shows reasoning (#462).
  List<TimelineItem> _searchItems = const [];
  bool _searchReasoning = true;

  Set<ItemId> _searchHeld = const {};

  KeyEventResult _searchKey(FocusNode node, KeyEvent event) {
    if (event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.escape &&
        _selection.active) {
      _selection.clear();
      return KeyEventResult.handled;
    }
    final search = widget.controller.search;
    if (!search.open || event is KeyUpEvent) return KeyEventResult.ignored;
    switch (event.logicalKey) {
      case LogicalKeyboardKey.f3:
        search.step(
          _searchItems,
          older: !HardwareKeyboard.instance.isShiftPressed,
          reasoning: _searchReasoning,
          held: _searchHeld,
        );
        return KeyEventResult.handled;
      case LogicalKeyboardKey.escape when event is KeyDownEvent:
        search.close();
        _focusComposer();
        return KeyEventResult.handled;
      default:
        return KeyEventResult.ignored;
    }
  }

  /// The latest sub-conversation tap; an older one opens nothing and its
  /// reads are cancelled.
  int _childTap = 0;
  SubconversationLookup? _childLookup;

  void _openChild(ToolCall tool) {
    final tap = ++_childTap;
    _childLookup?.cancel();
    final lookup = _childLookup = SubconversationLookup();
    unawaited(
      openSubconversation(
        context,
        widget.controller,
        tool,
        current: () => mounted && tap == _childTap,
        lookup: lookup,
      ),
    );
  }

  void _openRosterChild(SessionRef child) {
    final tap = ++_childTap;
    _childLookup?.cancel();
    final lookup = _childLookup = SubconversationLookup();
    unawaited(
      openSubconversationFromRoster(
        context,
        widget.controller,
        child,
        current: () => mounted && tap == _childTap,
        lookup: lookup,
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    _terminal = SessionTerminalController(
      portProvider: () => widget.controller.terminal,
    );
    _selection.addListener(_selectionChanged);
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (!widget.controller.started) widget.controller.start();
      _catalog = context.read<SessionsController?>();
      if (_foreground(WidgetsBinding.instance.lifecycleState)) _show();
    });
    _shown = context.read<WorkspaceActions?>()
      ?..claimComposer(_focusComposer)
      ..claimTerminal(_toggleTerminal, _handleTerminalBack);
  }

  /// The page is seen unless the app is hidden or in the background.
  static bool _foreground(AppLifecycleState? state) => switch (state) {
    AppLifecycleState.hidden ||
    AppLifecycleState.paused ||
    AppLifecycleState.detached => false,
    _ => true,
  };

  /// Opens a file an answer names in the project's files, when it is inside
  /// the project; anything else stays text (#289).
  void _openFile(String path, int? line, int? column) {
    final controller = widget.controller;
    // While a reconnect holds the lease down, the kept files still open;
    // their reads fail until it is back, and Retry reads them again.
    final files = controller.keptProjectFiles;
    if (files == null) return;
    final relative = projectRelativePath(files.root, path);
    if (relative == null) return;
    unawaited(
      showProjectFiles(
        context,
        files,
        owner: controller,
        current: () => controller.projectFiles,
        writer: controller.keptProjectFileWriter,
        currentWriter: () => controller.keptProjectFileWriter,
        preferences: context.read<AppPreferencesController?>(),
        profile: controller.profile,
        mentionFile: () => controller.draft.mentionFile,
        onAddToChat: (snippet) =>
            insertProjectFileSnippetIntoDraft(controller.draft, snippet),
        file: relative,
        initialLine: line,
        initialColumn: column,
      ),
    );
  }

  /// Only a page the user looks at clears the unread mark, which every device
  /// shares: a window without focus keeps it, and its notification (#309).
  void _show() {
    final session = widget.controller.session;
    if (appAttended(WidgetsBinding.instance.lifecycleState)) {
      _catalog?.showing(session);
    } else {
      _catalog?.leave(session);
    }
    widget.controller.prioritize();
  }

  @override
  void didUpdateWidget(SessionLivePage old) {
    super.didUpdateWidget(old);
    final session = widget.controller.session;
    if (old.controller.session == session) return;
    // A quote waiting on the old conversation's mic does nothing more.
    _quoteTurn++;
    _selection.clear();
    _terminal.dispose();
    _terminal = SessionTerminalController(
      portProvider: () => widget.controller.terminal,
    );
    _catalog?.leave(old.controller.session);
    old.controller.leave();
    if (_foreground(WidgetsBinding.instance.lifecycleState)) _show();
  }

  /// Whether the platform reports an on-screen software keyboard inset.
  bool _softwareKeyboardOpen = false;
  bool _localTaskListCollapsed = false;
  MarkdownImageCache? _fallbackImageCache;

  MarkdownImageCache _imageCacheFor(BuildContext context) =>
      context.read<MarkdownImageCache?>() ??
      (_fallbackImageCache ??= MarkdownImageCache());

  Future<void> _openExternalImage(Uri uri) =>
      openExternalMarkdownLink(context, uri.toString());

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _softwareKeyboardOpen = (View.maybeOf(context)?.viewInsets.bottom ?? 0) > 0;
    _readAloud = context.read<ReadAloudController?>();
  }

  @override
  void didChangeMetrics() {
    if (!mounted) return;
    final open = (View.maybeOf(context)?.viewInsets.bottom ?? 0) > 0;
    if (open != _softwareKeyboardOpen) {
      setState(() => _softwareKeyboardOpen = open);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_foreground(state)) {
      _show();
    } else {
      _catalog?.leave(widget.controller.session);
      widget.controller.leave();
    }
  }

  void _selectionChanged() {
    if (!mounted) return;
    final active = _selection.active;
    if (active && !_selectionWasActive) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _selection.active) _selectionFocus.requestFocus();
      });
    }
    _selectionWasActive = active;
    setState(() {});
  }

  @override
  void dispose() {
    // Leaving the conversation ends its reading (#541).
    stopReadingAfter(_readAloud, widget.controller.session);
    WidgetsBinding.instance.removeObserver(this);
    _childLookup?.cancel();
    _fallbackImageCache?.dispose();
    _fallbackImageCache = null;
    _shown?.releaseComposer(_focusComposer);
    _shown?.releaseTerminal(_toggleTerminal);
    _terminal.dispose();
    _composerFocus.dispose();
    _selection
      ..removeListener(_selectionChanged)
      ..dispose();
    _selectionFocus.dispose();
    _catalog?.leave(widget.controller.session);
    widget.controller.leave();
    if (widget.ownsController) widget.controller.dispose();
    super.dispose();
  }

  /// The block above the timeline items. A conversation's state shows only
  /// in the status bar above its footer (#468), and its permission switch
  /// lives in the model and agent picker (#494); outside the workspace this
  /// says which session and server this is.
  Widget _header(
    BuildContext context,
    SessionLiveController c,
    V2Localizations l10n,
    TextTheme textTheme, {
    required bool canAct,
  }) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (!widget.workspaceChrome) ...[
        Text(
          canAct ? l10n.composerLiveSession : l10n.liveReadOnly,
          style: textTheme.titleMedium,
        ),
        Text(c.profileLabel, maxLines: 2, overflow: TextOverflow.ellipsis),
      ],
      const SizedBox(height: 8),
    ],
  );

  /// The top of the list, above the older rows: the way back once the window
  /// holds all it can, and the retry of a failed older page. Null when there
  /// is nothing to offer there.
  WidgetBuilder? _top(SessionLiveController c, V2Localizations l10n) {
    final beyond = c.olderHistoryBeyondWindow;
    final failed = c.olderHistory.failure != null && c.canLoadOlderHistory;
    if (!beyond && !failed) return null;
    return (context) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // The window cannot page in more: the history viewer is the way back.
        if (beyond) ...[
          Text(l10n.historyLimit, key: const ValueKey('live-history-limit')),
          if (context.watch<SessionHistoryFactory?>() != null)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton(
                key: const ValueKey('live-open-history'),
                onPressed: _openingHistory ? null : () => _openHistory(c),
                child: Text(l10n.historyOpen),
              ),
            ),
        ],
        if (failed)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton(
              key: const ValueKey('live-older-retry'),
              onPressed: c.loadOlderHistory,
              child: Text(l10n.liveRetry),
            ),
          ),
      ],
    );
  }

  /// What an empty timeline shows: a quiet loader while the session loads,
  /// never the empty conversation (#69), and the empty conversation once a
  /// read of the session reported no items. Nothing while the view cannot be
  /// read.
  WidgetBuilder? _empty(SessionLiveController c, V2Localizations l10n) {
    if (c.loading) {
      return (context) => AppIndeterminateRing(
        key: const ValueKey('live-hydrating'),
        size: 28,
        strokeWidth: 2.5,
        semanticsLabel: l10n.liveHydrating,
      );
    }
    // Only a session synced at least once is known to be empty: a failed
    // first read may still publish a state with no items.
    if (c.state == null || c.view?.lastSyncedAt == null) return null;
    return (context) {
      final theme = Theme.of(context);
      return Column(
        key: const ValueKey('live-empty'),
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Symbols.waving_hand, size: 64, color: theme.colorScheme.primary),
          const SizedBox(height: 16),
          Text(
            l10n.chatHelloAssistant,
            textAlign: TextAlign.center,
            style: theme.textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          Text(
            l10n.chatWelcomeSubmessage,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      );
    };
  }

  bool _openingHistory = false;

  /// Opens the read-only history viewer of this session, the fallback once
  /// the live window holds all it can.
  Future<void> _openHistory(SessionLiveController c) async {
    final factory = context.read<SessionHistoryFactory?>();
    if (_openingHistory || factory == null) return;
    setState(() => _openingHistory = true);
    final history = SessionHistoryController(
      hosts: c.hosts,
      profile: c.profile,
      summary: c.summary,
      sourceFactory: factory,
    );
    try {
      await Navigator.of(context, rootNavigator: true).push<void>(
        MaterialPageRoute(
          // The read-only history names switches as this session does.
          builder: (_) => SessionSwitchLabels(
            models: c.selectionState.models,
            agents: c.selectionState.agents,
            child: SessionHistoryPage(controller: history),
          ),
        ),
      );
    } finally {
      history.dispose();
      if (mounted) setState(() => _openingHistory = false);
    }
  }

  /// Forwards the selected messages of [items] as one block (#555), then
  /// leaves the selection.
  void _forwardSelection(SessionLiveController c, List<TimelineItem> items) {
    if (_forwardOpening) return;
    final picked = _selection.pick(items);
    if (picked.isEmpty) return;
    _forwardOpening = true;
    _selection.clear();
    unawaited(
      showForwardMessageDialog(
        context,
        source: c.summary,
        profile: c.profile,
        items: picked,
        attachmentFacet: c.attachmentFacet,
        current: () => mounted && identical(widget.controller, c),
      ).whenComplete(() => _forwardOpening = false),
    );
  }

  Widget _frameBody(BuildContext context, Widget body) =>
      widget.bodyFrame?.call(context, body) ?? body;

  /// The actions [item] offers beyond Copy all (#539): its turn's undo (the
  /// latest turn) or rewind and edit (an older one), where the session can
  /// revert, and a fork from it where the server can fork.
  List<MessageAction> _messageActions(
    SessionLiveController c,
    V2Localizations l10n,
    TimelineItem item,
    MessageTurn turn,
  ) {
    final settled = switch (item) {
      UserInput(:final confirmed, :final automatic) => confirmed && !automatic,
      AssistantText(:final complete) => complete,
      _ => false,
    };
    final owner = turn.owner;
    final read = readAloudAction(context, c.session, item);
    final forward = forwardMessageAction(
      context,
      source: c.summary,
      profile: c.profile,
      item: item,
      onSelect: (selected) {
        if (_selection.active) {
          _selection.start(selected);
          _forwardSelection(c, _searchItems);
        } else {
          _selection.start(selected);
        }
      },
    );
    if (!settled || owner == null) return [?read, ?forward];
    final catalog = context.read<SessionsController?>();
    final row = catalog?.findSession(c.session);
    // Fork is offered only for a session the list shows, and not while an
    // undo is staged, whose hidden turns a fork would copy.
    final canFork =
        row != null &&
        catalog!.actionSupport.available &&
        catalog.lists(c.session) &&
        c.turn.port?.state.staged != true;
    return [
      ?read,
      ?forward,
      if (c.turn.canUndo)
        turn.latest
            ? MessageAction(
                id: MessageActionId.undo,
                label: l10n.msgInfoUndoThisTurn,
                icon: Symbols.undo_rounded,
                onSelected: (context) => unawaited(
                  c.turn.stageUndo(target: owner, context: context),
                ),
              )
            : MessageAction(
                id: MessageActionId.rewind,
                label: l10n.chatMessageRewindEdit,
                icon: Symbols.settings_backup_restore,
                overflow: true,
                onSelected: (context) => unawaited(
                  c.turn.stageUndo(target: owner, context: context),
                ),
              ),
      if (canFork)
        MessageAction(
          id: MessageActionId.fork,
          label: l10n.sessionsActionFork,
          icon: Symbols.call_split,
          overflow: true,
          // A prompt forks before itself and lands in the new session's
          // message box; an answer keeps its whole turn.
          onSelected: (_) => unawaited(
            item is UserInput
                ? _forkFrom(catalog, row, item.id, draft: item.text)
                : _forkFrom(catalog, row, turn.next?.id),
          ),
        ),
    ];
  }

  /// Forks the session before [before], or all of it, then shows the new
  /// session with [draft] in its message box.
  Future<void> _forkFrom(
    SessionsController catalog,
    SessionSummary row,
    ItemId? before, {
    String? draft,
  }) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final l10n = context.v2L10n;
    final router = GoRouter.maybeOf(context);
    // Where the user was when asking; elsewhere by the end, they stay.
    final from = router?.routerDelegate.currentConfiguration.uri;
    final drafts = context.read<SessionDraftStore?>();
    final result = await catalog.forkFrom(row, before: before);
    final ref = result.session;
    switch (result.outcome) {
      case SessionActionOutcome.uncertain:
        showAppSnackBar(messenger, l10n.messageForkUncertain);
        return;
      case SessionActionOutcome.rejected || SessionActionOutcome.unavailable:
        showAppSnackBar(messenger, l10n.sessionsActionFailed);
        return;
      case SessionActionOutcome.accepted:
        break;
    }
    // Without the new session's name, the list shows it once it reads it.
    if (ref == null) return;
    if (drafts != null && draft != null && draft.isNotEmpty) {
      final (:dictated, :text, mentions: _) = splitDictated(draft);
      drafts.save(ref, text, dictated: dictated);
      await drafts.flush();
    }
    // The workspace shows a session through its route, as a list row does;
    // the route opens its tab.
    // Still on this page, with nothing opened over it, a dialog included.
    if (mounted &&
        router != null &&
        !routeCovered(context) &&
        router.routerDelegate.currentConfiguration.uri == from) {
      router.go(sessionTabLocation(ref));
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller,
    // The cycling shortcuts reach this session while it can switch.
    builder: (context, page) {
      final c = widget.controller;
      return KeyboardActionScope(
        handlers: {
          if (c.supportsSelection && !c.isChild) ...{
            ShortcutAction.cycleRecentModels: () => unawaited(c.cycleModel()),
            ShortcutAction.cycleVariant: () => unawaited(c.cycleVariant()),
            ShortcutAction.cycleAgentForward: () => unawaited(c.cycleAgent()),
            ShortcutAction.cycleAgentBackward: () =>
                unawaited(c.cycleAgent(reverse: true)),
          },
          if (_selection.active) ShortcutAction.escape: _selection.clear,
          // Any harness: the search reads the items it already gives (#462).
          ShortcutAction.searchConversation: c.search.show,
          ShortcutAction.forwardMessages: () {
            if (_selection.active) _forwardSelection(c, _searchItems);
          },
        },
        // While the search is open, F3 and Shift+F3 step through it and
        // Escape closes it from anywhere in the conversation.
        child: Focus(
          canRequestFocus: false,
          skipTraversal: true,
          onKeyEvent: _searchKey,
          child: page!,
        ),
      );
    },
    child: SessionVoiceMode(live: widget.controller, child: _page(context)),
  );

  bool _handleTerminalBack() {
    if (!mounted) return false;
    if (_selection.active) {
      _selection.clear();
      return true;
    }
    if (_terminal.panelOpen && _terminal.maximized) {
      _terminal.setMaximized(false);
      return true;
    }
    if (!_terminal.requiresLeaveConfirmation) return false;
    if (!_confirmingTerminalLeave) {
      unawaited(_confirmTerminalLeave());
    }
    return true;
  }

  Future<void> _confirmTerminalLeave() async {
    _confirmingTerminalLeave = true;
    final l10n = context.v2L10n;
    final navigator = Navigator.of(context);
    try {
      final leave = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(l10n.terminalLeaveTitle),
          content: Text(l10n.terminalLeaveBody),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text(l10n.commonCancel),
            ),
            FilledButton(
              key: const ValueKey('terminal-leave-confirm'),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text(l10n.terminalLeaveConfirm),
            ),
          ],
        ),
      );
      if (leave == true && mounted) {
        await _terminal.closeTerminal();
        if (mounted && !_terminal.closeFailed) await navigator.maybePop();
      }
    } finally {
      _confirmingTerminalLeave = false;
    }
  }

  Widget _page(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      widget.controller,
      widget.controller.turn,
      widget.controller.search,
      widget.controller.jump,
      // Waiting prompts read this device's sends from the ledger (#502).
      widget.controller.composer,
      _terminal,
    ]),
    builder: (context, child) {
      final c = widget.controller;
      final l10n = context.v2L10n;
      final state = c.state;
      final cut = c.turnActions?.state.staged == true
          ? c.turnActions?.state.revert?.anchor
          : null;
      bool beforeCut(MessageAnchor? anchor) =>
          cut == null || anchor == null || anchor.compareTo(cut) < 0;
      // Prompts the harness still holds are pinned after the conversation
      // until it takes them (#502).
      final timeline = state?.timeline ?? const <TimelineItem>[];
      final pending = state?.pending ?? const <PendingInput>[];
      final (:items, :waiting) = sessionWaitingPrompts(
        // Without a staged revert, the state's own list keeps its identity.
        cut == null
            ? timeline
            : [
                for (final item in timeline)
                  if (beforeCut(item.meta.anchor)) item,
              ],
        cut == null
            ? pending
            : [
                for (final entry in pending)
                  if (beforeCut(entry.anchor)) entry,
              ],
        harness: c.session.harnessRef,
        sentHere: c.composer.sentHere,
      );
      // With what this device sent while the stream was coming back, not
      // reported yet (#503).
      final unseen = c.composer.unseenPrompts(state);
      final pinned = unseen.isEmpty ? waiting : [...waiting, ...unseen];
      // A settled session has no turn in flight, so a finished answer can be
      // offered to the reader from its start.
      final settled = switch (state?.execution?.kind.known) {
        null => false,
        ExecutionKind.running => false,
        ExecutionKind.waitingForApproval => false,
        ExecutionKind.waitingForInput => false,
        ExecutionKind.retrying => false,
        ExecutionKind.interrupting => false,
        ExecutionKind.interruptedPendingResume => false,
        ExecutionKind.idle => true,
        ExecutionKind.unknown => false,
      };
      final textTheme = Theme.of(context).textTheme;
      final preferences = context.watch<AppPreferencesController?>();
      final showTaskList = preferences?.showTaskList ?? true;
      final activePlan = showTaskList
          ? visiblePlan(
              state,
              stagedCut: cut,
              useStateRevert: c.turnActions == null,
            )
          : null;
      final search = c.search;
      final appearance = ChatAppearance.maybeOf(context);
      final voice = context.watch<VoiceModeController?>();
      final reasoning = appearance?.showReasoning ?? true;
      final timelineItems = sessionTimelineItems(c.jump.shown(items));
      final held = SessionTimelinePresentation.heldText(
        items,
        settled: settled,
        renderMode: appearance?.renderMode ?? ChatRenderMode.live,
      );
      // A waiting prompt is on screen, so search finds it too (#502).
      _searchItems = pinned.isEmpty
          ? timelineItems
          : [...timelineItems, ...pinned];
      _searchReasoning = reasoning;
      _searchHeld = held;
      final hasPendingInteraction =
          c.supportsReplies &&
          (state?.interactions.any(hasInteractionCard) ?? false);
      final blockBackForTerminal =
          (_terminal.panelOpen && _terminal.maximized) ||
          _terminal.requiresLeaveConfirmation;
      return PopScope(
        canPop:
            widget.workspaceChrome ||
            (!_selection.active && !blockBackForTerminal),
        onPopInvokedWithResult: (didPop, _) {
          if (didPop || widget.workspaceChrome) return;
          if (_selection.active) {
            _selection.clear();
          } else {
            _handleTerminalBack();
          }
        },
        child: TerminalFullscreenHost(
          controller: _terminal,
          hasPendingInteraction: hasPendingInteraction,
          child: Scaffold(
            // Inside the workspace the shell owns the only toolbar (decision 8).
            appBar: widget.workspaceChrome
                ? null
                : AppBar(
                    leading: widget.leading,
                    title: Text(
                      c.summary.info.title.trim().isEmpty
                          ? l10n.sessionExportUntitled
                          : c.summary.info.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    actions: [
                      if (c.terminal?.canOpen == true)
                        IconButton(
                          key: const ValueKey('workspace-terminal'),
                          tooltip: l10n.terminalOpen,
                          icon: const Icon(Symbols.terminal),
                          onPressed: _toggleTerminal,
                        ),
                    ],
                  ),
            body: _frameBody(
              context,
              LayoutBuilder(
                builder: (context, body) {
                  final tight = body.maxHeight < 200;
                  final pad = tight ? 8.0 : 32.0;
                  final hasCards = hasPendingInteraction;
                  final canAct =
                      c.outbox != null || c.canStop || c.stopping || hasCards;
                  final stopButton =
                      c.outbox == null && (c.canStop || c.stopping);
                  final stopNotice =
                      c.outbox == null &&
                      c.stopState.phase != SessionStopPhase.ready;
                  final canReadChild =
                      context.watch<SessionsController?>()?.sourceFor(
                        c.session,
                      ) !=
                      null;
                  final observesShells = c.shells?.canObserve ?? false;
                  final shellEntries = sessionShellEntries(
                    state,
                    canObserveShells: observesShells,
                  );
                  final hasCapsule =
                      subagentWork(state).isNotEmpty || shellEntries.isNotEmpty;
                  final compactViewport =
                      MediaQuery.sizeOf(context).width < 600;
                  final terminalInlineOpen =
                      _terminal.panelOpen && !_terminal.maximized;
                  // On compact layouts, hide ONLY the prompt composer while the
                  // inline terminal is open; keep permission/form cards visible.
                  final hideComposerForTerminal =
                      terminalInlineOpen && compactViewport;
                  final taskListPreferredCollapsed =
                      preferences?.taskListCollapsed ?? _localTaskListCollapsed;
                  final forceCollapseTaskList =
                      tight ||
                      body.maxHeight < 260 ||
                      (_softwareKeyboardOpen && compactViewport) ||
                      (_softwareKeyboardOpen && hasCards) ||
                      terminalInlineOpen;
                  final taskListCollapsed =
                      forceCollapseTaskList || taskListPreferredCollapsed;
                  final collapsedPlanHeight =
                      SessionTaskListPanel.collapsedHeightOf(context);
                  final showPlanPanel =
                      activePlan != null &&
                      body.maxHeight >= max(140.0, collapsedPlanHeight + 64.0);
                  final taskListHeight = !showPlanPanel
                      ? 0.0
                      : taskListCollapsed
                      ? collapsedPlanHeight
                      : SessionTaskListPanel.expandedHeightOf(
                          context,
                          body.maxHeight,
                        );
                  final chrome =
                      (c.summary.info.lineage.parent != null
                          ? returnToParentHeight(context)
                          : 0.0) +
                      MediaQuery.paddingOf(context).bottom +
                      (c.canRetry ? 48.0 : 0.0) +
                      (c.outbox == null && !hideComposerForTerminal
                          ? SessionComposerStatus.height
                          : 0.0) +
                      (c.search.open
                          ? SessionSearchBar.heightOf(context)
                          : 0.0) +
                      taskListHeight +
                      (stopButton && !hideComposerForTerminal ? 56.0 : 0.0) +
                      (stopNotice && !hideComposerForTerminal ? 24.0 : 0.0);
                  final space = max(0.0, body.maxHeight - pad - chrome);
                  final textScale =
                      appearance?.conversationTextScale ??
                      preferences?.conversationTextScale ??
                      1.0;
                  final larger = voice?.largeMic ?? false
                      ? composerLargeActionSize - composerActionSize
                      : 0.0;
                  final cardFloor = _composerFloor + larger;
                  final composerFloor =
                      182.0 + larger + max(0.0, (textScale - 1) * 96);
                  final composerBase = hideComposerForTerminal
                      ? 0.0
                      : max(
                          0.0,
                          max(
                                body.maxHeight * 0.4,
                                min(body.maxHeight, composerFloor),
                              ) -
                              pad,
                        );
                  final cardBudget = hasCards
                      ? min(
                          min(300.0, max(0.0, body.maxHeight * 0.45)),
                          max(0.0, space - min(composerBase, cardFloor)),
                        )
                      : 0.0;
                  final terminalMaxHeight = terminalInlineOpen
                      ? max(
                          AppPreferencesController.terminalPanelHeightMin,
                          min(
                            body.maxHeight * 0.65,
                            max(
                              0.0,
                              space -
                                  cardBudget -
                                  (hideComposerForTerminal
                                      ? 0.0
                                      : min(composerBase, cardFloor)) -
                                  48.0,
                            ),
                          ),
                        )
                      : 0.0;
                  final reservedTerminal = terminalInlineOpen
                      ? min(
                          preferences?.terminalPanelHeight ??
                              AppPreferencesController
                                  .terminalPanelHeightDefault,
                          terminalMaxHeight,
                        )
                      : 0.0;
                  final composerBudget = hideComposerForTerminal
                      ? 0.0
                      : min(
                          composerBase,
                          max(0.0, space - cardBudget - reservedTerminal),
                        );
                  Widget conversationChrome(Widget child) => Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 960),
                      child: child,
                    ),
                  );
                  return Column(
                    children: [
                      if (c.summary.info.lineage.parent case final parent?)
                        conversationChrome(
                          ReturnToParentConversation(parent: parent),
                        ),
                      if (search.open)
                        conversationChrome(
                          SessionSearchBar(
                            search: search,
                            items: timelineItems,
                            reasoning: reasoning,
                            held: held,
                            onClose: _focusComposer,
                          ),
                        ),
                      if (showPlanPanel)
                        conversationChrome(
                          SessionTaskListPanel(
                            plan: activePlan,
                            collapsed: taskListPreferredCollapsed,
                            forceCollapsed: forceCollapseTaskList,
                            maxListHeight:
                                SessionTaskListPanel.listMaxHeightFor(
                                  body.maxHeight,
                                ),
                            onToggleCollapsed: () {
                              if (forceCollapseTaskList) return;
                              if (preferences != null) {
                                preferences.setTaskListCollapsed(
                                  !taskListPreferredCollapsed,
                                );
                              } else {
                                setState(
                                  () => _localTaskListCollapsed =
                                      !_localTaskListCollapsed,
                                );
                              }
                            },
                          ),
                        ),
                      Expanded(
                        child: Center(
                          child: SizedBox(
                            width: timelineLaneWidth(context, body.maxWidth),
                            child: SessionAttachmentScope(
                              facet: c.attachmentFacet,
                              outputFile: c.outputFile,
                              child: SessionSwitchLabels(
                                models: c.selectionState.models,
                                agents: c.selectionState.agents,
                                child: ReplyCodeScope(
                                  itemId: _replyItem(items, pinned, settled),
                                  onReply: _replyTap,
                                  child: QuoteSpeaking(
                                    onQuote:
                                        c.outbox != null &&
                                            !hideComposerForTerminal &&
                                            c.draftSettled &&
                                            (context
                                                    .read<SpeechDictation?>()
                                                    ?.supported ??
                                                false)
                                        ? _quoteSpeakingTap
                                        : null,
                                    child: ProjectFileLinkScope(
                                      files: c.keptProjectFiles,
                                      child: MarkdownImageScope(
                                        projectFiles: c.keptProjectFiles,
                                        cache: _imageCacheFor(context),
                                        externalFetcher: context
                                            .read<ExternalImageFetcher?>(),
                                        onOpenExternal: _openExternalImage,
                                        child: SessionJumpTimeline(
                                          jump: c.jump,
                                          live: SessionLiveTimeline(
                                            cacheObserved:
                                                c.usageView.cacheObserved,
                                            bottomStartOverlay: ReadAloudPill(
                                              session: c.session,
                                              large: voice?.active ?? false,
                                            ),
                                            bottomEndAction:
                                                (voice?.shown ?? false) &&
                                                    !c.isChild &&
                                                    c.outbox != null
                                                ? const VoiceModeButton()
                                                : null,
                                            balloon:
                                                voice?.notice != null &&
                                                    !c.isChild &&
                                                    c.outbox != null
                                                ? const VoiceModeBalloon()
                                                : null,
                                            bottomEndOverlay: hasCapsule
                                                ? SessionSubagentCapsule(
                                                    live: c,
                                                    onOpen: _openRosterChild,
                                                  )
                                                : null,
                                            bottomEndOverlayShown:
                                                c.capsuleShown,
                                            highlight: search.open
                                                ? search.current
                                                : c.jump.landing,
                                            reveals:
                                                search.reveals + c.jump.reveals,
                                            onOpenChild: _openChild,
                                            onTapFilePath:
                                                c.keptProjectFiles == null
                                                ? null
                                                : _openFile,
                                            onOpenReportChild: canReadChild
                                                ? _openRosterChild
                                                : null,
                                            items: items,
                                            waiting: pinned,
                                            messageActions: (item, turn) =>
                                                _messageActions(
                                                  c,
                                                  l10n,
                                                  item,
                                                  turn,
                                                ),
                                            prompt: c.jump.last(
                                              items,
                                              const [],
                                            ),
                                            onShowPrompt: (prompt) => unawaited(
                                              showPinnedPrompt(
                                                context,
                                                c.jump,
                                                prompt,
                                              ),
                                            ),
                                            wrapMessage: (item, tile) =>
                                                SelectableMessage(
                                                  selection: _selection,
                                                  item: item,
                                                  tile: tile,
                                                ),
                                            onQuote:
                                                c.outbox != null &&
                                                    !hideComposerForTerminal &&
                                                    c.draftSettled
                                                ? _quote
                                                : null,
                                            emptyBuilder: _empty(c, l10n),
                                            scroll: widget.controller.scroll,
                                            settled: settled,
                                            olderLoading:
                                                c.olderHistory.loading,
                                            topBuilder: _top(c, l10n),
                                            onLoadOlder: c.canLoadOlderHistory
                                                ? c.loadOlderHistory
                                                : null,
                                            onFillOlder:
                                                c.canLoadOlderHistory &&
                                                    c.olderHistory.failure ==
                                                        null &&
                                                    !c.olderHistory.loading
                                                ? c.loadOlderHistory
                                                : null,
                                            errorRecovery: (error) =>
                                                sessionErrorRecovery(
                                                  l10n,
                                                  error,
                                                  chooseModel:
                                                      canShowSessionSelection(c)
                                                      ? () =>
                                                            showSessionSelection(
                                                              context,
                                                              c,
                                                            )
                                                      : null,
                                                  openServers: () =>
                                                      context.push('/hosts'),
                                                ),
                                            headerBuilder: (context) => _header(
                                              context,
                                              c,
                                              l10n,
                                              textTheme,
                                              canAct: canAct,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      if (terminalInlineOpen)
                        conversationChrome(
                          TerminalInlinePanel(
                            controller: _terminal,
                            maxHeight: terminalMaxHeight,
                            hasPendingInteraction: hasPendingInteraction,
                          ),
                        ),
                      conversationChrome(
                        SafeArea(
                          top: false,
                          child: Padding(
                            padding: EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: tight ? 2 : 6,
                            ),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                ConstrainedBox(
                                  constraints: BoxConstraints(
                                    maxHeight: cardBudget,
                                  ),
                                  child: SingleChildScrollView(
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        SessionPermissionCards(
                                          live: c,
                                          maxHeight: cardBudget,
                                        ),
                                        SessionFormCards(
                                          live: c,
                                          maxHeight: cardBudget,
                                        ),
                                        ProjectFileLinkScope(
                                          files: c.keptProjectFiles,
                                          child: SessionPlanCards(
                                            live: c,
                                            maxHeight: cardBudget,
                                            onTapFilePath:
                                                c.keptProjectFiles == null
                                                ? null
                                                : _openFile,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                if (c.canRetry)
                                  Align(
                                    alignment: AlignmentDirectional.centerStart,
                                    child: TextButton(
                                      key: const ValueKey('live-retry'),
                                      onPressed: c.retry,
                                      child: Text(l10n.liveRetry),
                                    ),
                                  ),
                                if (!hideComposerForTerminal ||
                                    _selection.active)
                                  ListenableBuilder(
                                    listenable: _selection,
                                    builder: (context, composer) => Stack(
                                      children: [
                                        Visibility(
                                          visible: !_selection.active,
                                          maintainState: true,
                                          child: composer!,
                                        ),
                                        if (_selection.active)
                                          MessageSelectionBar(
                                            selection: _selection,
                                            onForward: () => _forwardSelection(
                                              c,
                                              _searchItems,
                                            ),
                                            focusNode: _selectionFocus,
                                          ),
                                      ],
                                    ),
                                    child: c.outbox == null
                                        ? Column(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              SessionComposerStatus(
                                                activity: liveStatus(c, l10n),
                                                retryAt: liveRetryAt(c),
                                                now: c.clock,
                                              ),
                                              ConstrainedBox(
                                                constraints: BoxConstraints(
                                                  maxHeight: composerBudget,
                                                ),
                                                child: SingleChildScrollView(
                                                  child: Text(
                                                    l10n.liveSendUnavailable,
                                                    key: const ValueKey(
                                                      'live-composer',
                                                    ),
                                                  ),
                                                ),
                                              ),
                                              if (c.goals != null)
                                                Align(
                                                  alignment:
                                                      AlignmentDirectional
                                                          .centerStart,
                                                  child: SessionComposer(
                                                    controller: c.composer,
                                                    text: c.draft,
                                                    maxHeight: composerBudget,
                                                    onlyGoal: true,
                                                  ),
                                                ),
                                              if (c.canStop || c.stopping)
                                                SessionStopButton(live: c),
                                              SessionStopNotice(live: c),
                                            ],
                                          )
                                        : SessionComposer(
                                            controller:
                                                widget.controller.composer,
                                            text: widget.controller.draft,
                                            focusNode: _composerFocus,
                                            voiceKey: _voice,
                                            maxHeight: composerBudget,
                                          ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      );
    },
  );
}
