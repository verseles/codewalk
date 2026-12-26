import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_claude/harness_claude.dart' show ClaudeCut;

import '../../../shared/sessions/session_turn_actions.dart';
import 'claude_slot.dart';

/// Undo and compaction on one Claude Code session. Undo calls `rewind_files`
/// at the user message's checkpoint, for good, and leaves the message out of
/// the conversation from the next prompt on (#724): until then redo brings it
/// back, without the files. Compaction sends `/compact` as a prompt.
final class ClaudeTurnPort
    implements
        SessionTurnActionPort,
        SessionConversationRevert,
        SessionFilesUndo {
  ClaudeTurnPort(this._slot, this._ref, this._open);
  final ClaudeSlot _slot;
  final SessionRef _ref;
  final bool Function() _open;

  bool get _pending => _slot.turnActions.contains(_ref);

  @override
  SessionTurnState get state => SessionTurnState(
    phase: _pending ? SessionTurnPhase.pending : SessionTurnPhase.idle,
    compacting: _slot.compacting.contains(_ref),
    filesOnly: true,
    revert: switch (_cut) {
      final cut? => RevertState(
        kind: const OpenValue.known(RevertKind.staged),
        boundary: cut.point.boundary,
        anchor: cut.anchor,
      ),
      // The cut is this app's own, so having none is known, also offline.
      null => const RevertState(kind: OpenValue.known(RevertKind.none)),
    },
  );

  ClaudeCut? get _cut => _slot.data.cuts[_ref];

  /// The prompts of the conversation on the screen, oldest first.
  List<UserInput> get _prompts =>
      confirmedSessionTurns(_slot.sessions.store.peek(_ref));

  /// The first message stays: Claude Code has nothing to resume at before it.
  @override
  bool cutsConversation(ItemId target) {
    final state = _slot.sessions.store.peek(_ref);
    final timeline = state?.timeline ?? const <TimelineItem>[];
    // Nor what a compaction already summed up.
    if (timeline
        .skipWhile((item) => item.id != target)
        .any(
          (item) => item is Notice && item.kind.known == NoticeKind.compaction,
        )) {
      return false;
    }
    final at = _prompts.indexWhere((item) => item.id == target);
    return at > 0 || at == 0 && state!.nextHistoryCursor != null;
  }

  @override
  SessionTurnUnavailable? unavailable(SessionTurnAction action) {
    final redo =
        action == SessionTurnAction.redoNext ||
        action == SessionTurnAction.redoAll;
    if (redo && _cut == null) return SessionTurnUnavailable.noRevert;
    if (action == SessionTurnAction.compact && _cut != null) {
      return SessionTurnUnavailable.revertStaged;
    }
    if (_idleReason(action) case final reason?) return reason;
    if (_pending ||
        (action == SessionTurnAction.compact &&
            _slot.compacting.contains(_ref))) {
      return SessionTurnUnavailable.pending;
    }
    if (action == SessionTurnAction.undo && _prompts.isEmpty) {
      return SessionTurnUnavailable.targetUnknown;
    }
    return null;
  }

  /// Why nothing can change now, whatever [action] is, except for one under
  /// way.
  SessionTurnUnavailable? _idleReason([SessionTurnAction? action]) {
    if (!_open() || !_slot.isLive(_ref)) return SessionTurnUnavailable.offline;
    // The files are put back by the run that has their checkpoints.
    if (action == SessionTurnAction.undo && !_slot.sessions.isAttached(_ref)) {
      return SessionTurnUnavailable.offline;
    }
    final state = _slot.sessions.store.peek(_ref);
    if (state == null) return SessionTurnUnavailable.offline;
    if (!_slot.canSend(_ref) || _slot.sessions.isSending(_ref)) {
      return SessionTurnUnavailable.busy;
    }
    if (state.execution?.kind.known != ExecutionKind.idle ||
        state.pending.isNotEmpty) {
      return SessionTurnUnavailable.busy;
    }
    if (action != SessionTurnAction.compact &&
        state.work.any(
          (item) => switch (item.status.known) {
            WorkStatus.queued ||
            WorkStatus.running ||
            WorkStatus.waiting => true,
            _ => false,
          },
        )) {
      return SessionTurnUnavailable.busy;
    }
    return null;
  }

  @override
  Future<SessionTurnResult> stage(
    ItemId boundary, {
    required CommandId id,
  }) async {
    if (unavailable(SessionTurnAction.undo) case final reason?) {
      return SessionTurnResult(unavailable: reason);
    }
    final state = _slot.sessions.store.peek(_ref);
    if (state == null ||
        !state.timeline.whereType<UserInput>().any(
          (item) => item.id == boundary && item.confirmed,
        )) {
      return const SessionTurnResult(
        unavailable: SessionTurnUnavailable.targetUnknown,
      );
    }
    _slot.turnActions.add(_ref);
    _slot.publish(_ref);
    CommandReceipt? receipt;
    try {
      final point = cutsConversation(boundary)
          ? await _slot.sessions.findCut(_ref, boundary)
          : null;
      // What was asked of the user is done whole or not at all.
      if (point == null && cutsConversation(boundary)) {
        return const SessionTurnResult(
          unavailable: SessionTurnUnavailable.targetUnknown,
        );
      }
      receipt = await _slot.sessions.rewindFiles(_ref, id, boundary);
      final done =
          receipt.state.known == ReceiptState.accepted ||
          receipt.state.known == ReceiptState.duplicate;
      if (done && point != null) await _slot.sessions.stageCut(_ref, point);
    } on Object {
      // A dropped transport cannot confirm the restore.
    } finally {
      _slot.turnActions.remove(_ref);
      if (!_slot.closed) _slot.publish(_ref);
    }
    final known = receipt?.state.known;
    return SessionTurnResult(
      receipt: receipt,
      applied:
          known == ReceiptState.accepted || known == ReceiptState.duplicate,
      unavailable: claudeTurnReceiptUnavailable(
        receipt,
        SessionTurnAction.undo,
      ),
    );
  }

  @override
  Future<SessionTurnResult> compact({required CommandId id}) async {
    if (unavailable(SessionTurnAction.compact) case final reason?) {
      return SessionTurnResult(unavailable: reason);
    }
    _slot.turnActions.add(_ref);
    _slot.beginCompacting(_ref, id);
    _slot.publish(_ref);
    CommandReceipt? receipt;
    try {
      receipt = await _slot.sessions.send(_ref, id, text: '/compact');
    } on Object {
      // A dropped transport cannot confirm the request.
    } finally {
      _slot.turnActions.remove(_ref);
      final known = receipt?.state.known;
      if (known != ReceiptState.accepted && known != ReceiptState.duplicate) {
        _slot.endCompacting(_ref);
      }
      if (!_slot.closed) {
        // Its run may have ended while the request was on its way.
        _slot.settleCompacting(_ref);
        _slot.publish(_ref);
      }
    }
    final known = receipt?.state.known;
    return SessionTurnResult(
      receipt: receipt,
      applied:
          known == ReceiptState.accepted || known == ReceiptState.duplicate,
      unavailable: claudeTurnReceiptUnavailable(
        receipt,
        SessionTurnAction.compact,
      ),
    );
  }

  /// Leaves only the conversation without [boundary]; files stay as they are.
  @override
  Future<SessionTurnResult> stageConversation(
    ItemId boundary, {
    required CommandId id,
  }) => _turn(() async {
    if (_prompts.lastOrNull?.id != boundary) {
      return const SessionTurnResult(
        unavailable: SessionTurnUnavailable.targetUnknown,
      );
    }
    final point = await _slot.sessions.findCut(_ref, boundary);
    if (point == null ||
        point.dropped.length != 1 ||
        !await _slot.sessions.stageCut(_ref, point)) {
      return const SessionTurnResult(
        unavailable: SessionTurnUnavailable.targetUnknown,
      );
    }
    return const SessionTurnResult(applied: true);
  });

  /// Runs [work] as the only action on the turns of this conversation.
  Future<SessionTurnResult> _turn(
    Future<SessionTurnResult> Function() work,
  ) async {
    if (_pending) {
      return const SessionTurnResult(
        unavailable: SessionTurnUnavailable.pending,
      );
    }
    final reason = _idleReason();
    if (reason != null) return SessionTurnResult(unavailable: reason);
    _slot.turnActions.add(_ref);
    _slot.publish(_ref);
    try {
      return await work();
    } on Object {
      return const SessionTurnResult(
        unavailable: SessionTurnUnavailable.offline,
      );
    } finally {
      _slot.turnActions.remove(_ref);
      if (!_slot.closed) _slot.publish(_ref);
    }
  }

  /// Brings the next prompt back into the conversation; files stay as undo
  /// left them.
  @override
  Future<SessionTurnResult> redoNext({required CommandId id}) {
    final cut = _cut;
    if (cut == null) return Future.value(_none);
    final dropped = cut.point.dropped;
    if (dropped.length < 2) return redoAll(id: id);
    return _turn(() async {
      final point = await _slot.sessions.findCut(_ref, dropped[1]);
      if (point == null || !await _slot.sessions.stageCut(_ref, point)) {
        return const SessionTurnResult(
          unavailable: SessionTurnUnavailable.targetUnknown,
        );
      }
      return SessionTurnResult(
        applied: true,
        restored: _prompts.where((item) => item.id == dropped[1]).firstOrNull,
      );
    });
  }

  @override
  Future<SessionTurnResult> redoAll({required CommandId id}) {
    if (_cut == null) return Future.value(_none);
    return _turn(() async {
      if (!await _slot.sessions.dropCut(_ref)) {
        return const SessionTurnResult(
          unavailable: SessionTurnUnavailable.busy,
        );
      }
      return const SessionTurnResult(applied: true, cleared: true);
    });
  }

  static const _none = SessionTurnResult(
    unavailable: SessionTurnUnavailable.noRevert,
  );

  @override
  Future<void> refresh() => _slot.sessions.refresh(_ref);
}

