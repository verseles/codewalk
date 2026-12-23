import 'package:codewalk_core/codewalk_core.dart';

import '../../../shared/sessions/session_turn_actions.dart';
import 'claude_slot.dart';

/// Undo of files and compaction on one Claude Code session. Undo calls
/// `rewind_files` at the user message's checkpoint, keeping the conversation;
/// compaction sends `/compact` as a prompt, and redo has no equivalent.
final class ClaudeTurnPort implements SessionTurnActionPort {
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
  );

  @override
  SessionTurnUnavailable? unavailable(SessionTurnAction action) {
    if (action == SessionTurnAction.redoNext ||
        action == SessionTurnAction.redoAll) {
      return SessionTurnUnavailable.noRevert;
    }
    if (!_open() || !_slot.isLive(_ref)) return SessionTurnUnavailable.offline;
    if (action == SessionTurnAction.undo && !_slot.sessions.isAttached(_ref)) {
      return SessionTurnUnavailable.offline;
    }
    if (_pending ||
        (action == SessionTurnAction.compact &&
            _slot.compacting.contains(_ref))) {
      return SessionTurnUnavailable.pending;
    }
    final state = _slot.sessions.store.peek(_ref);
    if (state == null) return SessionTurnUnavailable.offline;
    if (!_slot.canSend(_ref)) return SessionTurnUnavailable.busy;
    if (state.execution?.kind.known != ExecutionKind.idle ||
        state.pending.isNotEmpty) {
      return SessionTurnUnavailable.busy;
    }
    if (action == SessionTurnAction.undo) {
      if (state.work.any(
        (item) => switch (item.status.known) {
          WorkStatus.queued || WorkStatus.running || WorkStatus.waiting => true,
          _ => false,
        },
      )) {
        return SessionTurnUnavailable.busy;
      }
      if (!state.timeline.whereType<UserInput>().any(
        (item) => item.confirmed,
      )) {
        return SessionTurnUnavailable.targetUnknown;
      }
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
      receipt = await _slot.sessions.rewindFiles(_ref, id, boundary);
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

  static const _none = SessionTurnResult(
    unavailable: SessionTurnUnavailable.noRevert,
  );
  @override
  Future<SessionTurnResult> redoNext({required CommandId id}) async => _none;
  @override
  Future<SessionTurnResult> redoAll({required CommandId id}) async => _none;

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
