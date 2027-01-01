import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/foundation.dart' show listEquals;

import '../../shared/media/attachment_sniff.dart' show maxComposerAttachments;
import '../../shared/sessions/dictation_mark.dart';
import '../../shared/sessions/prompt_outbox.dart';
import '../../shared/sessions/session_attachments.dart';
import '../../shared/sessions/session_live_source.dart';
import '../../shared/sessions/session_stop.dart';
import '../../shared/sessions/session_turn_actions.dart';
import 'message_forward_attachments.dart';
import 'session_live_controller.dart';

/// The user's last prompt when nothing answered it (#682), or null.
///
/// After it there may be only reasoning, blank text, the harness's own notes
/// and, once its turn [ended], how it ended: interrupted. Nothing else may be
/// in the same turn either, another prompt least of all, because a harness may
/// cut the whole of it. Where the harness tells no turns, an answer, a tool or
/// a prompt with no end of turn before this one means that it joined a run
/// under way. Whatever is unknown counts as an answer.
UserInput? stoppedPrompt(SessionState? state, {required bool ended}) {
  if (state == null || state.pending.isNotEmpty) return null;
  final items = state.timeline;
  final at = items.lastIndexWhere((item) => item is UserInput);
  if (at < 0) return null;
  final prompt = items[at] as UserInput;
  if (!prompt.confirmed ||
      prompt.automatic ||
      prompt.meta.source.harness != state.ref.harnessRef) {
    return null;
  }
  final message = prompt.meta.anchor?.message;
  bool silent(TimelineItem item) => switch (item) {
    UserInput() => false,
    // What belongs to the prompt itself, such as its context.
    _ when message != null && item.meta.anchor?.message == message => true,
    Reasoning() => true,
    AssistantText(:final text) => text.trim().isEmpty,
    Notice(:final kind) => const {
      NoticeKind.system,
      NoticeKind.selectionChanged,
      NoticeKind.skillActivated,
      NoticeKind.interruption,
    }.contains(kind.known),
    _ => false,
  };

  var interrupted = false;
  for (final item in items.skip(at + 1)) {
    if (item is TurnOutcome) {
      if (!ended || item.kind.known != OutcomeKind.interrupted) return null;
      interrupted = true;
    } else if (!silent(item)) {
      return null;
    }
  }
  if (ended && !interrupted) return null;

  final before = items.take(at);
  if (prompt.turnId case final turn?) {
    final alone = before.every((item) => item.turnId != turn || silent(item));
    return alone ? prompt : null;
  }
  for (final item in before.toList().reversed) {
    switch (item) {
      case TurnOutcome():
        return prompt;
      case UserInput() || ToolCall():
        return null;
      case AssistantText(:final text) when text.trim().isNotEmpty:
        return null;
      default:
    }
  }
  // The start of the conversation, or of what is loaded of it.
  return state.hasMoreHistory ? null : prompt;
}

/// Gives a prompt stopped before its answer back to the field (#682): text and
/// attachments, and, where the harness can cut the conversation without
/// touching files, the message leaves it.
///
/// Only for a Stop pressed here, once it took effect, and only into a free
/// field. The message goes last: it is cut once this device saved all of it,
/// and any doubt leaves it in the conversation. Nothing is ever sent.
final class SessionStoppedPrompt {
  SessionStoppedPrompt(
    this._live, {
    required CommandId Function() commandIds,
    required void Function() changed,
  }) : _commandIds = commandIds,
       _changed = changed;

  /// How long after the press a prompt may still come back.
  static const window = Duration(seconds: 30);

  final SessionLiveController _live;
  final CommandId Function() _commandIds;
  final void Function() _changed;

  ItemId? _prompt;
  bool Function()? _free;
  DateTime? _pressedAt;
  bool _idle = false;

  /// Whether a prompt is on its way back: nothing is sent meanwhile, since the
  /// field holds a message the harness still has.
  bool get givingBack => _givingBack;
  bool _givingBack = false;

  /// The user stopped the run; [free] tells, now and later, whether the field
  /// can take the prompt. Without it nothing comes back.
  void pressed(bool Function()? free) {
    forget();
    // A sub-conversation's prompts are its parent's.
    if (free == null || _live.isChild || !free()) return;
    final prompt = stoppedPrompt(_live.state, ended: false);
    if (prompt == null) return;
    _prompt = prompt.id;
    _free = free;
    _pressedAt = _live.clock();
  }

  void forget() {
    _prompt = null;
    _free = null;
    _pressedAt = null;
    _idle = false;
  }

