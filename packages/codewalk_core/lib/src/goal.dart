import 'reducer/session_reducer.dart';
import 'timeline.dart';
import 'values.dart';

/// Where a session goal stands. [blocked] and [limited] are stops a harness
/// makes by itself: it needs the user, or a usage or budget limit ended it.
enum GoalStatus { active, paused, blocked, limited, complete }

/// An objective the harness pursues by itself, turn after turn, until it is
/// met (#641). Harnesses report different details: absent ones stay null.
final class SessionGoal {
  SessionGoal({
    required String id,
    required this.objective,
    required this.status,
    this.reason,
    this.rounds,
    this.maxRounds,
    this.updatedAt,
  }) : id = requireText(id, 'id') {
    if ((rounds ?? 0) < 0 || (maxRounds ?? 0) < 0) {
      throw ArgumentError('Goal rounds must be nonnegative');
    }
  }

  /// Tells one goal from the next of the same session.
  final String id;
  final String objective;
  final OpenValue<GoalStatus> status;

  /// Why it last changed, in the harness's words.
  final String? reason;

  /// Turns the harness added by itself, and how many it allows.
  final int? rounds;
  final int? maxRounds;

  /// When the goal last changed, on the harness's clock.
  final DateTime? updatedAt;

  bool get isActive => status.known == GoalStatus.active;
  bool get isComplete => status.known == GoalStatus.complete;

  @override
  bool operator ==(Object other) =>
      other is SessionGoal &&
      id == other.id &&
      objective == other.objective &&
      status == other.status &&
      reason == other.reason &&
      rounds == other.rounds &&
      maxRounds == other.maxRounds &&
      updatedAt == other.updatedAt;

  @override
  int get hashCode =>
      Object.hash(id, objective, status, reason, rounds, maxRounds, updatedAt);
}

/// An answer of a harness that has goals: [goal] is null while none is set.
final class GoalObservation {
  const GoalObservation(this.goal);

  final SessionGoal? goal;

  @override
  bool operator ==(Object other) =>
      other is GoalObservation && goal == other.goal;

  @override
  int get hashCode => goal.hashCode;
}

/// Whether the user wrote in the conversation after [goal] last changed, from
/// any client, as far as the harness's times tell; false without them.
///
/// The resident window may start after that message: older history behind a
/// window that is wholly later than the goal counts as written.
bool userWroteAfterGoal(SessionState state, SessionGoal goal) {
  final at = goal.updatedAt;
  if (at == null) return false;
  DateTime? oldest;
  for (final item in state.timeline) {
    final created = switch (item) {
      UserInput(:final createdAt) => createdAt,
      _ => item.meta.message?.created,
    };
    if (created == null) continue;
    oldest ??= created;
    if (item is UserInput &&
        item.confirmed &&
        !item.automatic &&
        created.isAfter(at)) {
      return true;
    }
  }
  return state.hasMoreHistory && oldest != null && oldest.isAfter(at);
}
