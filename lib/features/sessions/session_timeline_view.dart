import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/foundation.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../shared/rendering/markdown_link_opener.dart';
import 'session_live_timeline.dart';
import 'session_message_turn.dart';
import 'session_pinned_prompt.dart';
import 'session_report_group.dart';
import 'session_timeline_controls.dart';
import 'session_timeline_empty_space.dart';
import 'session_timeline_projection.dart';
import 'session_timeline_tile.dart';
import 'session_work_group.dart';

/// The scroll view of the live timeline: the rows before the center grow
/// upwards and the rest grow downwards.
class SessionTimelineList extends StatelessWidget {
  const SessionTimelineList({
    super.key,
    required this.controller,
    required this.lists,
    required this.rows,
    required this.olderCount,
    required this.leads,
    required this.aboveOlder,
    required this.rowBuilder,
    required this.controls,
    required this.emptyBuilder,
    required this.covered,
  });

  /// The space above the first row of the center sliver.
  static const double centerTop = 16;

  final ScrollController controller;

  /// Names the lists around the center: another number starts them anew.
  final int lists;
  final List<SessionTimelineRow> rows;

  /// How many of [rows] come before the center.
  final int olderCount;

  /// The blocks that open the center, and the ones above the older rows.
  final List<WidgetBuilder> leads;
  final List<WidgetBuilder> aboveOlder;

  final Widget Function(int index) rowBuilder;

  /// How many floating controls show, so their room is kept.
  final int controls;
  final WidgetBuilder? emptyBuilder;

  /// Whether the last prompt covers the top of the list (#731): what comes
  /// first can then scroll clear of it.
  final ValueListenable<bool> covered;

  @override
  Widget build(BuildContext context) {
    final rowIndex = {for (final (i, row) in rows.indexed) row.key: i};
    final lead = leads.length;
    final side = timelineSideInset(context);
    final centerKey = ValueKey(('center', lists));
    return CustomScrollView(
      controller: controller,
      center: centerKey,
      slivers: [
        SliverToBoxAdapter(
          child: _PinnedRoom(covered: covered, controller: controller),
        ),
        if (aboveOlder.isNotEmpty)
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.fromLTRB(side, 16, side, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [for (final block in aboveOlder) block(context)],
              ),
            ),
          ),
        // Older history, built from the center outwards: index 0 is the row
        // right above the center.
        SliverPadding(
          key: ValueKey(('older', lists)),
          padding: EdgeInsets.symmetric(horizontal: side),
          sliver: SliverList(
            delegate: SliverChildBuilderDelegate(
              (context, index) => rowBuilder(olderCount - 1 - index),
              childCount: olderCount,
              findChildIndexCallback: (key) {
                final at = rowIndex[key];
                return at == null || at >= olderCount
                    ? null
                    : olderCount - 1 - at;
              },
            ),
          ),
        ),
        SliverPadding(
          key: centerKey,
          padding: EdgeInsets.fromLTRB(side, centerTop, side, 16),
          sliver: SliverList(
            delegate: SliverChildBuilderDelegate(
              (context, index) => index < lead
                  ? leads[index](context)
                  : rowBuilder(olderCount + index - lead),
              childCount: rows.length - olderCount + lead,
              findChildIndexCallback: (key) {
                final at = rowIndex[key];
                return at == null || at < olderCount
                    ? null
                    : at - olderCount + lead;
              },
            ),
          ),
        ),
        // Content can scroll clear of the floating action without giving up
        // any of the timeline viewport beside it.
        if (controls > 0 && rows.isNotEmpty)
          SliverLayoutBuilder(
            builder: (context, constraints) => SliverToBoxAdapter(
              child: SizedBox(
                height: sessionControlsRoom(
                  // Less the 4 dp the controls keep below them.
                  constraints.viewportMainAxisExtent - 4,
                  controls: controls,
                ),
              ),
            ),
          ),
        if (rows.isEmpty && emptyBuilder != null)
          SliverFillRemaining(
            hasScrollBody: false,
            child: SessionTimelineEmptySpace(builder: emptyBuilder!),
          ),
      ],
    );
  }
}

/// Resolved per-answer throughput, cache hit share, and owning message refs
/// for one timeline render (#499, #538, #762).
typedef ShownTurnStats = ({
  Map<ItemId, double> tpsByItem,
  Map<ItemId, num> cacheByItem,
  Set<MessageRef> inlineMessages,
});

