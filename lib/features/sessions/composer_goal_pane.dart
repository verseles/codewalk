import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../shared/l10n/generated/v2_localizations.dart';
import '../../shared/l10n/l10n_context.dart';
import '../../shared/sessions/session_goal.dart';
import '../../shared/widgets/app_indeterminate_progress.dart';
import 'composer_goal.dart';
import 'composer_goal_icon.dart';

/// What a goal's state is called, for its panel and for the +.
String goalStatusLabel(V2Localizations l10n, SessionGoal goal) =>
    switch (goal.status.known) {
      GoalStatus.active => l10n.goalActive,
      GoalStatus.paused => l10n.goalPaused,
      GoalStatus.blocked => l10n.goalBlocked,
      GoalStatus.limited => l10n.goalLimited,
      GoalStatus.complete => l10n.goalMet,
      null => l10n.goalStopped,
    };

/// The goal beside the attachments in the + panel (#641): a field to set one,
/// or the one there is with what its harness lets the user do. Anything the
/// harness does not report or offer is left out.
class ComposerGoalPane extends StatelessWidget {
  const ComposerGoalPane({
    super.key,
    required this.goal,
    required this.focus,
    this.readOnly = false,
  });

  final ComposerGoal goal;

  /// The objective field's focus.
  final FocusNode focus;

  /// The goal can be read but not changed now: no action shows.
  final bool readOnly;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: goal,
    builder: (context, _) {
      final l10n = context.v2L10n;
      final failed = switch (goal.failed) {
        null || SessionGoalOutcome.done => null,
        SessionGoalOutcome.rejected => l10n.goalNotTaken,
        SessionGoalOutcome.uncertain => l10n.goalUnconfirmed,
        SessionGoalOutcome.unavailable => l10n.goalUnavailable,
        SessionGoalOutcome.authRequired => l10n.goalAuthRequired,
      };
      final actions = readOnly ? const <Widget>[] : _actions(l10n);
      final details = SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (goal.goal case final set?) ..._set(context, l10n, set),
            if (!readOnly && goal.offers(SessionGoalAction.start)) ...[
              if (goal.goal != null) ...[
                const SizedBox(height: 12),
                const Divider(height: 1),
                const SizedBox(height: 12),
              ],
              ..._start(context, l10n),
            ],
            if (readOnly && goal.goal != null) ...[
              const SizedBox(height: 12),
              _Muted(l10n.goalReadOnly),
            ],
            if (failed != null) ...[
              const SizedBox(height: 10),
              Semantics(
                liveRegion: true,
                child: Text(
                  failed,
                  key: const ValueKey('composer-goal-failed'),
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.error,
                  ),
                ),
              ),
            ],
          ],
        ),
      );
      // The actions stay in view however long the texts are.
      return Column(
        key: const ValueKey('composer-goal-pane'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: details),
          if (actions.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 4, 14, 6),
              child: Wrap(spacing: 8, children: actions),
            ),
        ],
      );
    },
  );

  /// What the harness lets the user do with the goal there is.
  List<Widget> _actions(V2Localizations l10n) => [
    for (final action in const [
      SessionGoalAction.pause,
      SessionGoalAction.resume,
    ])
      if (goal.offers(action)) _action(l10n, action, filled: true),
    if (goal.offers(SessionGoalAction.clear))
      _action(l10n, SessionGoalAction.clear),
  ];

  List<Widget> _start(BuildContext context, V2Localizations l10n) => [
    ValueListenableBuilder(
      valueListenable: goal.objective,
      builder: (context, _, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            key: const ValueKey('composer-goal-objective'),
            controller: goal.objective,
            focusNode: focus,
            minLines: 3,
            maxLines: 5,
            keyboardType: TextInputType.text,
            textInputAction: TextInputAction.go,
            onSubmitted: (_) => _run(SessionGoalAction.start),
            decoration: InputDecoration(
              labelText: l10n.goalObjective,
              hintText: l10n.goalObjectiveHint,
              alignLabelWithHint: true,
              errorText: goal.refused ? l10n.goalRefused : null,
              errorMaxLines: 3,
              border: const OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 10),
          _action(
            l10n,
            SessionGoalAction.start,
            filled: true,
            enabled: goal.canStart,
          ),
        ],
      ),
    ),
    const SizedBox(height: 10),
    _Muted(l10n.goalAbout),
  ];

  List<Widget> _set(
    BuildContext context,
    V2Localizations l10n,
    SessionGoal set,
  ) {
    final theme = Theme.of(context);
    final color = goalSignColor(
      theme.colorScheme,
      set.isActive
          ? ComposerGoalSign.active
          : set.isComplete
          ? ComposerGoalSign.met
          : ComposerGoalSign.stopped,
    );
    final rounds = set.rounds;
    final most = set.maxRounds;
    return [
      Semantics(
        liveRegion: true,
        child: Text(
          goalStatusLabel(l10n, set),
          key: const ValueKey('composer-goal-status'),
          style: theme.textTheme.titleMedium?.copyWith(color: color),
        ),
      ),
      const SizedBox(height: 10),
      _Muted(l10n.goalObjective),
      SelectableText(
        set.objective,
        key: const ValueKey('composer-goal-text'),
        style: theme.textTheme.bodyMedium,
      ),
      if (set.reason case final reason?) ...[
        const SizedBox(height: 10),
        _Muted(l10n.goalReason),
        SelectableText(
          reason,
          key: const ValueKey('composer-goal-reason'),
          style: theme.textTheme.bodyMedium,
        ),
      ],
      if (rounds != null && rounds > 0 && !set.isComplete) ...[
        const SizedBox(height: 10),
        _Muted(
          most != null && most > 0
              ? l10n.goalRoundOf(rounds, most)
              : l10n.goalRound(rounds),
        ),
      ],
    ];
  }

  void _run(SessionGoalAction action) => unawaited(goal.act(action));

  Widget _action(
    V2Localizations l10n,
    SessionGoalAction action, {
    bool filled = false,
    bool enabled = true,
  }) {
    final (label, icon) = switch (action) {
      SessionGoalAction.start => (l10n.goalStart, Symbols.target),
      SessionGoalAction.pause => (l10n.goalPause, Symbols.pause),
      SessionGoalAction.resume => (l10n.goalResume, Symbols.play_arrow),
      SessionGoalAction.clear => (l10n.goalClear, Symbols.close),
    };
    final key = ValueKey('composer-goal-${action.name}');
    final onPressed = enabled && goal.busy == null && goal.current
        ? () => _run(action)
        : null;
    final lead = goal.busy == action
        ? const AppIndeterminateRing(size: 18, strokeWidth: 2)
        : Icon(icon, size: 18);
    return filled
        ? FilledButton.icon(
            key: key,
            onPressed: onPressed,
            icon: lead,
            label: Text(label),
          )
        : OutlinedButton.icon(
            key: key,
            onPressed: onPressed,
            icon: lead,
            label: Text(label),
          );
  }
}

class _Muted extends StatelessWidget {
  const _Muted(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Text(
      text,
      style: theme.textTheme.bodySmall?.copyWith(
        color: theme.colorScheme.onSurfaceVariant,
      ),
    );
  }
}
