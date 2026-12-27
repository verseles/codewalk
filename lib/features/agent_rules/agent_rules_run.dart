import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/foundation.dart' show listEquals;

import '../../shared/agent/agent_instructions.dart';
import '../../shared/sessions/session_live_source.dart';
import '../sessions/message_forward.dart';

enum AgentRulesProgress { running, needsAnswer, done, failed, unknown }

/// Sends the request to one conversation, once, and follows its turn to the
/// end (#744), while the user stays where they are.
///
/// Its lease counts as a screen on the conversation, so the user's own Allow
/// all answers there as it would if they were looking: without one, a run
/// could wait for an answer nobody knows of. It never changes that mode.
final class AgentRulesRun {
  AgentRulesRun({
    required this.session,
    required this.open,
    required this.changed,
    this.settleAfter = const Duration(seconds: 3),
  });

  final SessionRef session;
  final Future<SessionLiveHandle> Function({required bool watching}) open;
  final void Function(AgentRulesProgress progress) changed;

  /// How long an idle conversation is given for its last text to arrive.
  final Duration settleAfter;

  /// How long one whose turn was not seen is given to begin it.
  static const unseenAfter = Duration(seconds: 30);

  /// How long a connection that does not come back, or a prompt that stays
  /// in the queue, is waited for.
  static const lostAfter = Duration(minutes: 5);

  AgentRulesProgress _progress = AgentRulesProgress.running;
  SessionLiveHandle? _lease;
  StreamSubscription<SessionLiveView>? _updates;
  MessageForwardRun? _send;
  Timer? _settling;
  Duration? _wait;
  List<TimelineItem>? _seen;
  Timer? _asking;
  bool _started = false;
  bool _closed = false;

  /// Sends [text]; anything that fails before the post is a failure, and
  /// anything after it a doubt, never a second send.
  Future<void> send(String text, String title) async {
    if (!await _follow()) return _end(AgentRulesProgress.failed);
    final send = _send = MessageForwardRun(
      text: text,
      forwarded: false,
      targets: [
        SessionSummary(
          info: SessionInfo(
            ref: session,
            title: title,
            ownership: const OwnershipInfo.unknown(reason: 'just created'),
          ),
          updatedAt: DateTime.now().toUtc(),
        ),
      ],
      open: (_) => open(watching: false),
      available: (_) => !_closed,
      // A harness may still be starting for the new conversation.
      readyTimeout: const Duration(seconds: 60),
    );
    await send.run();
    if (_closed) return;
    switch (send.targets.single.status) {
      case ForwardStatus.queued ||
          ForwardStatus.sent ||
          ForwardStatus.unconfirmed:
        break;
      default:
        return _end(AgentRulesProgress.failed);
    }
    _watch();
  }

  /// Reads the result of a run of an earlier start of the app.
  Future<void> resume() async {
    if (!await _follow()) return _end(AgentRulesProgress.unknown);
    _started = true;
    _watch();
  }

  Future<bool> _follow() async {
    try {
      final lease = await open(watching: true);
      if (_closed) {
        lease.close();
        return false;
      }
      _lease = lease;
      return true;
    } on Object {
      return false;
    }
  }

  void _watch() => _updates = _lease!.updates.listen(_look);

  void _look(SessionLiveView view) {
    switch (view.phase) {
      case SessionLivePhase.evicted ||
          SessionLivePhase.closed ||
          SessionLivePhase.degraded ||
          SessionLivePhase.authRequired ||
          SessionLivePhase.incompatible:
        return _end(AgentRulesProgress.unknown);
      default:
        break;
    }
    final state = view.state;
    if (view.phase != SessionLivePhase.live || view.stale || state == null) {
      return _settle(lostAfter);
    }
    final kind = state.execution?.kind.known;
    // The app's own policy may answer it in the next moment.
    if (state.interactions.isNotEmpty ||
        kind == ExecutionKind.waitingForApproval ||
        kind == ExecutionKind.waitingForInput) {
      _started = true;
      _settle(null);
      _asking ??= Timer(
        const Duration(seconds: 2),
        () => _set(AgentRulesProgress.needsAnswer),
      );
      return;
    }
    _asking?.cancel();
    _asking = null;
    _set(AgentRulesProgress.running);
    switch (kind) {
      case ExecutionKind.running ||
          ExecutionKind.retrying ||
          ExecutionKind.interrupting:
        _started = true;
        _settle(null);
      case ExecutionKind.idle when state.pending.isNotEmpty:
        // The prompt still waits for its turn.
        _settle(lostAfter);
      case ExecutionKind.idle:
        // Before its turn is seen, idle may only mean that it did not begin.
        _settle(_started || _answer(state) != null ? settleAfter : unseenAfter);
      case ExecutionKind.interruptedPendingResume:
        _settle(unseenAfter);
      default:
        // Says nothing of the turn, so what it still writes counts as work.
        if (!listEquals(_seen, state.timeline)) _settle(null);
        _seen = state.timeline;
        _settle(unseenAfter);
    }
  }

  /// Ends the run once the conversation stayed as it is for [wait]; null while
  /// it is at work.
  void _settle(Duration? wait) {
    if (wait == _wait) return;
    _wait = wait;
    _settling?.cancel();
    _settling = wait == null
        ? null
        : Timer(wait, () {
            final state = _lease?.current.state;
            final said = state == null ? null : _answer(state);
            _end(
              said != null && agentRulesReported(said)
                  ? AgentRulesProgress.done
                  : AgentRulesProgress.unknown,
            );
          });
  }

  static String? _answer(SessionState state) => state.timeline
      .whereType<AssistantText>()
      .where((text) => text.complete)
      .lastOrNull
      ?.text;

  void _set(AgentRulesProgress next) {
    if (_closed || next == _progress) return;
    _progress = next;
    changed(next);
  }

  void _end(AgentRulesProgress result) {
    if (_closed) return;
    close();
    changed(result);
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _settling?.cancel();
    _asking?.cancel();
    _send?.detach();
    unawaited(_updates?.cancel());
    _lease?.close();
  }
}

/// Whether the last line of [text] is the one the request asked for.
bool agentRulesReported(String text) =>
    text.trimRight().split('\n').last.trim() == agentRulesOk;