/// Computes turn throughput and cache suffix maps in one canonical traversal.
ShownTurnStats resolveShownTurnStats(
  List<TimelineItem> items, {
  required bool showTokensPerSecond,
  required bool trailingTurnClosed,
  bool? cacheObserved,
}) {
  if (!showTokensPerSecond) {
    return (
      tpsByItem: const {},
      cacheByItem: const {},
      inlineMessages: const {},
    );
  }
  final stats = resolveTurnStatsByAnswer(
    items,
    trailingTurnClosed: trailingTurnClosed,
    cacheObserved: cacheObserved,
  );
  final tpsByItem = <ItemId, double>{
    for (final entry in stats.entries) entry.key: entry.value.tokensPerSecond,
  };
  final cacheByItem = <ItemId, num>{
    for (final entry in stats.entries) entry.key: ?entry.value.cacheReadPercent,
  };
  return (
    tpsByItem: tpsByItem,
    cacheByItem: cacheByItem,
    inlineMessages: inlineTurnStatsMessages(items, tpsByItem),
  );
}

/// What one row of the live timeline shows, always in the same shape, so a
/// row keeps its state when a search outlines it.
class SessionTimelineRowView extends StatelessWidget {
  const SessionTimelineRowView({
    super.key,
    required this.timeline,
    required this.row,
    required this.found,
    required this.turnTpsByItem,
    this.turnCacheByItem = const {},
    required this.inlineStats,
    required this.turnOf,
    required this.expandedSubagentCalls,
    required this.onToggleGroup,
  });

  /// The timeline whose callbacks the row uses.
  final SessionLiveTimeline timeline;
  final SessionTimelineRow row;

  /// Whether a search found the row's item: it is outlined.
  final bool found;
  final Map<ItemId, double> turnTpsByItem;
  final Map<ItemId, num> turnCacheByItem;
  final Set<MessageRef> inlineStats;
  final MessageTurn Function(TimelineItem item) turnOf;
  final Set<ItemId> expandedSubagentCalls;
  final ValueChanged<String> onToggleGroup;

  @override
  Widget build(BuildContext context) {
    final onTapLink =
        timeline.onTapLink ??
        (String _, String href, String? _) =>
            unawaited(openExternalMarkdownLink(context, href));
    return DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: found
          ? BoxDecoration(
              // Outside the row, so it never covers text that sits on the
              // page with no card around it.
              border: Border.all(
                color: Theme.of(context).colorScheme.primary,
                width: 2,
                strokeAlign: BorderSide.strokeAlignOutside,
              ),
              borderRadius: BorderRadius.circular(12),
            )
          : const BoxDecoration(),
      child: switch (row) {
        SessionItemRow(:final item, :final messageHeader) => _wrap(
          item,
          SessionTimelineTile(
            item: item,
            onTapLink: onTapLink,
            errorRecovery: timeline.errorRecovery,
            onOpenChild: timeline.onOpenChild,
            onTapFilePath: timeline.onTapFilePath,
            messageHeader: messageHeader,
            turnTokensPerSecond: turnTpsByItem[item.id],
            turnCachePercent: turnCacheByItem[item.id],
            showElapsed: !inlineStats.contains(item.meta.message?.message),
            onQuote: timeline.onQuote,
            highlighted: found,
            actions:
                timeline.messageActions?.call(item, turnOf(item)) ?? const [],
          ),
        ),
        final SessionSubagentCallsRow row => SessionSubagentCalls(
          row: row,
          inlineStats: inlineStats,
          expandedAnchors: expandedSubagentCalls,
          onOpenChild: timeline.onOpenChild,
          onTapLink: onTapLink,
        ),
        final SessionReportRow row => SessionReportGroup(
          reports: row.reports,
          onOpenChild: timeline.onOpenReportChild,
          onTapLink: onTapLink,
        ),
        final SessionActivityStretchRow row => SessionActivityStretchHeader(
          row: row,
          onToggle: () => onToggleGroup(row.id),
          inlineStats: inlineStats,
        ),
        SessionPendingRow() => const SessionGenerationPlaceholder(),
      },
    );
  }

  Widget _wrap(TimelineItem item, Widget tile) =>
      timeline.wrapMessage?.call(item, tile) ?? tile;
}

/// The room the pinned prompt takes above the first row while it covers it.
class _PinnedRoom extends StatefulWidget {
  const _PinnedRoom({required this.covered, required this.controller});

  final ValueListenable<bool> covered;
  final ScrollController controller;

  @override
  State<_PinnedRoom> createState() => _PinnedRoomState();
}

class _PinnedRoomState extends State<_PinnedRoom> {
  bool _open = false;

  /// Whether the reader is in the room itself: taking it away would move them.
  bool get _occupied {
    if (!widget.controller.hasClients) return false;
    final position = widget.controller.position;
    return position.hasContentDimensions &&
        position.pixels < position.minScrollExtent + SessionPinnedPrompt.height;
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: widget.covered,
    builder: (_, covered, _) {
      _open = covered || _open && _occupied;
      return SizedBox(height: _open ? SessionPinnedPrompt.height : 0);
    },
  );
}
