import 'dart:async';
import 'dart:math';

import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../shared/l10n/generated/v2_localizations.dart';
import '../../shared/l10n/l10n_context.dart';
import '../../shared/sessions/session_live_source.dart';
import '../../shared/sessions/session_shells.dart';
import '../../shared/sessions/session_work_stop.dart';
import '../../shared/theme/conversation_fonts.dart';
import '../../shared/widgets/app_indeterminate_progress.dart';
import 'session_capsule_shell_entries.dart';
import 'session_interaction_cards.dart';
import 'session_live_controller.dart';
import 'session_shell_output_sheet.dart';
import 'session_tool_details_dialog.dart';

export 'session_capsule_shell_entries.dart';

/// A real canonical child row is the adapter's discovery evidence. Harnesses
/// without child work produce no rows and get no fabricated management control.
List<WorkItem> subagentWork(SessionState? state) => [
  if (state != null)
    for (final work in state.work)
      if (work.parent == state.ref &&
          work.completionScope.known != CompletionScope.notice &&
          work.completionScope.known != CompletionScope.unknown &&
          (work.child != null
              ? work.child != state.ref &&
                    work.child!.harnessRef == state.ref.harnessRef
              : work.completionScope.known == CompletionScope.work &&
                    work.canStop == true))
        work,
];

/// The command the tool call of [work] ran, when the timeline still has it.
String workCommand(WorkItem work, SessionState? state) =>
    switch (state?.timeline.where((item) => item.id == work.tool).firstOrNull) {
      ToolCall(:final input?) => switch (input.value) {
        {'command': final String command} => command,
        _ => '',
      },
      _ => '',
    };

WorkStatus subagentStatus(
  WorkItem work,
  SessionState state, {
  bool current = true,
}) {
  if (!current) return WorkStatus.unknown;
  if (work.child != null &&
      state.interactions.any(
        (request) =>
            hasInteractionCard(request) &&
            request.owner is SessionOwner &&
            (request.owner as SessionOwner).session == work.child &&
            (request.owner as SessionOwner).origin == state.ref,
      )) {
    return WorkStatus.waiting;
  }
  return work.status.known ?? WorkStatus.unknown;
}

bool subagentIsActive(WorkStatus status) =>
    status == WorkStatus.running ||
    status == WorkStatus.queued ||
    status == WorkStatus.waiting;

bool subagentIsCompleted(WorkStatus status) =>
    status == WorkStatus.completed ||
    status == WorkStatus.failed ||
    status == WorkStatus.cancelled;

typedef _PopinBuckets = ({
  List<(WorkItem, WorkStatus)> activeSubagents,
  List<(WorkItem, WorkStatus)> completedSubagents,

  /// Commands the harness runs in the background as work of its own (#713).
  List<(WorkItem, WorkStatus)> commands,
  List<CapsuleShellEntry> activeShells,
  List<CapsuleShellEntry> completedShells,
});

sealed class _PopinAction {
  const _PopinAction();
}

final class _OpenChildAction extends _PopinAction {
  const _OpenChildAction(this.child);
  final SessionRef child;
}

final class _OpenToolDetailsAction extends _PopinAction {
  const _OpenToolDetailsAction(this.item);
  final TimelineItem item;
}

final class _OpenWorkOutputAction extends _PopinAction {
  const _OpenWorkOutputAction(this.work);
  final WorkItem work;
}

final class _OpenShellOutputAction extends _PopinAction {
  const _OpenShellOutputAction(this.shell, this.command);
  final ShellWork shell;

  /// The row's redacted command, which may come from the shell's timeline
  /// row when its live record has none.
  final String command;
}

/// The capsule owns only its popup, never a second subscription or transcript.
class SessionSubagentCapsule extends StatefulWidget {
  const SessionSubagentCapsule({
    super.key,
    required this.live,
    required this.onOpen,
  });

  static const height = 48.0;
  final SessionLiveController live;
  final ValueChanged<SessionRef> onOpen;

  @override
  State<SessionSubagentCapsule> createState() => _SessionSubagentCapsuleState();
}

class _SessionSubagentCapsuleState extends State<SessionSubagentCapsule> {
  final _anchor = GlobalKey();
  final _focus = FocusNode();
  bool _open = false;

