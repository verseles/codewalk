import 'dart:async';
import 'dart:math';

import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../shared/l10n/l10n_context.dart';
import '../../shared/widgets/app_snack_bar.dart';
import 'message_action_bar.dart';
import 'session_live_timeline.dart';
import 'session_pinned_prompt.dart';
import 'session_prompt_jump.dart';
import 'session_timeline_controls.dart';

/// The conversation's timeline: the live one, or the stretch around a prompt
/// the reader went to (#675), drawn the same way from [live]'s settings.
class SessionJumpTimeline extends StatelessWidget {
  const SessionJumpTimeline({
    super.key,
    required this.jump,
    required this.live,
  });

  final SessionPromptJump jump;
  final SessionLiveTimeline live;

  @override
  Widget build(BuildContext context) => switch (jump.past) {
    null => live,
    final past => _PastTimeline(
      key: ObjectKey(past),
      jump: jump,
      past: past,
      live: live,
    ),
  };
}

class _PastTimeline extends StatefulWidget {
  const _PastTimeline({
    super.key,
    required this.jump,
    required this.past,
    required this.live,
  });

  final SessionPromptJump jump;
  final SessionPastWindow past;
  final SessionLiveTimeline live;

  @override
  State<_PastTimeline> createState() => _PastTimelineState();
}

class _PastTimelineState extends State<_PastTimeline> {
  @override
  void initState() {
    super.initState();
    // The first layout opens on the prompt; what comes before it is added
    // above, which does not move it.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      widget.past.settle();
      final last = widget.live.prompt?.id;
      if (last == null || last == widget.past.target) return;
      // Then it moves clear of the last prompt, which stays at the top.
      final scroll = widget.past.scroll;
      final moves = scroll.readerMoves;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final controller = scroll.controller;
        if (!mounted || !controller.hasClients || scroll.readerMoves != moves) {
          return;
        }
        final position = controller.position;
        scroll.runProgrammatic(
          () => position.jumpTo(
            max(
              position.minScrollExtent,
              position.pixels - SessionPinnedPrompt.height,
            ),
          ),
        );
      });
    });
  }

  /// Reads on a viewport before the end, and returns to the live timeline
  /// once the reader is at the newest content.
  bool _moved(ScrollMetrics metrics, int depth, {bool ended = false}) {
    if (depth != 0 || metrics.axis != Axis.vertical) return false;
    final past = widget.past;
    if (past.joined) {
      if (ended && past.scroll.atBottom && past.scroll.readerMoves > 0) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && widget.jump.past == past) widget.jump.leave();
        });
      }
    } else if (!past.failedNewer &&
        metrics.extentAfter < metrics.viewportDimension) {
      unawaited(Future.microtask(past.loadNewer));
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final SessionPastWindow(:joined, :loadingNewer, :failedNewer) = widget.past;
    final past = widget.past;
    final live = widget.live;
    final items = past.over(live.items);
    return Stack(
      children: [
        Positioned.fill(
          child: NotificationListener<ScrollMetricsNotification>(
            onNotification: (n) => _moved(n.metrics, n.depth),
            child: NotificationListener<ScrollNotification>(
              onNotification: (n) =>
                  _moved(n.metrics, n.depth, ended: n is ScrollEndNotification),
              child: SessionLiveTimeline(
                items: items,
                waiting: past.joined ? live.waiting : const [],
                headerBuilder: (_) => const SizedBox.shrink(),
                scroll: past.scroll,
                settled: !past.joined || live.settled,
                tailClosed: past.joined,
                olderLoading: past.loadingOlder,
                onLoadOlder: past.hasOlder ? past.loadOlder : null,
                topBuilder: past.failedOlder
                    ? (context) => Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: TextButton(
                          key: const ValueKey('past-older-retry'),
                          onPressed: past.loadOlder,
                          child: Text(context.v2L10n.liveRetry),
                        ),
                      )
                    : null,
                errorRecovery: live.errorRecovery,
                onOpenChild: live.onOpenChild,
                onTapFilePath: live.onTapFilePath,
                onOpenReportChild: live.onOpenReportChild,
                onTapLink: live.onTapLink,
                bottomEndOverlay: live.bottomEndOverlay,
                bottomEndOverlayShown: live.bottomEndOverlayShown,
                bottomEndAction: live.bottomEndAction,
                balloon: live.balloon,
                bottomStartOverlay: live.bottomStartOverlay,
                messageActions: switch (live.messageActions) {
                  null => null,
                  final actions => (item, turn) => pastMessageActions(
                    actions(item, turn),
                  ),
                },
                wrapMessage: live.wrapMessage,
                onQuote: live.onQuote,
                highlight: live.highlight ?? past.target,
                reveals: live.reveals,
                prompt: live.prompt,
                onShowPrompt: live.onShowPrompt,
              ),
            ),
          ),
        ),
        if (!joined && (loadingNewer || failedNewer))
          PositionedDirectional(
            start: 0,
            end: 0,
            bottom: 12,
            child: Center(
              child: loadingNewer
                  ? const SessionOlderPill(key: ValueKey('past-newer-loading'))
                  : FilledButton.tonal(
                      key: const ValueKey('past-newer-retry'),
                      onPressed: past.loadNewer,
                      child: Text(context.v2L10n.liveRetry),
                    ),
            ),
          ),
      ],
    );
  }
}

/// Goes to the message pinned over the timeline (#731).
Future<void> showLastPrompt(
  BuildContext context,
  SessionPromptJump jump,
  List<TimelineItem> items,
  List<UserInput> waiting,
) async {
  final prompt = jump.last(items, waiting);
  if (prompt == null) return;
  final messenger = ScaffoldMessenger.maybeOf(context);
  final l10n = context.v2L10n;
  final message = switch (await jump.show(prompt)) {
    PromptJumpResult.gone => l10n.myMessagesGone,
    PromptJumpResult.failed => l10n.historyUnavailable,
    _ => null,
  };
  if (message != null) showAppSnackBar(messenger, message);
}

/// What of [actions] is offered so far from the present: an undo, a rewind and
/// a fork work on the turns the live window holds.
List<MessageAction> pastMessageActions(List<MessageAction> actions) => [
  for (final action in actions)
    if (!const {
      MessageActionId.undo,
      MessageActionId.rewind,
      MessageActionId.fork,
    }.contains(action.id))
      action,
];