  /// Something changed in the session: the stop may have taken effect.
  void consider() {
    final id = _prompt;
    if (id == null) return;
    if (_live.clock().difference(_pressedAt!) > window) return forget();
    switch (_live.stopState.phase) {
      case SessionStopPhase.refused || SessionStopPhase.unconfirmed:
        return forget();
      case SessionStopPhase.requesting || SessionStopPhase.requested:
        return;
      case SessionStopPhase.ready || SessionStopPhase.idle:
    }
    final state = _live.state;
    if (state == null ||
        _live.opening ||
        _live.phase != SessionLivePhase.live ||
        (_live.view?.stale ?? true)) {
      return;
    }
    if (state.execution?.kind.known != ExecutionKind.idle) {
      // Another run began.
      if (_idle) forget();
      return;
    }
    _idle = true;
    // How the turn ended may come after the end itself.
    final at = state.timeline.lastIndexWhere((item) => item.id == id);
    if (at >= 0 && !state.timeline.skip(at).any((i) => i is TurnOutcome)) {
      return;
    }
    final free = _free!;
    forget();
    final prompt = stoppedPrompt(state, ended: true);
    if (prompt?.id == id) unawaited(_giveBack(prompt!, free));
  }

  Future<void> _giveBack(UserInput prompt, bool Function() free) async {
    final live = _live;
    final composer = live.composer;
    final sent = composer.sentEntry(prompt.id);
    final (:dictated, :text, :mentions) = splitDictated(
      sent?.shownText ?? prompt.text,
      sent?.mentions ?? prompt.mentions,
    );
    final blobs = live.attachmentStaging?.blobs;
    final owner = 'stopped:${live.session.storageKey}:${prompt.id.value}';
    bool last() =>
        !live.disposed &&
        live.phase == SessionLivePhase.live &&
        !(live.view?.stale ?? true) &&
        !composer.sentUnshownAfter(prompt) &&
        stoppedPrompt(live.state, ended: true)?.id == prompt.id;
    try {
      final all = await _attachments(prompt, sent, blobs, owner);
      final refs = all ?? const <AttachmentRef>[];
      if (text.trim().isEmpty && refs.isEmpty || !last() || !free()) return;
      final draft = live.draft;
      _hold(true);
      // Spaces alone are no draft.
      if (draft.text.isNotEmpty) draft.clear();
      live.takeBackDraft(text, restoredAttachments: refs, dictated: dictated);
      composer.restoreDraftMentions(mentions);
      final saved = await _saved(text);
      bool untouched() =>
          draft.text == text &&
          listEquals(
            [for (final item in live.attachments.items) item.id],
            [for (final ref in refs) ref.id],
          );
      if (!saved || all == null || !last() || !untouched()) return;
      final port = live.turnActions;
      // Over a cut already staged, a harness may put that cut's files back.
      if (port is! SessionConversationRevert || port!.state.staged) return;
      final result = await (port as SessionConversationRevert)
          .stageConversation(prompt.id, id: _commandIds());
      // A cut that Redo can bring back takes the text away with it; without
      // one the text is a draft like any other.
      if (result.applied &&
          !live.disposed &&
          untouched() &&
          (live.turnActions?.state.staged ?? false)) {
        live.turn.adoptRestored(text, live.attachments.items);
      }
    } on Object {
      // The message stays, and so does whatever reached the field.
    } finally {
      try {
        await blobs?.unpin(owner);
      } on Object {
        // Only keeps bytes a little longer.
      }
      _hold(false);
    }
  }

  void _hold(bool value) {
    if (_givingBack == value) return;
    _givingBack = value;
    _changed();
  }

  /// Whether [text], and the attachments with it, are this session's draft on
  /// this device; never where drafts are not kept.
  Future<bool> _saved(String text) async {
    final drafts = _live.drafts;
    if (drafts == null || !await _live.saveDraft()) return false;
    final saved = await drafts.readDraft(_live.session, shown: false);
    return (saved?.text ?? '') == text;
  }

  /// The attachments of [prompt] as this device holds them, from what it sent
  /// or else read back; null when any of them cannot come back.
  Future<List<AttachmentRef>?> _attachments(
    UserInput prompt,
    OutboxEntry? sent,
    AttachmentBlobRepository? blobs,
    String owner,
  ) async {
    if (sent != null && await _held(sent.attachments, blobs)) {
      return sent.attachments;
    }
    if (sent != null && sent.attachments.length != prompt.attachments.length) {
      return null;
    }
    final read = await prepareForwardAttachments(
      items: [prompt],
      facet: _live.attachmentFacet,
      blobs: blobs,
      pinOwner: owner,
    );
    return read.omitted == 0 && await _held(read.refs, blobs)
        ? read.refs
        : null;
  }

  static Future<bool> _held(
    List<AttachmentRef> refs,
    AttachmentBlobRepository? blobs,
  ) async {
    if (refs.length > maxComposerAttachments ||
        {for (final ref in refs) ref.id}.length != refs.length) {
      return false;
    }
    for (final ref in refs) {
      final staged = StagedAttachment.fromAttachmentRef(ref);
      if (staged == null) return false;
      if (staged.sha256 case final digest?) {
        if (await blobs?.byteSizeOf(digest) == null) return false;
      }
    }
    return true;
  }
}