  @override
  void dispose() {
    _focus.dispose();
    // Gone with its activity: the timeline gives its room back.
    final live = widget.live;
    scheduleMicrotask(() {
      if (!live.disposed) live.capsuleShown.value = false;
    });
    super.dispose();
  }

  bool get _current =>
      widget.live.phase == SessionLivePhase.live &&
      widget.live.view?.stale != true;

  bool get _canObserveShells => widget.live.shells?.canObserve ?? false;

  Future<void> _show() async {
    if (_open) return;
    final anchor = _anchor.currentContext?.findRenderObject() as RenderBox?;
    final overlay =
        Navigator.of(
              context,
              rootNavigator: true,
            ).overlay?.context.findRenderObject()
            as RenderBox?;
    if (anchor == null || overlay == null || !anchor.hasSize) return;
    final openingRect =
        anchor.localToGlobal(Offset.zero, ancestor: overlay) & anchor.size;
    _open = true;
    // The dialog may outlive this chip: it keeps what it needs.
    final live = widget.live;
    final parent = live.session;
    final themes = InheritedTheme.capture(
      from: context,
      to: Navigator.of(context, rootNavigator: true).context,
    );
    final l10n = context.v2L10n;
    try {
      final action = await showGeneralDialog<_PopinAction>(
        context: context,
        barrierDismissible: true,
        barrierLabel: l10n.chatClose,
        barrierColor: Colors.black12,
        requestFocus: true,
        transitionDuration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 120),
        transitionBuilder: (context, animation, secondaryAnimation, child) =>
            FadeTransition(opacity: animation, child: child),
        pageBuilder: (dialogContext, animation, secondaryAnimation) =>
            LayoutBuilder(
              builder: (context, constraints) {
                final box =
                    _anchor.currentContext?.findRenderObject() as RenderBox?;
                // A live deletion can remove the robot before this route closes.
                final rect = box != null && box.attached && box.hasSize
                    ? box.localToGlobal(Offset.zero, ancestor: overlay) &
                          box.size
                    : openingRect;
                final media = MediaQuery.of(context);
                final width = min(380.0, max(0.0, constraints.maxWidth - 24));
                final bottom = min(
                  rect.top - 8,
                  constraints.maxHeight - media.viewInsets.bottom - 8,
                );
                final top = media.padding.top + 8;
                final height = min(420.0, max(0.0, bottom - top));
                if (height == 0 || width == 0) {
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (dialogContext.mounted &&
                        ModalRoute.of(dialogContext)?.isCurrent == true) {
                      Navigator.of(dialogContext).pop();
                    }
                  });
                  return const SizedBox.shrink();
                }
                final left = Directionality.of(context) == TextDirection.rtl
                    ? rect.left
                    : rect.right - width;
                final panel = _SubagentPopin(
                  live: live,
                  parent: parent,
                  onAction: (selected) =>
                      Navigator.of(dialogContext).pop(selected),
                );
                return themes.wrap(
                  Stack(
                    children: [
                      Positioned(
                        left: left.clamp(
                          12.0,
                          max(12.0, constraints.maxWidth - width - 12),
                        ),
                        top: max(top, bottom - height),
                        width: width,
                        height: height,
                        child: CallbackShortcuts(
                          bindings: {
                            const SingleActivator(
                              LogicalKeyboardKey.escape,
                            ): () =>
                                Navigator.of(dialogContext).pop(),
                          },
                          child: FocusTraversalGroup(
                            child: SizedBox(
                              key: const ValueKey('subagent-popin'),
                              child: height >= 160
                                  ? panel
                                  : ClipRect(
                                      child: SingleChildScrollView(
                                        primary: false,
                                        child: SizedBox(
                                          height: 160,
                                          child: panel,
                                        ),
                                      ),
                                    ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
      );
      if (!mounted || widget.live.session != parent) return;
      switch (action) {
        case _OpenChildAction(:final child):
          widget.onOpen(child);
        case _OpenToolDetailsAction(:final item):
          await showToolDetailsDialog(context, item);
        case _OpenShellOutputAction(:final shell, :final command):
          await showShellOutputDialog(
            context,
            live: widget.live,
            shell: shell,
            command: command,
          );
        case _OpenWorkOutputAction(:final work):
          await showWorkOutputDialog(
            context,
            live: live,
            work: work,
            command: workCommand(work, live.state),
          );
        case null:
          _focus.requestFocus();
      }
    } finally {
      _open = false;
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([widget.live, widget.live.shellSightings]),
    builder: (context, _) {
      final state = widget.live.state;
      final children = subagentWork(state);
      final now = widget.live.clock().toUtc();
      final every = sessionShellEntries(
        state,
        canObserveShells: _canObserveShells,
        confirmedRemovedShellIds: widget.live.confirmedRemovedShellIds,
      );
      // A quick command never shows; one that runs on shows once it is
      // five seconds old.
      final shells = widget.live.shellSightings.shown(
        every,
        now,
        settled: ShellSightings.settledFor(state, observed: _canObserveShells),
      );
      final visible =
          state != null && (children.isNotEmpty || shells.isNotEmpty);
      // The timeline keeps room for the chip only while it shows.
      if (widget.live.capsuleShown.value != visible) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!widget.live.disposed) widget.live.capsuleShown.value = visible;
        });
      }
      if (!visible) return const SizedBox.shrink();
      final activeSubagents = children
          .where(
            (work) => subagentIsActive(
              subagentStatus(work, state, current: _current),
            ),
          )
          .length;
      final activeShells = _current
          ? shells.where((shell) => shell.isRunning).length
          : 0;
      final count = activeSubagents + activeShells;
      final l10n = context.v2L10n;
      final colors = Theme.of(context).colorScheme;
      final tooltip = shells.isEmpty
          ? l10n.liveSubagentsCount(count)
          : l10n.liveActivityCapsuleCount(count);
      return SizedBox(
        height: SessionSubagentCapsule.height,
        child: Align(
          alignment: AlignmentDirectional.centerEnd,
          child: Tooltip(
            key: _anchor,
            message: tooltip,
            child: _CapsuleActivityBorder(
              active: count > 0,
              color: colors.primary,
              child: FilledButton.tonal(
                key: const ValueKey('subagent-capsule'),
                focusNode: _focus,
                style: FilledButton.styleFrom(
                  backgroundColor: colors.secondaryContainer,
                  foregroundColor: colors.onSecondaryContainer,
                  elevation: 3,
                  shadowColor: colors.shadow,
                  minimumSize: const Size(48, 48),
                  shape: const StadiumBorder(),
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                ),
                onPressed: _show,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Symbols.smart_toy,
                      semanticLabel: l10n.liveSubagentsTitle,
                    ),
                    if (count > 0) ...[
                      const SizedBox(width: 8),
                      Text('$count', key: const ValueKey('subagent-count')),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}

/// Luminous border sweeping around the capsule outline while work is active
/// (#525):
/// - inactive (`count == 0`): paints nothing and runs no ticker;
/// - active with reduced motion: paints a static `primary` border;
/// - active with motion enabled: sweeps a luminous `SweepGradient` arc around
///   the `StadiumBorder` outline (~2 s per full turn), paused automatically by
///   [TickerMode].
class _CapsuleActivityBorder extends StatefulWidget {
  const _CapsuleActivityBorder({
    required this.active,
    required this.color,
    required this.child,
  });

  static const period = Duration(milliseconds: 2000);

  final bool active;
  final Color color;
  final Widget child;

  @override
  State<_CapsuleActivityBorder> createState() => _CapsuleActivityBorderState();
}

class _CapsuleActivityBorderState extends State<_CapsuleActivityBorder>
    with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(
    vsync: this,
    duration: _CapsuleActivityBorder.period,
  );
  bool _motion = true;

  void _syncAnimation() {
    if (widget.active && _motion) {
      if (!_controller.isAnimating) {
        _controller.repeat();
      }
    } else {
      if (_controller.isAnimating) {
        _controller.stop();
      }
      if (!widget.active && _controller.value != 0) {
        _controller.value = 0;
      }
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _motion = AppIndeterminate.motion(context);
    _syncAnimation();
  }

  @override
  void didUpdateWidget(covariant _CapsuleActivityBorder oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active != widget.active) {
      _syncAnimation();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: CustomPaint(
      key: const ValueKey('subagent-capsule-activity-border'),
      foregroundPainter: widget.active
          ? _CapsuleBorderPainter(
              color: widget.color,
              animate: _motion,
              animation: _controller,
            )
          : null,
      child: widget.child,
    ),
  );
}

class _CapsuleBorderPainter extends CustomPainter {
  _CapsuleBorderPainter({
    required this.color,
    required this.animate,
    required this.animation,
  }) : super(repaint: animate ? animation : null);

  final Color color;
  final bool animate;
  final Animation<double> animation;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    if (rect.isEmpty) return;
    final outerRadius = rect.shortestSide / 2;

    RRect insetStadium(double strokeWidth) {
      final inset = min(strokeWidth / 2, outerRadius);
      return RRect.fromRectAndRadius(
        rect.deflate(inset),
        Radius.circular(max(0.0, outerRadius - inset)),
      );
    }

    if (!animate) {
      canvas.drawRRect(
        insetStadium(2.25),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.25
          ..color = color.withValues(alpha: 0.9),
      );
      return;
    }

    final clear = color.withValues(alpha: 0);
    final rotation = GradientRotation(animation.value * 2 * pi);

    // Subtle continuous perimeter ring so the sweeping glow stays anchored.
    canvas.drawRRect(
      insetStadium(1.5),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..color = color.withValues(alpha: 0.24),
    );

    // Soft inner-bounded halo around the active arc without MaskFilter.blur.
    canvas.drawRRect(
      insetStadium(4.5),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4.5
        ..shader = SweepGradient(
          colors: [
            clear,
            clear,
            color.withValues(alpha: 0.16),
            color.withValues(alpha: 0.34),
            clear,
          ],
          stops: const [0.0, 0.44, 0.70, 0.88, 1.0],
          transform: rotation,
        ).createShader(rect),
    );

    // Crisp luminous core gliding around the StadiumBorder outline.
    canvas.drawRRect(
      insetStadium(2.5),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5
        ..shader = SweepGradient(
          colors: [
            clear,
            clear,
            color.withValues(alpha: 0.42),
            color,
            color.withValues(alpha: 0.6),
            clear,
          ],
          stops: const [0.0, 0.50, 0.72, 0.89, 0.96, 1.0],
          transform: rotation,
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(_CapsuleBorderPainter oldDelegate) =>
      oldDelegate.color != color ||
      oldDelegate.animate != animate ||
      oldDelegate.animation != animation;
}

class _SubagentPopin extends StatefulWidget {
  const _SubagentPopin({
    required this.live,
    required this.parent,
    required this.onAction,
  });

  final SessionLiveController live;
  final SessionRef parent;
  final ValueChanged<_PopinAction> onAction;

  @override
  State<_SubagentPopin> createState() => _SubagentPopinState();
}

class _SubagentPopinState extends State<_SubagentPopin> {
  Timer? _elapsedTimer;
  SessionShellStopOutcome? _stopOutcome;
  SessionWorkStopOutcome? _workStopOutcome;

  @override
  void initState() {
    super.initState();
    widget.live.addListener(_syncTimer);
    _syncTimer();
  }

  @override
  void dispose() {
    widget.live.removeListener(_syncTimer);
    _elapsedTimer?.cancel();
    _elapsedTimer = null;
    super.dispose();
  }

  bool get _canObserveShells => widget.live.shells?.canObserve ?? false;

  bool _hasTimedRunningShell() {
    if (!_canObserveShells ||
        widget.live.session != widget.parent ||
        widget.live.phase != SessionLivePhase.live ||
        widget.live.view?.stale == true) {
      return false;
    }
    final state = widget.live.state;
    if (state == null) return false;
    return state.shells.any(
      (shell) => shell.isRunning && shell.startedAt != null,
    );
  }

  void _syncTimer() {
    final needsTimer = _hasTimedRunningShell();
    if (needsTimer && _elapsedTimer == null) {
      _elapsedTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted) return;
        if (!_hasTimedRunningShell()) {
          _elapsedTimer?.cancel();
          _elapsedTimer = null;
          return;
        }
        setState(() {});
      });
    } else if (!needsTimer && _elapsedTimer != null) {
      _elapsedTimer?.cancel();
      _elapsedTimer = null;
    }
  }

  Future<void> _stopShell(String shellId) async {
    final port = widget.live.shells;
    if (port == null || !port.canStop) return;
    final outcome = await port.stop(shellId);
    if (!mounted) return;
    setState(() {
      _stopOutcome =
          outcome == SessionShellStopOutcome.rejected ||
              outcome == SessionShellStopOutcome.uncertain
          ? outcome
          : null;
    });
  }

  Future<void> _stopWork(WorkId work) async {
    final port = widget.live.workStop;
    if (port == null) return;
    final outcome = await port.stop(work);
    if (!mounted) return;
    setState(() {
      _workStopOutcome =
          outcome == SessionWorkStopOutcome.rejected ||
              outcome == SessionWorkStopOutcome.uncertain
          ? outcome
          : null;
    });
  }

  String _formatDuration(Duration duration) {
    final seconds = max(0, duration.inSeconds);
    if (seconds < 60) return '${seconds}s';
    final minutes = seconds ~/ 60;
    final rem = seconds % 60;
    return rem == 0 ? '${minutes}m' : '${minutes}m ${rem}s';
  }

  String _shellSubtitle(
    CapsuleShellEntry entry,
    V2Localizations l10n, {
    required bool current,
  }) {
    if (entry.isUnconfirmed) return l10n.liveSubagentsUnknown;
    if (entry.isRunning) {
      if (!current) return l10n.liveSubagentsUnknown;
      if (_canObserveShells && entry.startedAt != null) {
        final elapsed = widget.live.clock().toUtc().difference(
          entry.startedAt!.toUtc(),
        );
        if (!elapsed.isNegative) {
          return '${l10n.toolRunning} · ${_formatDuration(elapsed)}';
        }
      }
      return l10n.toolRunning;
    }
    final statusLabel = switch (entry.status) {
      ShellStatus.timeout =>
        entry.exitToken != null
            ? '${l10n.liveShellTimedOut} · ${l10n.liveShellExitCode} ${entry.exitToken}'
            : l10n.liveShellTimedOut,
      ShellStatus.killed =>
        entry.exitCode != null
            ? '${l10n.liveShellKilled} · ${l10n.liveShellExitCode} ${entry.exitCode}'
            : l10n.liveShellKilled,
      ShellStatus.exited => switch ((entry.exitCode, entry.exitToken)) {
        (0, _) => l10n.liveToolDone,
        (final int code, _) =>
          '${l10n.statusFailed} · ${l10n.liveShellExitCode} $code',
        (null, final String token) => '${l10n.liveShellExitCode} $token',
        _ => switch (entry.timelineItem) {
          Notice(shellReport: ShellReport(outcome: OutcomeKind.succeeded)) =>
            l10n.liveToolDone,
          Notice(shellReport: ShellReport(outcome: OutcomeKind.failed)) =>
            l10n.statusFailed,
          Notice(shellReport: ShellReport(outcome: OutcomeKind.interrupted)) =>
            l10n.liveToolInterrupted,
          _ => l10n.liveSubagentsUnknown,
        },
      },
      ShellStatus.running => l10n.toolRunning,
      null => l10n.liveSubagentsUnknown,
    };
    if (entry.startedAt != null &&
        entry.completedAt != null &&
        !entry.completedAt!.isBefore(entry.startedAt!)) {
      return '$statusLabel · ${_formatDuration(entry.completedAt!.difference(entry.startedAt!))}';
    }
    return statusLabel;
  }

  /// The four lists the pop-in shows, each newest first (#580, #589).
  _PopinBuckets _buckets() {
    final live = widget.live;
    final current =
        live.phase == SessionLivePhase.live &&
        live.view?.stale != true &&
        live.session == widget.parent;
    final state = live.state;
    final activeSubagents = <(WorkItem, WorkStatus)>[];
    final completedSubagents = <(WorkItem, WorkStatus)>[];
    final commands = <(WorkItem, WorkStatus)>[];
    final endedCommands = <(WorkItem, WorkStatus)>[];
    final activeShells = <CapsuleShellEntry>[];
    final completedShells = <CapsuleShellEntry>[];
    if (state != null && live.session == widget.parent) {
      for (final work in subagentWork(state)) {
        final status = subagentStatus(work, state, current: current);
        final completed = subagentIsCompleted(status);
        (work.kind == WorkKind.command
                ? completed
                      ? endedCommands
                      : commands
                : completed
                ? completedSubagents
                : activeSubagents)
            .add((work, status));
      }
      final shells = live.shellSightings.shown(
        sessionShellEntries(
          state,
          canObserveShells: _canObserveShells,
          confirmedRemovedShellIds: live.confirmedRemovedShellIds,
        ),
        live.clock().toUtc(),
        settled: ShellSightings.settledFor(state, observed: _canObserveShells),
      );
      // The call that started a command still running is not a finished one.
      final started = {for (final (work, _) in commands) ?work.tool};
      for (final shell in shells) {
        if (started.contains(shell.timelineItem?.id)) continue;
        (shell.isActiveTab ? activeShells : completedShells).add(shell);
      }
      // One that ended is its call again, or keeps its row without one.
      final calls = {for (final shell in shells) shell.timelineItem?.id};
      completedSubagents.addAll([
        for (final row in endedCommands)
          if (row.$1.tool == null || !calls.contains(row.$1.tool)) row,
      ]);
    }
    final sightings = live.shellSightings;
    return (
      activeSubagents: newestFirst(activeSubagents, (row) => row.$1.startedAt),
      completedSubagents: newestFirst(
        completedSubagents,
        (row) => row.$1.completedAt,
      ),
      commands: newestFirst(commands, (row) => row.$1.startedAt),
      activeShells: newestFirst(
        activeShells,
        (shell) => sightings.timesOf(shell).$1,
      ),
      completedShells: newestFirst(
        completedShells,
        (shell) => sightings.timesOf(shell).$2,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Opens on the first tab with something in it, active work first.
    final opening = _buckets();
    final initialIndex = [
      if (opening.activeSubagents.isNotEmpty) 0,
      if (opening.activeShells.isNotEmpty || opening.commands.isNotEmpty) 2,
      if (opening.completedSubagents.isNotEmpty) 1,
      if (opening.completedShells.isNotEmpty) 3,
    ].firstOrNull;

    return DefaultTabController(
      length: 4,
      initialIndex: initialIndex ?? 0,
      child: Material(
        elevation: 8,
        borderRadius: BorderRadius.circular(20),
        clipBehavior: Clip.antiAlias,
        color: Theme.of(context).colorScheme.surfaceContainerHigh,
        child: ListenableBuilder(
          listenable: Listenable.merge([
            widget.live,
            widget.live.shellSightings,
          ]),
          builder: (context, _) {
            final l10n = context.v2L10n;
            final current =
                widget.live.phase == SessionLivePhase.live &&
                widget.live.view?.stale != true &&
                widget.live.session == widget.parent;
            final buckets = _buckets();
            final stopFeedback = switch (_stopOutcome) {
              SessionShellStopOutcome.rejected => l10n.liveStopFailed,
              SessionShellStopOutcome.uncertain => l10n.liveStopUnconfirmed,
              _ => null,
            };
            final workStopFeedback = switch (_workStopOutcome) {
              SessionWorkStopOutcome.rejected => l10n.liveStopFailed,
              SessionWorkStopOutcome.uncertain => l10n.liveStopUnconfirmed,
              _ => null,
            };
            // The kind's icon sits above the status, so all four tabs fit a
            // phone's pop-in without scrolling at the usual text size; the
            // tab grows with the text.
            final tabHeight = 24 + MediaQuery.textScalerOf(context).scale(22);
            Widget tab(String key, IconData icon, String kind, String label) =>
                Tab(
                  key: ValueKey('activity-tab-$key'),
                  height: tabHeight,
                  child: Tooltip(
                    message: '$kind: $label',
                    excludeFromSemantics: true,
                    child: Semantics(
                      label: '$kind: $label',
                      excludeSemantics: true,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(icon, size: 20),
                          const SizedBox(height: 2),
                          Text(label),
                        ],
                      ),
                    ),
                  ),
                );
            return Column(
              children: [
                TabBar(
                  isScrollable: true,
                  tabAlignment: TabAlignment.start,
                  labelPadding: const EdgeInsets.symmetric(horizontal: 12),
                  tabs: [
                    tab(
                      'subagents-active',
                      Symbols.smart_toy,
                      l10n.liveSubagentsTitle,
                      l10n.liveSubagentsActive,
                    ),
                    tab(
                      'subagents-completed',
                      Symbols.smart_toy,
                      l10n.liveSubagentsTitle,
                      l10n.liveSubagentsCompleted,
                    ),
                    tab(
                      'shells-active',
                      Symbols.terminal,
                      l10n.liveShellsTitle,
                      l10n.liveSubagentsActive,
                    ),
                    tab(
                      'shells-completed',
                      Symbols.terminal,
                      l10n.liveShellsTitle,
                      l10n.liveSubagentsCompleted,
                    ),
                  ],
                ),
                if (stopFeedback != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                    child: Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: Text(
                        stopFeedback,
                        key: const ValueKey('shell-stop-feedback'),
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ),
                  ),
                if (workStopFeedback != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                    child: Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: Text(
                        workStopFeedback,
                        key: const ValueKey('work-stop-feedback'),
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ),
                  ),
                Expanded(
                  child: TabBarView(
                    children: [
                      _subagentList(
                        context,
                        buckets.activeSubagents,
                        l10n,
                        enabled: current,
                      ),
                      _subagentList(
                        context,
                        buckets.completedSubagents,
                        l10n,
                        enabled: current,
                      ),
                      _shellList(
                        context,
                        buckets.activeShells,
                        l10n,
                        enabled: current,
                        commands: buckets.commands,
                      ),
                      _shellList(
                        context,
                        buckets.completedShells,
                        l10n,
                        enabled: current,
                      ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _empty(String text) =>
      Center(child: Text(text, textAlign: TextAlign.center));

  Widget _subagentList(
    BuildContext context,
    List<(WorkItem, WorkStatus)> subagents,
    V2Localizations l10n, {
    required bool enabled,
  }) {
    if (subagents.isEmpty) return _empty(l10n.liveSubagentsEmpty);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final workPort = widget.live.workStop;
    return ListView(
      padding: const EdgeInsets.all(8),
      children: [
        for (final (work, status) in subagents)
          _workRow(
            work,
            status,
            l10n,
            theme: theme,
            scheme: scheme,
            enabled: enabled,
            workPort: workPort,
          ),
        Padding(
          padding: const EdgeInsets.all(8),
          child: Text(
            l10n.liveSubagentsRecent,
            style: theme.textTheme.bodySmall,
          ),
        ),
      ],
    );
  }

  Widget _workRow(
    WorkItem work,
    WorkStatus status,
    V2Localizations l10n, {
    required ThemeData theme,
    required ColorScheme scheme,
    required bool enabled,
    required SessionWorkStopPort? workPort,
  }) {
    final stopping = workPort?.isStopping(work.id) ?? false;
    final showStop = enabled && work.canStop == true && workPort != null;
    final child = work.child;
    return ListTile(
      key: ValueKey(
        child != null
            ? 'subagent-row-${child.storageKey}'
            : 'work-row-${work.id.value}',
      ),
      leading: Icon(switch (work.kind) {
        WorkKind.command => Symbols.terminal,
        WorkKind.workflow => Symbols.account_tree,
        _ => Symbols.smart_toy,
      }, color: status == WorkStatus.running ? scheme.primary : null),
      title: Text(
        (work.title?.trim().isNotEmpty ?? false)
            ? work.title!
            : work.kind == WorkKind.command
            ? l10n.toolKindShell
            : l10n.livePermissionChildBadge,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(switch (status) {
        WorkStatus.running => l10n.liveRunning,
        WorkStatus.queued => l10n.composerQueued,
        WorkStatus.waiting => l10n.liveNeedsYou,
        WorkStatus.completed => l10n.liveSubagentsCompleted,
        WorkStatus.failed => l10n.statusFailed,
        WorkStatus.cancelled => l10n.liveSubagentsCancelled,
        WorkStatus.unknown => l10n.liveSubagentsUnknown,
      }),
      trailing: showStop
          ? IconButton(
              key: ValueKey('work-stop-${work.id.value}'),
              tooltip: stopping ? l10n.liveStopping : l10n.liveStop,
              onPressed: stopping ? null : () => unawaited(_stopWork(work.id)),
              icon: Icon(
                Symbols.stop_circle,
                color: stopping ? scheme.onSurfaceVariant : scheme.error,
              ),
            )
          : (child != null ? const Icon(Symbols.chevron_right) : null),
      onTap: enabled && child != null
          ? () => widget.onAction(_OpenChildAction(child))
          : enabled &&
                work.kind == WorkKind.command &&
                (widget.live.workOutput?.canObserve ?? false)
          ? () => widget.onAction(_OpenWorkOutputAction(work))
          : null,
    );
  }

  Widget _shellList(
    BuildContext context,
    List<CapsuleShellEntry> shells,
    V2Localizations l10n, {
    required bool enabled,
    List<(WorkItem, WorkStatus)> commands = const [],
  }) {
    if (shells.isEmpty && commands.isEmpty) {
      return _empty(l10n.liveActivityEmpty);
    }
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final shellPort = widget.live.shells;
    final canStopShells = enabled && (shellPort?.canStop ?? false);
    return ListView(
      padding: const EdgeInsets.all(8),
      children: [
        for (final (work, status) in commands)
          _workRow(
            work,
            status,
            l10n,
            theme: theme,
            scheme: scheme,
            enabled: enabled,
            workPort: widget.live.workStop,
          ),
        for (final shell in shells)
          _shellTile(
            shell,
            l10n,
            theme: theme,
            scheme: scheme,
            enabled: enabled,
            canStopShells: canStopShells,
            stopping:
                shell.shellId != null &&
                (shellPort?.isStopping(shell.shellId!) ?? false),
            onStop: shell.shellId == null || shellPort == null
                ? null
                : () => unawaited(_stopShell(shell.shellId!)),
          ),
      ],
    );
  }

  Widget _shellTile(
    CapsuleShellEntry shell,
    V2Localizations l10n, {
    required ThemeData theme,
    required ColorScheme scheme,
    required bool enabled,
    required bool canStopShells,
    required bool stopping,
    required VoidCallback? onStop,
  }) {
    final title = shell.command.isNotEmpty ? shell.command : l10n.toolKindShell;
    final subtitle = _shellSubtitle(shell, l10n, current: enabled);
    // Stop is offered only for owner-verified running live ShellWork rows
    // whose reported end has not already settled them.
    final showStop =
        shell.isRunning &&
        shell.shellWork != null &&
        shell.shellWork!.isRunning &&
        canStopShells &&
        shell.shellId != null;

    // Live observed running shells open the live output dialog; completed
    // timeline shells open tool details (falling back to live output dialog
    // only for ephemeral completed shells without a timeline twin).
    VoidCallback? onTap;
    if (shell.isRunning &&
        _canObserveShells &&
        shell.shellWork != null &&
        enabled) {
      onTap = () => widget.onAction(
        _OpenShellOutputAction(shell.shellWork!, shell.command),
      );
    } else if (shell.timelineItem != null &&
        toolHasDetails(shell.timelineItem!)) {
      onTap = () =>
          widget.onAction(_OpenToolDetailsAction(shell.timelineItem!));
    } else if (_canObserveShells && shell.shellWork != null && enabled) {
      onTap = () => widget.onAction(
        _OpenShellOutputAction(shell.shellWork!, shell.command),
      );
    }

    return ListTile(
      key: ValueKey('shell-row-${shell.key}'),
      leading: Icon(
        Symbols.terminal,
        color: shell.isFailed
            ? scheme.error
            : shell.isRunning
            ? scheme.primary
            : scheme.onSurfaceVariant,
      ),
      title: Text(
        title,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: conversationCodeStyle(context, theme.textTheme.bodyMedium),
      ),
      subtitle: Text(
        subtitle,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: shell.isFailed
            ? theme.textTheme.bodySmall?.copyWith(color: scheme.error)
            : null,
      ),
      trailing: showStop
          ? IconButton(
              key: ValueKey('shell-stop-${shell.shellId}'),
              tooltip: stopping ? l10n.liveStopping : l10n.liveStop,
              onPressed: stopping ? null : onStop,
              icon: Icon(
                Symbols.stop_circle,
                color: stopping ? scheme.onSurfaceVariant : scheme.error,
              ),
            )
          : (onTap != null ? const Icon(Symbols.chevron_right) : null),
      onTap: onTap,
    );
  }
}
