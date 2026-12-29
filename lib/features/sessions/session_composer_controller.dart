import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/foundation.dart';

import '../../shared/sessions/command_ids.dart';
import '../../shared/sessions/dictation_mark.dart';
import '../../shared/sessions/prompt_outbox.dart';
import '../../shared/sessions/session_composer_catalog.dart';
import '../../shared/sessions/session_live_source.dart';
import '../../shared/sessions/session_terminal.dart';
import '../../shared/sessions/voice_instruction.dart';
import 'session_live_controller.dart';

/// What the last composer action showed; each maps to finite copy, never a
/// raw reason or server text.
enum ComposerNotice {
  none,
  unconfirmed,
  notSaved,
  full,
  unreadable,
  unavailable,
  conflict,
  identityOccupied,
  authRequired,
  rateLimited,
  sessionGone,
  folderMissing,
  rejected,
  cancelled,
  deliveredFirst,
  cancelPending,
  switched,
  switchNotApplied,
  changeFailed,
  versionChanged,
  sourceChanged,
  sourceUnknown,
  permissionsUnsettled,
  attachmentTooLarge,
  attachmentMissing,
  unsupportedAttachment,
  uploadFailed,
  uploadUnavailable,
  shellNotFound,
  shellUnavailable,
  shellUncertain,
  shellRejected,
  commandNotFound,
  commandUnavailable,
  commandUncertain,
  commandRejected,
  commandCatalogFailed,
}

/// One pending inbox row; [entry] is set when this device sent it.
final class ComposerChip {
  const ComposerChip(this.pending, this.entry);
  final PendingInput pending;
  final OutboxEntry? entry;
}

bool openFence(CancellationFence fence) => const {
  CancellationFence.requested,
  CancellationFence.submitting,
  CancellationFence.uncertain,
  CancellationFence.unknown,
}.contains(fence);

bool canCancel(OutboxEntry entry) =>
    !entry.forwarded &&
    entry.source == OutboxSource.current &&
    entry.state == SubmissionKind.admitted &&
    entry.fence == CancellationFence.none;

bool canSwitch(OutboxEntry entry) => canCancel(entry);

/// Sends through the live lease's outbox in the delivery the caller names
/// (the user's default, steer unless they chose queue, #470), a fresh
/// command per deliberate send, and only the outbox's own bounded same-id
/// replay ever posts a prompt again.
class SessionComposerController extends ChangeNotifier {
  SessionComposerController({
    required this.live,
    CommandId Function()? commandIds,
  }) : _commandIds = commandIds ?? mintCommandId {
    live.addListener(_liveChanged);
    _liveChanged();
  }

  final SessionLiveController live;
  final CommandId Function() _commandIds;
  PromptOutbox? _outbox;
  bool _disposed = false;

  List<OutboxEntry> entries = const [];
  bool unreadable = false;
  bool sending = false;

  /// The send in flight is the voice mode's own (#667): the draft, its mic
  /// and its attachments stay the user's meanwhile.
  bool aside = false;
  bool get holdsField => sending && !aside;
  ComposerNotice notice = ComposerNotice.none;
  final busy = <CommandId>{};

  /// How each prompt sent here ended, counted so that two alike are two
  /// (#667): true once the harness took it, told also by a later check of an
  /// unconfirmed one; false when it was not sent or stays unconfirmed. A send
  /// withdrawn before it was recorded says nothing.
  final outcomes = ValueNotifier<(int, bool)>((0, true));
  final _unconfirmed = <CommandId>{};

  void _tell(bool taken) {
    if (!_disposed) outcomes.value = (outcomes.value.$1 + 1, taken);
  }

  static bool _taken(SubmissionKind? state) => const {
    SubmissionKind.admitted,
    SubmissionKind.delivered,
    SubmissionKind.settled,
  }.contains(state);

  /// Taken-back messages whose text this view put back in the draft (#486);
  /// never put back twice here, even while the ledger still lists them.
  final _restoring = <CommandId>{};

  /// Take-backs a view of this app is handing over to the saved draft and
  /// the ledger, by session and command: a view of the same session opened
  /// meanwhile leaves them to it instead of putting the text back again.
  static final _handingOff = <(String, CommandId)>{};

  /// Take-backs this view found another view handing over: left to it for
  /// good, so this view neither puts them back nor forgets them.
  final _leftToOthers = <CommandId>{};

  /// Forgets every hand-over in progress, for tests sharing one process.
  @visibleForTesting
  static void clearHandOffs() => _handingOff.clear();

  /// The native ids of messages taken back here: their waiting line stays
  /// hidden until the harness drops them, with no ledger entry left.
  final _takenBack = <String>{};

  /// Structured mentions queued for restoration into the live composer after
  /// take-back, failed resend, or failed New Chat handoff (#292).
  final _pendingRestoredMentions = <MentionRef>[];

  /// Records [mentions] to be merged into the live composer's completion
  /// controller on the next build.
  void restoreDraftMentions(List<MentionRef> mentions) {
    if (_disposed || mentions.isEmpty) return;
    _pendingRestoredMentions.addAll(mentions);
    _notify();
  }

