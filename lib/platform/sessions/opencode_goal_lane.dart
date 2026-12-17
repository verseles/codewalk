import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_opencode/harness_opencode.dart';

import '../../shared/sessions/session_goal.dart';
import '../../shared/sessions/session_live_source.dart';

/// The goals of one OpenCode connection (#641): `/goal` sent as a session
/// command, one at a time per session, each followed by a read that settles
/// what the answer left open.
final class OpenCodeGoalLane {
  OpenCodeGoalLane({
    required OpenCodeSessionCommandClient client,
    required SessionLiveView Function(SessionRef) view,
    required Future<void> Function(SessionRef) refresh,
    required bool Function() currentBinding,
  }) : _client = client,
       _view = view,
       _refresh = refresh,
       _currentBinding = currentBinding;

  final OpenCodeSessionCommandClient _client;
  final SessionLiveView Function(SessionRef) _view;
  final Future<void> Function(SessionRef) _refresh;
  final bool Function() _currentBinding;
  final _busy = <SessionRef>{};

  SessionGoalPort port(SessionRef session, bool Function() usable) =>
      _OpenCodeGoalPort(this, session, usable);

  SessionGoal? _goal(SessionRef session) => _view(session).state?.goal?.goal;

  Future<SessionGoalOutcome> _act(
    SessionRef session,
    SessionGoalAction action,
    String text,
  ) async {
    if (!_busy.add(session)) return SessionGoalOutcome.unavailable;
    try {
      final before = _goal(session);
      final outcome = await _client.run(
        session: session,
        name: 'goal',
        arguments: text,
      );
      if (!_currentBinding()) return SessionGoalOutcome.uncertain;
      await _refresh(session);
      return switch (outcome) {
        OpenCodeSessionCommandOutcome.accepted => SessionGoalOutcome.done,
        OpenCodeSessionCommandOutcome.rejected ||
        OpenCodeSessionCommandOutcome.notFound => SessionGoalOutcome.rejected,
        OpenCodeSessionCommandOutcome.unavailable ||
        OpenCodeSessionCommandOutcome.cancelled =>
          SessionGoalOutcome.unavailable,
        OpenCodeSessionCommandOutcome.authRequired =>
          SessionGoalOutcome.authRequired,
        // A lost answer, or a 500 for a goal another client changed first:
        // the goal itself tells.
        OpenCodeSessionCommandOutcome.uncertain =>
          _reached(action, before, _goal(session))
              ? SessionGoalOutcome.done
              : SessionGoalOutcome.uncertain,
      };
    } finally {
      _busy.remove(session);
    }
  }

  static bool _reached(
    SessionGoalAction action,
    SessionGoal? before,
    SessionGoal? after,
  ) => switch (action) {
    SessionGoalAction.start => after != null && after.id != before?.id,
    SessionGoalAction.pause => after != null && !after.isActive,
    SessionGoalAction.resume => after?.isActive ?? false,
    SessionGoalAction.clear => after == null,
  };
}

final class _OpenCodeGoalPort implements SessionGoalPort {
  _OpenCodeGoalPort(this._lane, this._session, this._usable);

  final OpenCodeGoalLane _lane;
  final SessionRef _session;
  final bool Function() _usable;

  @override
  Map<String, Capability> get capabilities => openCodeGoalCapabilities(
    observed: _lane._view(_session).state?.goal != null,
  );

  @override
  bool get canAct {
    final view = _lane._view(_session);
    return _lane._currentBinding() &&
        _usable() &&
        view.phase == SessionLivePhase.live &&
        !view.stale &&
        view.state?.goal != null &&
        !_lane._busy.contains(_session);
  }

  @override
  int get objectiveLimit => openCodeGoalObjectiveLimit;

  @override
  bool accepts(String objective) {
    // Read as the plugin does, which drops the quotes around it.
    final text = openCodeGoalArgument(objective);
    return text.isNotEmpty &&
        text.length <= openCodeGoalObjectiveLimit &&
        !openCodeGoalControls.contains(text.toLowerCase());
  }

  @override
  Future<SessionGoalOutcome> act(
    SessionGoalAction action, {
    String objective = '',
  }) async {
    if (!canAct) return SessionGoalOutcome.unavailable;
    if (action == SessionGoalAction.start && !accepts(objective)) {
      return SessionGoalOutcome.rejected;
    }
    return _lane._act(
      _session,
      action,
      action == SessionGoalAction.start ? objective.trim() : action.name,
    );
  }

  @override
  Future<void> refresh() async {
    if (_usable() && _lane._currentBinding()) await _lane._refresh(_session);
  }
}
