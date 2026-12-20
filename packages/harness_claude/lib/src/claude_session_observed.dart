import 'package:codewalk_core/codewalk_core.dart';

import 'claude_session_core.dart';
import 'claude_session_engine.dart';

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

  /// The first prompt can name the session before the list refreshes. The
  /// Stop hook also writes the outcome of an active goal only to disk.
  Future<void> refreshAfterTurn(SessionRef ref, ClaudeWatch watch) async {
    final current = store.peek(ref)?.goal?.goal;
    final unnamed = watch.listedTitle == null && watch.title == null;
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
    if (current?.isActive == true && current!.objective != goal?.objective) {
      return;
    }
    observeGoal(ref, goal);
  }
}