  /// Takes any pending restored mentions once for the live composer.
  List<MentionRef>? takePendingRestoredMentions() {
    if (_pendingRestoredMentions.isEmpty) return null;
    final pending = List<MentionRef>.unmodifiable(_pendingRestoredMentions);
    _pendingRestoredMentions.clear();
    return pending;
  }

  SessionRef get session => live.session;
  bool get available => _outbox != null;

  /// The harness can deliver a waiting prompt now (#486).
  bool get steersPending => _outbox?.steersPending ?? false;

  /// The harness can cancel a waiting prompt, or take it back to edit it.
  bool get cancelsPending => _outbox?.cancelsPending ?? false;

  bool get canSend =>
      _outbox != null &&
      !live.givingBack &&
      !unreadable &&
      !sending &&
      !live.endpointOffline &&
      !live.stopping &&
      // A model or agent change settles before the next prompt goes out,
      // also one taken during the resume grace (#503).
      !live.selectionState.holdsSend &&
      !live.selectionDeferred &&
      !(live.turnActions?.state.holdsSend ?? false) &&
      // Back from the background, a send goes out while the stream returns
      // and shows as waiting until the conversation reports it (#503).
      ((_revertKnown && live.resumeGrace) || _current);

  bool get _revertKnown {
    final turns = live.turnActions;
    final kind = turns?.state.revert?.kind.known;
    return turns == null || (kind != null && kind != RevertKind.unknown);
  }

  Completer<void>? _graceWait;

  bool get _current =>
      live.view?.phase == SessionLivePhase.live && !(live.view?.stale ?? true);

  /// Waits, the field holding the text as it sends, until the view is live
  /// and current again or the resume grace ends (#503): only a current view
  /// shows a revert another client staged meanwhile, which a prompt would
  /// commit, so nothing is recorded or sent before. True when it is current.
  Future<bool> _awaitCurrent() async {
    if (_current) return true;
    final done = _graceWait = Completer<void>();
    void check() {
      if (!done.isCompleted && (_disposed || _current || !live.resumeGrace)) {
        done.complete();
      }
    }

    // The grace ends on a timer that notifies the live controller.
    live.addListener(check);
    try {
      check();
      await done.future;
    } finally {
      live.removeListener(check);
      _graceWait = null;
    }
    return !_disposed && _current;
  }

  /// This device's prompts sent while the resume grace masked a reconnect,
  /// shown as waiting until the conversation reports them (#503).
  final _sentInGrace = <CommandId>{};

  /// Whether [entries] were read from the current outbox: until then a
  /// missing entry proves nothing.
  bool _ledgerRead = false;
  bool get ledgerRead => _ledgerRead;

