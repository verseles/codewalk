import 'package:codewalk_core/codewalk_core.dart';

import '../../shared/sessions/session_live_source.dart';

enum SessionExecutionNotice { interrupted, unconfirmed }

/// What one live lease saw its session's execution do, so the page can tell
/// a run was interrupted or ended unconfirmed. A local observation, never an
/// execution outcome or permission to resume.
final class SessionExecutionObserver {
  bool _observedExecution = false;
  ItemId? _observedOutcome;
  ExecutionOutcome? _observedResult;
  String? _observedGeneration;
  ItemId? _noticePrompt;
  SessionExecutionNotice? _executionNotice;

  /// Whether the server reported a step interruption after the last turn
  /// outcome in [state]; [sincePrompt] keeps an earlier prompt's
  /// interruption from standing for the latest prompt's run.
  static bool interruptedStep(SessionState? state, {bool sincePrompt = false}) {
    for (final item in (state?.timeline ?? const <TimelineItem>[]).reversed) {
      if (item is TurnOutcome || (sincePrompt && item is UserInput)) {
        return false;
      }
      if (item is Notice && item.kind.known == NoticeKind.interruption) {
        return true;
      }
    }
    return false;
  }

  /// The notice for [state]'s latest prompt, if one was observed for it.
  SessionExecutionNotice? noticeFor(SessionState? state) {
    if (interruptedStep(state, sincePrompt: true) ||
        state?.execution?.kind.known ==
            ExecutionKind.interruptedPendingResume) {
      return null;
    }
    final prompt = state?.timeline.whereType<UserInput>().lastOrNull?.id;
    return prompt == _noticePrompt ? _executionNotice : null;
  }

  void observe(SessionLiveView next) {
    final current = next.state;
    if (current == null || next.phase != SessionLivePhase.live || next.stale) {
      return;
    }
    final kind = current.execution?.kind.known;
    final result = current.execution?.lastOutcome;
    final outcome = current.timeline.whereType<TurnOutcome>().lastOrNull?.id;
    final prompt = current.timeline.whereType<UserInput>().lastOrNull?.id;
    void observe() {
      _observedOutcome = outcome;
      _observedResult = result;
      _observedGeneration = current.hydrationGeneration;
    }

    if (kind == ExecutionKind.interruptedPendingResume) {
      if (!_observedExecution) observe();
      _observedExecution = true;
      _executionNotice = SessionExecutionNotice.interrupted;
      _noticePrompt = prompt;
    } else if (kind != null &&
        kind != ExecutionKind.unknown &&
        kind != ExecutionKind.idle) {
      _observedExecution = true;
      observe();
      _executionNotice = null;
    } else if (kind == ExecutionKind.idle) {
      // A new outcome item, or a new last outcome reported in the same
      // hydration: a re-read rebuilds the last outcome without proving it is
      // this run's.
      final settled =
          (outcome != null && outcome != _observedOutcome) ||
          (current.hydrationGeneration == _observedGeneration &&
              !identical(result, _observedResult));
      if (settled) {
        _executionNotice = null;
      } else if (_observedExecution && _executionNotice == null) {
        _executionNotice = SessionExecutionNotice.unconfirmed;
        _noticePrompt = prompt;
      }
      _observedExecution = false;
      observe();
    }
  }

  /// Forgets what a previous lease saw.
  void reset() {
    _observedExecution = false;
    _observedOutcome = null;
    _observedResult = null;
    _observedGeneration = null;
    _executionNotice = null;
    _noticePrompt = null;
  }
}
