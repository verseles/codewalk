import 'package:codewalk_core/codewalk_core.dart';

/// What the user can do with a session goal (#641).
enum SessionGoalAction {
  start(GoalCapabilities.start),
  pause(GoalCapabilities.pause),
  resume(GoalCapabilities.resume),
  clear(GoalCapabilities.clear);

  const SessionGoalAction(this.capability);

  /// The [GoalCapabilities] key the action needs.
  final String capability;
}

/// How one goal action ended. [uncertain] may have reached the harness; it is
/// never repeated by itself.
enum SessionGoalOutcome { done, rejected, uncertain, unavailable, authRequired }

/// Changes the goal of one live session. The goal itself is canonical session
/// state (`SessionState.goal`), which every client's change reaches.
abstract interface class SessionGoalPort {
  /// By [GoalCapabilities] key; an action the harness lacks is not offered.
  Map<String, Capability> get capabilities;

  /// Whether an action can be sent now.
  bool get canAct;

  /// The longest objective the harness takes.
  int get objectiveLimit;

  /// Whether the harness would take [objective] as one, and not as a command.
  bool accepts(String objective);

  /// Sends [action] once; [objective] only starts a goal.
  Future<SessionGoalOutcome> act(
    SessionGoalAction action, {
    String objective = '',
  });

  /// Reads the goal again, best effort.
  Future<void> refresh();
}

/// A goal command can be offered even though the harness has no status read.
abstract interface class SessionGoalPortWithoutStatus
    implements SessionGoalPort {}

/// Implemented by live session handles whose harness has goals.
abstract interface class SessionGoalSource {
  SessionGoalPort? get goals;
}
