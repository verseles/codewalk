import 'package:codewalk_core/codewalk_core.dart';

import 'claude_session_core.dart';
import 'claude_session_engine.dart';

const _goalObjectiveLimit = 4000;

String _goalObjective(String text) {
  if (text.length <= _goalObjectiveLimit) return redactCredentialText(text);
  var end = _goalObjectiveLimit;
  if ((text.codeUnitAt(end - 1) & 0xfc00) == 0xd800) end--;
  return redactCredentialSlice(text, 0, end);
}

/// The objective of a `/goal <objective>` prompt or command, or null when
/// [text] is not one.
String? claudeGoalObjective(String text) {
  if (!text.startsWith('/goal ')) return null;
  final objective = text.substring('/goal '.length).trim();
  return objective.isEmpty ? null : objective;
}

/// What a watched session learns besides its live run: the goal its
/// transcript reports and what the session list read for it.
extension ClaudeSessionObserved on ClaudeSessionEngine {
  /// What the session list read for [ref]: its title, and the project a
  /// watch opened without one keeps.
  void observeListed(SessionRef ref, {String? title, String? directory}) {
    final watch = watches[ref];
    if (closed || watch == null) return;
    final retitled = title != null && title != watch.listedTitle;
    final moved = directory != null && watch.directory == null;
    if (retitled) watch.listedTitle = title;
    if (moved) watch.directory = directory;
    final info = store.peek(ref)?.info;
    if ((!retitled && !moved) || info == null) return;
    reduceEvent(
      ref,
      SessionInfoChanged(
        meta: meta(ref, 'listing'),
        info: sessionInfo(ref, watch, watch.ownership ?? info.ownership),
      ),
    );
    mark(ref);
  }

  /// Applies the goal [goal] the transcript reported; a transcript without
  /// one leaves the current goal, an optimistic one say, untouched.
  void observeGoal(SessionRef ref, SessionGoal? goal) {
    if (goal == null) return;
    reduceEvent(
      ref,
      GoalChanged(
        meta: meta(ref, 'attachment:goal_status'),
        observation: GoalObservation(goal),
      ),
    );
    mark(ref);
  }

  /// Remember a sent `/goal` until its turn starts, so an older transcript
  /// goal cannot replace the optimistic one while it waits in the queue.
  void beginGoalSend(ClaudeWatch watch, String uuid) {
    watch.pendingGoals.add(uuid);
  }

  /// Shows a sent `/goal` active at once, as the goal port does, and leaves
  /// the refresh at turn end to replace it with the transcript's goal.
  void finishGoalSend(
    SessionRef ref,
    ClaudeWatch watch,
    String uuid,
    String objective,
    CommandReceipt receipt,
  ) {
    final known = receipt.state.known;
    final applied =
        known == ReceiptState.accepted || known == ReceiptState.duplicate;
    if (!applied || closed || !isCurrentWatch(ref, watch)) {
      watch.pendingGoals.remove(uuid);
      return;
    }
    reduceEvent(
      ref,
      GoalChanged(
        meta: meta(ref, 'goal'),
        observation: GoalObservation(
          SessionGoal(
            id: 'claude:${now().microsecondsSinceEpoch}',
            objective: objective,
            status: const OpenValue.known(GoalStatus.active),
            updatedAt: now().toUtc(),
          ),
        ),
      ),
    );
    mark(ref);
  }

  void noteGoalLifecycle(ClaudeWatch watch, String uuid, String state) {
    if (state != 'queued') watch.pendingGoals.remove(uuid);
  }

  void noteGoalInput(ClaudeWatch watch, String uuid) {
    watch.pendingGoals.remove(uuid);
  }

  /// The first prompt can name the session before the list refreshes. The
  /// Stop hook also writes the outcome of an active goal only to disk.
  Future<void> refreshAfterTurn(SessionRef ref, ClaudeWatch watch) async {
    final current = store.peek(ref)?.goal?.goal;
    final unnamed = watch.listedTitle == null && watch.title == null;
    final pendingGoal = watch.pendingGoals.isNotEmpty;
    final observation = ++watch.observation;
    if (!unnamed && current?.isActive != true) return;
    final generation = watch.generation;
    final page = await history
        .newest(ref.nativeId)
        .catchError((Object _) => null);
    if (page == null ||
        closed ||
        !isCurrentWatch(ref, watch) ||
        watch.generation != generation ||
        watch.observation != observation) {
      return;
    }
    if (unnamed && watch.listedTitle == null && watch.title == null) {
      observeListed(ref, title: page.title, directory: page.directory);
    }
    if (!identical(current, store.peek(ref)?.goal?.goal)) return;
    final goal = page.goal;
    if (current?.isActive == true &&
        goal != null &&
        _goalObjective(current!.objective) != goal.objective &&
        pendingGoal) {
      return;
    }
    observeGoal(ref, goal);
  }
}