  /// The prompts of [_sentInGrace] the harness took but [state] does not
  /// show yet, as waiting prompts; the ones it shows, or that did not go,
  /// are forgotten.
  List<UserInput> unseenPrompts(SessionState? state) {
    if (_sentInGrace.isEmpty) return const [];
    final shown = <String>{
      for (final pending in state?.pending ?? const <PendingInput>[])
        ?live.nativeMessageOf(pending.id),
      for (final item in state?.timeline ?? const <TimelineItem>[])
        if (item is UserInput) ?live.nativeMessageOf(item.id),
    };
    final out = <UserInput>[];
    for (final id in _sentInGrace.toList()) {
      final entry = _entry(id);
      if (entry == null && !_ledgerRead) continue;
      if (entry == null ||
          entry.state != SubmissionKind.admitted ||
          shown.contains(entry.messageId)) {
        _sentInGrace.remove(id);
        continue;
      }
      out.add(
        UserInput(
          meta: ItemMeta(
            id: ItemId('outbox:${id.value}'),
            generation: 'outbox',
            status: const OpenValue.known(ItemStatus.pending),
            source: SourceProvenance(
              harness: session.harnessRef,
              version: 'local',
              nativeType: 'outbox',
            ),
          ),
          text: entry.shownText,
          attachments: entry.attachments,
          delivery: OpenValue.known(
            entry.delivery == Delivery.queue
                ? DeliveryState.queued
                : DeliveryState.accepted,
          ),
        ),
      );
    }
    return out;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  /// The conversation's folder last told, to see it move (#677).
  String? _folder;

  void _liveChanged() {
    _findCommandMessages();
    final folder = live.projectDirectory;
    if (folder != _folder) {
      // It left the missing folder: the text stays, for the user to send.
      if (_folder != null && notice == ComposerNotice.folderMissing) {
        notice = ComposerNotice.none;
      }
      _folder = folder;
    }
    final outbox = live.outbox;
    if (identical(outbox, _outbox)) {
      // The saved draft may just have been read.
      if (_owesTakenBack) _restoreTakenBack();
      _notify();
      return;
    }
    _outbox = outbox;
    entries = const [];
    _ledgerRead = false;
    unreadable = false;
    busy.clear();
    unawaited(_refresh());
  }

  Future<void> _refresh() async {
    final outbox = _outbox;
    if (outbox == null) return _notify();
    try {
      final next = await outbox.entries(session);
      if (_disposed || !identical(outbox, _outbox)) return;
      entries = next;
      _ledgerRead = true;
      if (unreadable) {
        unreadable = false;
        if (notice == ComposerNotice.unreadable) notice = ComposerNotice.none;
      }
      _restoreTakenBack();
    } on StateError {
      if (_disposed || !identical(outbox, _outbox)) return;
      unreadable = true;
      // The outcome of the action just taken stays; the re-read action
      // says the rest.
      if (notice == ComposerNotice.none) notice = ComposerNotice.unreadable;
    }
    _notify();
  }

  OutboxEntry? _entry(CommandId id) {
    for (final entry in entries) {
      if (entry.commandId == id) return entry;
    }
    return null;
  }

  /// Puts the text of each message the user took back to edit (#486) into
  /// the draft once the ledger shows it cancelled, and has the ledger forget
  /// it only once that draft was written on this device, so a crash never
  /// loses it. Each one comes back once in this view, also when it settled
  /// after the session was closed and opened again; only a ledger that
  /// cannot forget it after the draft was written can bring it back once
  /// more in a later view, never lose it. It waits while a send runs, since
  /// a send clears the field only while the field holds what it sent, and
  /// until the saved draft was read, so the two join instead of one
  /// replacing the other.
  void _restoreTakenBack() {
    final outbox = _outbox;
    if (_disposed || outbox == null || sending || !live.draftSettled) return;
    for (final entry in entries) {
      if (!entry.takenBack || entry.state != SubmissionKind.cancelled) {
        continue;
      }
      if (_leftToOthers.contains(entry.commandId)) continue;
      final claim = (session.storageKey, entry.commandId);
      if (!_handingOff.add(claim)) {
        // Another view is handing it over: its text reaches the saved draft,
        // or stays listed for a later view if that fails.
        if (!_restoring.contains(entry.commandId)) {
          _leftToOthers.add(entry.commandId);
          _takenBack.add(entry.messageId);
        }
        continue;
      }
      if (_restoring.add(entry.commandId)) {
        final existingText = live.draft.text;
        final (:dictated, :text, :mentions) = splitDictated(
          entry.shownText,
          entry.mentions,
        );
        live.takeBackDraft(
          text,
          restoredAttachments: entry.attachments,
          dictated: dictated,
        );
        if (mentions.isNotEmpty) {
          final offset = existingText.isEmpty ? 0 : existingText.length + 1;
          final shifted = [
            for (final m in mentions)
              if (m.start != null && m.end != null)
                m.withRange(m.start! + offset, m.end! + offset)
              else
                m,
          ];
          restoreDraftMentions(shifted);
        }
        _takenBack.add(entry.messageId);
        if (notice == ComposerNotice.cancelPending) {
          notice = ComposerNotice.none;
        }
      }
      unawaited(_handOff(outbox, entry, claim));
    }
  }

  /// Whether a taken-back text waits to go back to the draft.
  bool get _owesTakenBack => entries.any(
    (entry) =>
        entry.takenBack &&
        entry.state == SubmissionKind.cancelled &&
        !_restoring.contains(entry.commandId) &&
        !_leftToOthers.contains(entry.commandId),
  );

  /// Forgets a taken-back entry once the draft holding its text was
  /// written; a ledger that cannot forget it keeps it for a later read.
  Future<void> _handOff(
    PromptOutbox outbox,
    OutboxEntry entry,
    (String, CommandId) claim,
  ) async {
    final id = entry.commandId;
    try {
      if (!await live.saveDraft()) return;
      if (!await outbox.dismiss(session, id)) return;
      if (_disposed || !identical(outbox, _outbox)) return;
      entries = [
        for (final other in entries)
          if (other.commandId != id) other,
      ];
    } finally {
      _handingOff.remove(claim);
    }
    _notify();
  }

  /// The pending inbox rows, each with this device's entry when it sent it.
  List<ComposerChip> chips(SessionState? state) {
    final cut = live.turnActions?.state.staged == true
        ? live.turnActions?.state.revert?.anchor
        : null;
    final byMessage = {
      for (final e in entries)
        if (e.source == OutboxSource.current) e.messageId: e,
    };
    // What the harness wrote by itself (#641) is not the user's to steer,
    // edit or cancel.
    final automatic = {
      for (final item in state?.timeline ?? const <TimelineItem>[])
        if (item is UserInput && item.automatic) item.id,
    };
    return [
      for (final pending in state?.pending ?? const <PendingInput>[])
        if (!automatic.contains(pending.id) &&
            (cut == null ||
                pending.anchor == null ||
                pending.anchor!.compareTo(cut) < 0))
          if (live.nativeMessageOf(pending.id) case final native
              // Cancelled here, it is gone even before the harness says so.
              when byMessage[native]?.state != SubmissionKind.cancelled &&
                  !_takenBack.contains(native))
            ComposerChip(pending, byMessage[native]),
    ];
  }

  /// This device's entries that still need the user and have no inbox row.
  List<OutboxEntry> rows(
    SessionState? state, [
    List<ComposerChip>? shownChips,
  ]) {
    final shown = {
      for (final chip in shownChips ?? chips(state))
        if (chip.entry case final entry?) entry.commandId,
    };
    return [
      for (final entry in entries)
        if (shown.contains(entry.commandId)
            // A waiting prompt's bubble has no actions (#502), so one not
            // confirmed or with a cancel unsettled still offers Check again.
            ? entry.state == SubmissionKind.uncertain || openFence(entry.fence)
            : (entry.source != OutboxSource.current ||
                  entry.state == SubmissionKind.uncertain ||
                  entry.state == SubmissionKind.rejected ||
                  entry.state == SubmissionKind.sending ||
                  (entry.state == SubmissionKind.admitted &&
                      openFence(entry.fence))))
          entry,
    ];
  }

  /// Whether the harness lists [entry] as waiting: it took the prompt, so
  /// sending it again would only duplicate it.
  bool waiting(SessionState? state, OutboxEntry entry) =>
      chips(state).any((chip) => chip.entry?.commandId == entry.commandId);

  /// This device's text and attachments of the waiting prompt [id], when
  /// this device sent it (#502).
  ({String text, List<AttachmentRef> attachments})? sentHere(ItemId id) =>
      switch (sentEntry(id)) {
        final entry? => (text: entry.shownText, attachments: entry.attachments),
        null => null,
      };

  /// This device's entry of the prompt [id], while the ledger keeps it.
  OutboxEntry? sentEntry(ItemId id) {
    final native = live.nativeMessageOf(id);
    if (native == null) return null;
    for (final entry in entries) {
      if (entry.source == OutboxSource.current && entry.messageId == native) {
        return entry;
      }
    }
    return null;
  }

  /// Whether the harness took a message of this device after [prompt] that it
  /// shows nowhere yet, as Codex does with one steered into a step: it may
  /// belong to the turn of [prompt] (#682).
  bool sentUnshownAfter(UserInput prompt) {
    final since = sentEntry(prompt.id)?.createdAt;
    final state = live.state;
    final shown = {
      for (final pending in state?.pending ?? const <PendingInput>[])
        ?live.nativeMessageOf(pending.id),
      for (final item in state?.timeline ?? const <TimelineItem>[])
        if (item is UserInput) ?live.nativeMessageOf(item.id),
    };
    return entries.any(
      (entry) =>
          entry.source == OutboxSource.current &&
          entry.state == SubmissionKind.admitted &&
          (since == null || entry.createdAt.isAfter(since)) &&
          !shown.contains(entry.messageId),
    );
  }

  /// Whether the field holds nothing and nothing is on its way out of it or
  /// into it, so a stopped prompt can take it (#682).
  bool get fieldFree =>
      !_disposed &&
      live.draftSettled &&
      live.draft.text.trim().isEmpty &&
      live.attachments.isEmpty &&
      !live.attachments.picking &&
      !sending &&
      !_owesTakenBack &&
      unseenPrompts(live.state).isEmpty &&
      !entries.any(
        (entry) =>
            entry.source == OutboxSource.current &&
            (entry.state == SubmissionKind.sending ||
                entry.state == SubmissionKind.uncertain),
      );

  /// The messages already here when each accepted `/` command was sent, and
  /// the outcomes when it was accepted: the first message that is not among
  /// them is what the command became. No ledger knows it, as [sentHere] does a
  /// prompt.
  final _commandsSent = <({Set<ItemId> messages, Set<ItemId> outcomes})>[];
  final _commandMessages = <ItemId>{};

  /// Whether this device started the turn of the message [id], as a prompt or
  /// as a `/` command (#670).
  bool startedHere(ItemId id) =>
      _commandMessages.contains(id) || sentHere(id) != null;

  Set<ItemId> _idsOf<T extends TimelineItem>() => {
    for (final item in live.state?.timeline ?? const <TimelineItem>[])
      if (item is T) item.id,
  };

  /// Finds the message each command became. A command that adds none, such as
  /// one that only changes a setting, is forgotten when its run ends; so is one
  /// that several messages could be, since another device may have sent them.
  void _findCommandMessages() {
    if (_commandsSent.isEmpty) return;
    final messages = _idsOf<UserInput>();
    final outcomes = _idsOf<TurnOutcome>();
    _commandsSent.removeWhere((sent) {
      final found = [
        for (final id in messages)
          if (!sent.messages.contains(id) && !startedHere(id)) id,
      ];
      if (found.length == 1) _commandMessages.add(found.single);
      return found.isNotEmpty ||
          outcomes.any((id) => !sent.outcomes.contains(id));
    });
  }

  /// Whether a composer `!` one-shot shell command can be dispatched right now
  /// (#291). Separate from [canSend] and `PromptOutbox`.
  bool get canSendShell =>
      !sending &&
      !live.endpointOffline &&
      !live.stopping &&
      (live.shellRun?.canRun ?? false);

  /// Runs a one-shot `!` shell command directly via [SessionShellRunPort],
  /// bypassing `PromptOutbox` and staged attachments (#291).
  Future<bool> sendShell(String command) async {
    final runner = live.shellRun;
    if (!canSendShell || runner == null || command.trim().isEmpty) {
      return false;
    }
    sending = true;
    notice = ComposerNotice.none;
    _notify();
    try {
      final outcome = await runner.run(command);
      if (_disposed) return false;
      switch (outcome) {
        case SessionShellRunOutcome.accepted:
          notice = ComposerNotice.none;
          return true;
        case SessionShellRunOutcome.notFound:
          notice = ComposerNotice.shellNotFound;
          return false;
        case SessionShellRunOutcome.rejected:
          notice = ComposerNotice.shellRejected;
          return false;
        case SessionShellRunOutcome.unavailable:
          notice = ComposerNotice.shellUnavailable;
          return false;
        case SessionShellRunOutcome.uncertain:
          notice = ComposerNotice.shellUncertain;
          return false;
        case SessionShellRunOutcome.authRequired:
          notice = ComposerNotice.authRequired;
          return false;
        case SessionShellRunOutcome.cancelled:
          notice = ComposerNotice.cancelled;
          return false;
      }
    } on Object {
      if (!_disposed) notice = ComposerNotice.shellUncertain;
      return false;
    } finally {
      if (!_disposed) {
        sending = false;
        _notify();
      }
    }
  }

  /// Whether a harness `/` slash command can be dispatched right now (#292).
  bool get canSendCommand =>
      !sending &&
      !live.givingBack &&
      !live.endpointOffline &&
      !live.stopping &&
      !live.selectionState.holdsSend &&
      !live.selectionDeferred &&
      !(live.turnActions?.state.holdsSend ?? false) &&
      (live.commands?.canRun ?? false);

  /// Records a catalog load failure when the user tried to run an unverified
  /// `/` command so the typed input stays preserved.
  void reportCommandCatalogFailed() {
    if (_disposed) return;
    notice = ComposerNotice.commandCatalogFailed;
    _notify();
  }

  /// Records a rejection when a harness slash command cannot run (for example
  /// while incompatible attachments are staged).
  void reportCommandRejected() {
    if (_disposed) return;
    notice = ComposerNotice.commandRejected;
    _notify();
  }

  /// Runs a one-shot harness `/` slash command via [SessionCommandPort],
  /// bypassing `PromptOutbox` so uncertain outcomes are never auto-replayed
  /// (#292).
  Future<bool> sendCommand({
    required String name,
    String arguments = '',
    Delivery? delivery,
    List<MentionRef> mentions = const [],
  }) async {
    final runner = live.commands;
    if (name.trim().isEmpty) {
      reportCommandRejected();
      return false;
    }
    if (sending) return false;
    if (!canSendCommand || runner == null) {
      if (!_disposed) {
        notice = ComposerNotice.commandUnavailable;
        _notify();
      }
      return false;
    }
    sending = true;
    notice = ComposerNotice.none;
    final before = _idsOf<UserInput>();
    _notify();
    try {
      final outcome = await runner.run(
        name: name,
        arguments: arguments,
        delivery: delivery,
        mentions: mentions,
      );
      if (_disposed) return false;
      switch (outcome) {
        case SessionCommandOutcome.accepted:
          _commandsSent.add((
            messages: before,
            outcomes: _idsOf<TurnOutcome>(),
          ));
          _findCommandMessages();
          notice = ComposerNotice.none;
          return true;
        case SessionCommandOutcome.notFound:
          notice = ComposerNotice.commandNotFound;
          return false;
        case SessionCommandOutcome.rejected:
          notice = ComposerNotice.commandRejected;
          return false;
        case SessionCommandOutcome.unavailable:
          notice = ComposerNotice.commandUnavailable;
          return false;
        case SessionCommandOutcome.uncertain:
          notice = ComposerNotice.commandUncertain;
          return false;
        case SessionCommandOutcome.authRequired:
          notice = ComposerNotice.authRequired;
          return false;
        case SessionCommandOutcome.cancelled:
          notice = ComposerNotice.cancelled;
          return false;
      }
    } on Object {
      if (!_disposed) notice = ComposerNotice.commandUncertain;
      return false;
    } finally {
      if (!_disposed) {
        sending = false;
        _notify();
      }
    }
  }

  /// Returns whether the field may be cleared: only once the prompt belongs
  /// to a recorded admitted or uncertain entry. A [fromDraft] false send,
  /// such as a continue, takes nothing from the draft, so a session closed
  /// meanwhile keeps its saved draft even when it reads the same. A
  /// [dictated] prompt goes with the dictation mark (#659), added here alone.
  Future<bool> send(
    String text, {
    List<AttachmentRef> attachments = const [],
    List<MentionRef> mentions = const [],
    Delivery delivery = Delivery.steer,
    CommandId? commandId,
    bool Function()? isCurrent,
    bool fromDraft = true,
    bool dictated = false,
  }) async {
    final outbox = _outbox;
    if (!canSend ||
        outbox == null ||
        (text.trim().isEmpty && attachments.isEmpty)) {
      return false;
    }
    // Only steer and queue are the user's to choose.
    final as = delivery == Delivery.queue ? Delivery.queue : Delivery.steer;
    final prompt = dictated
        ? markDictated(text, mentions)
        : (text: text, mentions: mentions);
    final went = await _submit(
      outbox,
      slashLike(text) ? prompt.text : _instructed(prompt.text),
      as,
      draftText: text,
      attachments: attachments,
      mentions: prompt.mentions,
      fromDraft: fromDraft,
      commandId: commandId,
      isCurrent: isCurrent,
    );
    if (went && dictated && !live.isChild) live.voiceMode?.dictationSent();
    return went;
  }

  /// [text] with what this conversation must still be told about the voice
  /// mode (#667), if anything; a sub-agent's is told nothing.
  String _instructed(String text) {
    final voice = live.voiceMode;
    final due = live.isChild ? null : voice?.pendingFor(session);
    return due == null ? text : withVoiceInstruction(text, due, voice!.l10n());
  }

  /// Tells the agent alone that the voice mode changed, when it must know:
  /// steered into a running turn, or waiting for the next one where the
  /// harness only queues. Never while an undo is staged, which any prompt
  /// would make final. Returns whether it went.
  Future<bool> sendVoiceInstruction() async {
    if (!canSend ||
        live.isChild ||
        (live.turnActions?.state.staged ?? false) ||
        live.voiceMode?.pendingFor(session) == null) {
      return false;
    }
    aside = true;
    try {
      return await send(_instructed(''), fromDraft: false);
    } finally {
      aside = false;
      _notify();
    }
  }

  /// Whether [entry]'s instruction, if it carried one, reached no agent;
  /// [dropped] says nobody will ever know, so the next prompt tells it again
  /// if it still holds. One that no longer does may have arrived, and what
  /// takes its place is due already.
  void _untell(OutboxEntry? entry, {bool dropped = false}) {
    if (entry == null ||
        (entry.state != SubmissionKind.rejected &&
            entry.state != SubmissionKind.cancelled &&
            !(dropped && entry.state == SubmissionKind.uncertain))) {
      return;
    }
    if (splitVoiceInstruction(entry.shownText).instruction case final told?) {
      if (entry.state == SubmissionKind.uncertain &&
          (told == VoiceInstruction.on) != live.voiceMode?.active) {
        return;
      }
      live.voiceMode?.note(session, told, delivered: false);
    }
  }

  /// Sending lasts until the automatic check of an uncertain send ends, so
  /// the text still in the field cannot be sent twice meanwhile. The field
  /// holds [draftText], which is [text] without its dictation mark.
  Future<bool> _submit(
    PromptOutbox outbox,
    String text,
    Delivery as, {
    required String draftText,
    List<AttachmentRef> attachments = const [],
    List<MentionRef> mentions = const [],
    bool fromDraft = true,
    CommandId? commandId,
    bool Function()? isCurrent,
  }) async {
    sending = true;
    notice = ComposerNotice.none;
    // Counted as told from here, so nothing sent meanwhile says it again.
    final voice = live.voiceMode;
    final told = splitVoiceInstruction(text).instruction;
    if (told != null) voice?.note(session, told, delivered: true);
    var went = false;
    final inGrace = live.resumeGrace;
    bool stillAuthorized() {
      if (live.endpointOffline || !(isCurrent?.call() ?? true)) {
        return false;
      }
      if (!inGrace) return true;
      final revert = live.turnActions?.state.revert;
      return !_disposed &&
          _current &&
          identical(outbox, _outbox) &&
          _revertKnown &&
          // A refreshed staged revert has no stable revision. Only a live
          // tap can authorize committing the stage the user can now see.
          revert?.kind.known != RevertKind.staged;
    }

    _notify();
    try {
      // Not current yet: the text stays in the field, read-only as for any
      // send, and the status bar tells the reconnect once the grace ends.
      if (inGrace && (!await _awaitCurrent() || !stillAuthorized())) {
        if (isCurrent?.call() ?? true) _tell(false);
        return false;
      }
      final result = await outbox.submit(
        session: session,
        commandId: commandId ?? _commandIds(),
        draft: PromptDraft(
          text: text,
          attachments: attachments,
          mentions: mentions,
        ),
        delivery: as,
        isCurrent: stillAuthorized,
      );
      if (_disposed) {
        // The session closed meanwhile: a prompt the outbox took must not
        // come back as its draft.
        if (result.entry case final entry?
            when entry.state != SubmissionKind.rejected) {
          went = true;
          if (fromDraft) live.forgetDraft(draftText);
        }
        return false;
      }
      final entry = result.entry;
      // A lease reopened meanwhile shares the ledger: a recorded prompt was
      // still sent, so its text must leave the field.
      final current = identical(outbox, _outbox);
      if (entry == null) {
        notice = submitRefusal(result.refusal);
        if (result.refusal != 'cancelledBeforeSend') _tell(false);
        // Offers the re-read the open-time failure offers.
        if (current && result.refusal == 'unreadable') unreadable = true;
        return false;
      }
      if (entry.state == SubmissionKind.rejected) {
        notice = rejection(entry.reason);
        if (entry.reason != 'cancelledBeforeSend') _tell(false);
        // The field keeps the text, so the ledger need not.
        await outbox.dismiss(session, entry.commandId);
        if (current) await _refresh();
        return false;
      }
      went = true;
      if (_taken(entry.state)) _tell(true);
      if (!current) return _sent(draftText, fromDraft);
      if (entry.state == SubmissionKind.uncertain) {
        notice = ComposerNotice.unconfirmed;
        await _refresh();
        // One check of a fresh uncertain send; later ones are the user's.
        // Decided by the check's own result, not a ledger read that may fail.
        final checked = await _check(entry.commandId);
        _tell(_taken(checked?.state));
        if (checked == null || checked.state == SubmissionKind.uncertain) {
          _unconfirmed.add(entry.commandId);
        }
        if (checked?.state == SubmissionKind.rejected) {
          went = false;
          await outbox.dismiss(session, entry.commandId);
          await _refresh();
          return false;
        }
        return _sent(draftText, fromDraft);
      }
      await _refresh();
      // Tracked once the ledger read holds it, so the page can show it.
      if (inGrace && _entry(entry.commandId) != null) {
        _sentInGrace.add(entry.commandId);
      }
      return _sent(draftText, fromDraft);
    } finally {
      if (told != null && !went) {
        voice?.note(session, told, delivered: false);
      }
      sending = false;
      _notify();
      // Once the caller cleared what it sent, a taken-back text that waited
      // for this send goes back to the field.
      if (_owesTakenBack) unawaited(Future<void>(_restoreTakenBack));
    }
  }

  /// Whether the field may be cleared after a send that went.
  bool _sent(String text, bool fromDraft) {
    // A session closed meanwhile has disposed the draft this would clear;
    // the prompt it sent must not come back as its saved draft.
    if (_disposed) {
      if (fromDraft) live.forgetDraft(text);
      return false;
    }
    return true;
  }

  /// Reads the ledger again, after it could not be read.
  Future<void> reload() => _refresh();

  Future<void> _run(
    CommandId id,
    Future<void> Function(PromptOutbox) op, {
    bool network = true,
  }) async {
    final outbox = _outbox;
    if (outbox == null || (network && live.stopping)) return;
    final source = _entry(id)?.source;
    if (network && source != null && source != OutboxSource.current) {
      notice = source == OutboxSource.changed
          ? ComposerNotice.sourceChanged
          : ComposerNotice.sourceUnknown;
      _notify();
      return;
    }
    if (!busy.add(id)) return;
    _notify();
    try {
      await op(outbox);
    } finally {
      busy.remove(id);
    }
    if (_disposed || !identical(outbox, _outbox)) return;
    await _refresh();
  }

  /// Reads the server for this entry; an unconfirmed send may be posted
  /// again under its own id, an unsettled cancel never is.
  Future<void> checkAgain(CommandId id) => _check(id);

  Future<OutboxEntry?> _check(CommandId id) async {
    OutboxEntry? checked;
    await _run(id, (outbox) async {
      final result = await outbox.reconcile(session, id);
      checked = result.entry;
      _noteCheck(result);
    });
    return checked;
  }

  void _noteCheck(OutboxReconciliation result) {
    final entry = result.entry;
    _untell(entry);
    if (entry != null &&
        entry.state != SubmissionKind.uncertain &&
        _unconfirmed.remove(entry.commandId) &&
        _taken(entry.state)) {
      _tell(true);
    }
    notice = switch (entry?.state) {
      null => mutationRefusal(result.refusal),
      SubmissionKind.uncertain => ComposerNotice.unconfirmed,
      SubmissionKind.rejected => rejection(entry!.reason),
      // The text back in the field says it.
      SubmissionKind.cancelled when entry!.takenBack => ComposerNotice.none,
      SubmissionKind.cancelled => ComposerNotice.cancelled,
      SubmissionKind.delivered when entry!.fence == CancellationFence.settled =>
        ComposerNotice.deliveredFirst,
      _ when openFence(entry!.fence) => ComposerNotice.cancelPending,
      _ => ComposerNotice.none,
    };
  }

  Future<void> cancel(CommandId id) => _cancel(id, takeBack: false);

  /// Cancels a waiting prompt so the user can edit it (#486). The ledger
  /// records the request, so its text goes to the draft once the harness no
  /// longer holds it, now or after a later check, even in a session opened
  /// again; never while it may still be delivered, so it is neither sent nor
  /// copied twice, nor lost. Returns whether it was cancelled now. Only a
  /// prompt the harness still holds untouched, of a harness that cancels,
  /// and never during a send.
  Future<bool> takeBack(CommandId id) {
    final entry = _entry(id);
    if (!cancelsPending || sending || entry == null || !canCancel(entry)) {
      return Future.value(false);
    }
    return _cancel(id, takeBack: true);
  }

  Future<bool> _cancel(CommandId id, {required bool takeBack}) async {
    if (_entry(id)?.forwarded == true) return false;
    var cancelled = false;
    await _run(id, (outbox) async {
      final result = await outbox.cancel(session, id, takeBack: takeBack);
      final entry = result.entry;
      _untell(entry);
      cancelled = entry?.state == SubmissionKind.cancelled;
      notice = switch (entry?.state) {
        null => mutationRefusal(result.refusal),
        // The text back in the field says it.
        SubmissionKind.cancelled when takeBack => ComposerNotice.none,
        SubmissionKind.cancelled => ComposerNotice.cancelled,
        SubmissionKind.delivered => ComposerNotice.deliveredFirst,
        _ when openFence(entry!.fence) => ComposerNotice.cancelPending,
        _ => ComposerNotice.changeFailed,
      };
    });
    return cancelled;
  }

  Future<void> switchDelivery(CommandId id, Delivery target) {
    if (_entry(id)?.forwarded == true) return Future.value();
    return _run(id, (outbox) async {
      final result = await outbox.switchDelivery(session, id, target);
      final entry = result.entry;
      notice = switch (entry?.state) {
        null => mutationRefusal(result.refusal),
        SubmissionKind.delivered => ComposerNotice.switchNotApplied,
        SubmissionKind.cancelled => ComposerNotice.cancelled,
        SubmissionKind.admitted
            when entry!.delivery == target && entry.reason == null =>
          ComposerNotice.switched,
        _
            when entry!.reason == 'switchNotApplied' ||
                entry.reason == 'ConflictError' =>
          ComposerNotice.switchNotApplied,
        _ => ComposerNotice.changeFailed,
      };
    });
  }

  /// A new command with the recorded text: the old one is forgotten first,
  /// so it is never posted again, and this may duplicate the prompt. Returns
  /// the text when the new send did not take it, for the empty field.
  Future<String?> sendAgain(CommandId id) async {
    final outbox = _outbox;
    final old = _entry(id);
    if (!canSend ||
        outbox == null ||
        old == null ||
        old.forwarded ||
        !busy.add(id)) {
      return null;
    }
    // Sending from the start: the field stays untouched until the text is
    // either taken or handed back.
    sending = true;
    _notify();
    try {
      final forgotten = await outbox.dismiss(session, id);
      if (_disposed) return null;
      if (!forgotten) {
        notice = ComposerNotice.notSaved;
        await _refresh();
        return null;
      }
      _untell(old, dropped: true);
      // Forgotten from a lease that was reopened meanwhile: never sent.
      if (!identical(outbox, _outbox)) return old.shownText;
      final split = splitDictated(old.shownText, old.mentions);
      // What the voice mode must say now, not what it said then.
      final text = _instructed(splitVoiceInstruction(old.shownText).text);
      if (text.trim().isEmpty && old.attachments.isEmpty) return null;
      final sent = await _submit(
        outbox,
        text,
        old.delivery,
        draftText: split.text,
        attachments: old.attachments,
        mentions: old.mentions,
      );
      if (!sent && !_disposed) {
        if (old.attachments.isNotEmpty) {
          unawaited(live.attachments.restoreFromRefs(old.attachments));
        }
        if (split.mentions.isNotEmpty && live.draft.text.isEmpty) {
          restoreDraftMentions(split.mentions);
        }
      }
      return sent || _disposed ? null : old.shownText;
    } finally {
      busy.remove(id);
      sending = false;
      _notify();
      if (_owesTakenBack) unawaited(Future<void>(_restoreTakenBack));
    }
  }

  Future<void> discard(CommandId id) => _run(id, (outbox) async {
    final entry = _entry(id);
    if (await outbox.dismiss(session, id)) {
      _untell(entry, dropped: true);
    } else {
      notice = ComposerNotice.notSaved;
    }
  }, network: false);

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    final wait = _graceWait;
    if (wait != null && !wait.isCompleted) wait.complete();
    live.removeListener(_liveChanged);
    outcomes.dispose();
    super.dispose();
  }
}