/// Maps a receipt to the turn refusal to show. Rewind checkpoint errors keep
/// [SessionTurnUnavailable.targetUnknown]; a compact send refusal is an
/// offline or busy condition, never "nothing to undo".
SessionTurnUnavailable? claudeTurnReceiptUnavailable(
  CommandReceipt? receipt,
  SessionTurnAction action,
) {
  if (receipt == null) return SessionTurnUnavailable.offline;
  final compact = action == SessionTurnAction.compact;
  switch (receipt.state.known) {
    case ReceiptState.accepted:
    case ReceiptState.duplicate:
      return null;
    case ReceiptState.rejected:
      return switch (receipt.error?.rawType) {
        'sessionBusy' => SessionTurnUnavailable.busy,
        'launchFailed' when compact => SessionTurnUnavailable.offline,
        'invalidSelection' when compact => SessionTurnUnavailable.busy,
        _ when compact => SessionTurnUnavailable.offline,
        _ => SessionTurnUnavailable.targetUnknown,
      };
    case ReceiptState.unavailable:
      return switch (receipt.reason) {
        'sessionBusy' => SessionTurnUnavailable.busy,
        'checkpointUnavailable' || 'invalidCheckpoint' when !compact =>
          SessionTurnUnavailable.targetUnknown,
        _ => SessionTurnUnavailable.offline,
      };
    case ReceiptState.uncertain:
    case ReceiptState.unknown:
    case null:
      return SessionTurnUnavailable.unconfirmed;
  }
}
