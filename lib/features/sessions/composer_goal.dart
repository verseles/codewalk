import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/widgets.dart';

import '../../platform/sessions/goal_seen_store.dart';
import '../../shared/sessions/session_goal.dart';
import '../../shared/sessions/session_live_source.dart';
import 'session_live_controller.dart';

/// What the composer's + says of the conversation's goal (#641).
enum ComposerGoalSign {
  /// No goal, or one whose check was seen: the usual +.
  none,
  active,

  /// Paused, or stopped by the harness: it waits for the user.
  stopped,
  met,
}

/// The goal of one composer's conversation: what its + and its panel show,
/// the objective being written, and the one action in flight.
final class ComposerGoal extends ChangeNotifier {
  ComposerGoal({required this.live, required this.seen});

  final SessionLiveController Function() live;
  final GoalSeenStore? Function() seen;

  final objective = TextEditingController();

  SessionGoalAction? _busy;
  SessionGoalOutcome? _failed;
  bool _disposed = false;

  /// Which conversation the composer shows: an action that ends after it
  /// changed has nothing to tell.
  int _epoch = 0;

  /// For a harness that gives no times: the newest message when the goal was
  /// first seen met. One after it is the user writing again.
  (String, ItemId?)? _metAt;

  SessionGoalAction? get busy => _busy;

  /// How the last action ended, when it was not done.
  SessionGoalOutcome? get failed => _failed;

  GoalObservation? get _observed => live().state?.goal;
  SessionGoal? get goal => _observed?.goal;

  /// Whether the view is current, so what it shows still happens.
  bool get current {
    final controller = live();
    return controller.phase == SessionLivePhase.live &&
        !(controller.view?.stale ?? true);
  }

  /// The harness has goals and there is one to show or a way to start one.
  bool get available {
    if (goal != null) return true;
    return (_observed != null ||
            live().goals is SessionGoalPortWithoutStatus) &&
        offers(SessionGoalAction.start);
  }

  /// Whether the harness has [action] and it makes sense now.
  bool offers(SessionGoalAction action) {
    final controller = live();
    final port = controller.goals;
    if (port == null ||
        !port.canAct ||
        port.capabilities[action.capability]?.isAvailable != true) {
      return false;
    }
    final goal = this.goal;
    final startAgain =
        port.capabilities[GoalCapabilities.startAgain]?.isAvailable == true;
    return switch (action) {
      // A sub-conversation works for its parent; it starts no goal.
      SessionGoalAction.start =>
        !controller.isChild && (goal == null || startAgain),
      SessionGoalAction.pause => goal?.isActive ?? false,
      SessionGoalAction.resume => goal != null && _stopped(goal),
      SessionGoalAction.clear => goal != null,
    };
  }

  static bool _stopped(SessionGoal goal) => !goal.isActive && !goal.isComplete;

  static String _mark(SessionGoal goal) =>
      '${goal.id}@${goal.updatedAt?.millisecondsSinceEpoch ?? ''}';

  ComposerGoalSign get sign {
    final goal = this.goal;
    if (goal == null) return ComposerGoalSign.none;
    if (goal.isActive) return ComposerGoalSign.active;
    if (!goal.isComplete) return ComposerGoalSign.stopped;
    return _unseen(goal) ? ComposerGoalSign.met : ComposerGoalSign.none;
  }

  bool _unseen(SessionGoal goal) {
    final state = live().state;
    final store = seen();
    if (state == null || (store != null && !store.loaded)) return false;
    if (store?.seen(state.ref.storageKey, _mark(goal)) ?? false) return false;
    return !_wrote(state, goal);
  }

  bool _wrote(SessionState state, SessionGoal goal) {
    if (goal.updatedAt != null) return userWroteAfterGoal(state, goal);
    final newest = state.timeline
        .whereType<UserInput>()
        .where((item) => item.confirmed && !item.automatic)
        .lastOrNull
        ?.id;
    final at = _metAt;
    if (at == null || at.$1 != _mark(goal)) {
      _metAt = (_mark(goal), newest);
      return false;
    }
    return newest != null && newest != at.$2;
  }

  /// Keeps what a new message settled, so undoing it brings no check back.
  /// The page calls it when its conversation changed.
  void follow() {
    final state = live().state;
    final goal = this.goal;
    if (state == null || goal == null || !goal.isComplete) return;
    if (_wrote(state, goal)) _see(state, goal);
  }

  /// The user tapped +: a met goal was seen.
  void acknowledge() {
    final state = live().state;
    final goal = this.goal;
    if (state == null || goal == null || !goal.isComplete) return;
    _see(state, goal);
  }

  void _see(SessionState state, SessionGoal goal) {
    if (seen() case final store?) {
      unawaited(store.mark(state.ref.storageKey, _mark(goal)));
    }
  }

  bool get canStart =>
      _busy == null && (live().goals?.accepts(objective.text) ?? false);

  /// Whether what is written is refused for what it says: too long, or a word
  /// the harness reads as a command.
  bool get refused =>
      objective.text.trim().isNotEmpty &&
      live().goals?.accepts(objective.text) == false;

  Future<void> act(SessionGoalAction action) async {
    final port = live().goals;
    if (_busy != null || port == null || !current || !offers(action)) {
      return;
    }
    final text = objective.text;
    if (action == SessionGoalAction.start && !port.accepts(text)) return;
    final epoch = _epoch;
    _busy = action;
    _failed = null;
    _notify();
    SessionGoalOutcome outcome;
    try {
      outcome = await port.act(action, objective: text);
    } on Object {
      outcome = SessionGoalOutcome.uncertain;
    }
    if (_disposed || epoch != _epoch) return;
    _busy = null;
    if (outcome != SessionGoalOutcome.done) {
      _failed = outcome;
    } else if (action == SessionGoalAction.start && objective.text == text) {
      objective.clear();
    }
    _notify();
  }

  /// The composer shows another conversation now.
  void reset() {
    _epoch++;
    objective.clear();
    _busy = null;
    _failed = null;
    _metAt = null;
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    objective.dispose();
    super.dispose();
  }
}