ComposerNotice submitRefusal(String? reason) => switch (reason) {
  'sourceChanged' => ComposerNotice.sourceChanged,
  'sourceUnknown' => ComposerNotice.sourceUnknown,
  'cancelledBeforeSend' => ComposerNotice.cancelled,
  'unreadable' => ComposerNotice.unreadable,
  'notPersisted' => ComposerNotice.notSaved,
  'full' => ComposerNotice.full,
  'permissionsUnsettled' => ComposerNotice.permissionsUnsettled,
  'versionChanged' || 'unverifiedVersion' => ComposerNotice.versionChanged,
  'attachmentTooLarge' || 'tooLarge' => ComposerNotice.attachmentTooLarge,
  'attachmentMissing' => ComposerNotice.attachmentMissing,
  'unsupportedAttachment' => ComposerNotice.unsupportedAttachment,
  'uploadFailed' => ComposerNotice.uploadFailed,
  'uploadUnavailable' => ComposerNotice.uploadUnavailable,
  'authenticationRequired' ||
  'UnauthorizedError' => ComposerNotice.authRequired,
  'rateLimited' || 'RateLimited' => ComposerNotice.rateLimited,
  _ => ComposerNotice.unavailable,
};

ComposerNotice rejection(String? reason) => switch (reason) {
  'sourceChanged' => ComposerNotice.sourceChanged,
  'sourceUnknown' => ComposerNotice.sourceUnknown,
  'cancelledBeforeSend' => ComposerNotice.cancelled,
  'permissionsUnsettled' => ComposerNotice.permissionsUnsettled,
  'attachmentTooLarge' || 'tooLarge' => ComposerNotice.attachmentTooLarge,
  'ConflictError' => ComposerNotice.conflict,
  'PromptIdentityOccupied' ||
  'identityOccupied' => ComposerNotice.identityOccupied,
  'UnauthorizedError' => ComposerNotice.authRequired,
  'RateLimited' => ComposerNotice.rateLimited,
  'NotFoundError' || 'SessionNotFoundError' => ComposerNotice.sessionGone,
  'LocationNotFoundError' => ComposerNotice.folderMissing,
  _ => ComposerNotice.rejected,
};

ComposerNotice mutationRefusal(String? reason) => switch (reason) {
  'sourceChanged' => ComposerNotice.sourceChanged,
  'sourceUnknown' => ComposerNotice.sourceUnknown,
  'versionChanged' => ComposerNotice.versionChanged,
  'identityOccupied' => ComposerNotice.identityOccupied,
  'notPersisted' => ComposerNotice.notSaved,
  'unreadable' => ComposerNotice.unreadable,
  'permissionsUnsettled' => ComposerNotice.permissionsUnsettled,
  'cancellationFence' => ComposerNotice.cancelPending,
  _ => ComposerNotice.changeFailed,
};
