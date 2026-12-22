import 'dart:async';
import 'dart:math';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/foundation.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../shared/l10n/l10n_context.dart';
import '../../shared/rendering/markdown_link_opener.dart';
import '../../shared/rendering/reading_place.dart';
import '../../shared/theme/chat_appearance.dart';
import '../../shared/widgets/app_indeterminate_progress.dart';
import 'message_action_bar.dart';
import 'session_error_card.dart';
import 'session_live_scroll.dart';
import 'session_report_group.dart';
import 'session_timeline_projection.dart';
import 'session_timeline_tile.dart';
import 'session_work_group.dart';

/// The confirmed user turn a message belongs to (#539).
final class MessageTurn {
  const MessageTurn({this.owner, this.latest = false, this.next});

  /// The confirmed user turn the message belongs to: the message itself for
  /// a user turn, the last one before it for an answer. Null for none.
  final UserInput? owner;

  /// Whether [owner] is the latest confirmed turn shown.
  final bool latest;

  /// The confirmed user turn after [owner], where a fork that keeps the
  /// message's turn cuts. Null when [owner] is the latest.
  final UserInput? next;
}

/// What the harness wrote by itself, as a goal's first message (#641),
/// belongs to the turn it continues.
bool _opensTurn(TimelineItem item) =>
    item is UserInput && item.confirmed && !item.automatic;

/// The turn of each item of [items], in order.
Map<ItemId, MessageTurn> messageTurns(List<TimelineItem> items) {
  final turns = [
    for (final item in items)
      if (_opensTurn(item)) item as UserInput,
  ];
  final result = <ItemId, MessageTurn>{};
  var index = -1;
  for (final item in items) {
    if (_opensTurn(item)) index++;
    if (index < 0) continue;
    result[item.id] = MessageTurn(
      owner: turns[index],
      latest: index == turns.length - 1,
      next: index + 1 < turns.length ? turns[index + 1] : null,
    );
  }
  return result;
}

/// The live session timeline: the resident items, the header and the
/// viewport rules that keep the newest content in view.
///
/// The list is chronological and forward, like the retained reference: the
/// header is the first row and the items follow it, so a live update appends
/// below the reader and the newest content is at the end.
///
/// Older history pages in above the rows the timeline first showed. Those
/// rows open a center sliver: what comes before it grows upwards and what
/// comes after it grows downwards, so a page added on top never moves the row
/// the reader is reading, whatever the heights of the rows it adds.
///
/// The items are presented in rows ([SessionTimelinePresentation]): calls in
/// runs, and a finished turn's work collapsed behind its final answer. The
/// center and the arrivals are still measured on the items themselves.
class SessionLiveTimeline extends StatefulWidget {
  const SessionLiveTimeline({
    super.key,
    required this.items,
    this.waiting = const [],
    required this.headerBuilder,
    required this.scroll,
    required this.settled,
    this.olderLoading = false,
    this.onLoadOlder,
    this.onFillOlder,
    this.topBuilder,
    this.errorRecovery,
    this.onOpenChild,
    this.onTapFilePath,
    this.onOpenReportChild,
    this.onTapLink,
    this.bottomEndOverlay,
    this.bottomEndOverlayShown,
    this.bottomStartOverlay,
    this.emptyBuilder,
    this.messageActions,
    this.wrapMessage,
    this.onQuote,
    this.highlight,
    this.reveals = 0,
  });

  /// The resident items, in the server's order.
  final List<TimelineItem> items;

  /// Prompts the harness holds and has not delivered, pinned after [items]
  /// in this order until they enter the conversation (#502).
  final List<UserInput> waiting;

  /// The block above the items: the phase, the notices and the retry.
  final WidgetBuilder headerBuilder;

  /// The scroll and viewport rules.
  final SessionLiveScroll scroll;

  /// Whether the session is settled, so its finished answer can be revealed.
  final bool settled;

  /// Whether an older page is being read, shown by a pill at the top.
  final bool olderLoading;

  /// The block at the very top, above the older rows; null for none.
  final WidgetBuilder? topBuilder;

  /// Reads the next older page; null when none can be read now. The reader
  /// asks for it by reaching the top of the list, and the jump to the first
  /// message waits for the page before landing on it.
  final Future<void> Function()? onLoadOlder;

  /// Reads one older page while following a viewport whose scrollable extent
  /// does not yet pass the top-reach rearm threshold; null when fill is paused
  /// (loading, failed, or no older history remains).
  final Future<void> Function()? onFillOlder;

  /// The recovery a failed turn's error card offers; null for none.
  final SessionErrorRecovery? Function(ErrorInfo error)? errorRecovery;

  /// A floating action above the footer, below the timeline's jump controls.
  final Widget? bottomEndOverlay;

  /// Whether [bottomEndOverlay] shows now; the timeline keeps room for it
  /// only then. Null: whenever there is one.
  final ValueListenable<bool>? bottomEndOverlayShown;

  /// A floating control at the footer's start, such as the read-aloud
  /// controls (#541); it takes no room while it shows nothing.
  final Widget? bottomStartOverlay;

  /// Opens the sub-conversation of a subagent card; null for none.
  final ValueChanged<ToolCall>? onOpenChild;

  /// Opens a file path an answer names (#289); paths stay text when null.
  final void Function(String path, int? line, int? column)? onTapFilePath;
  final ValueChanged<SessionRef>? onOpenReportChild;

  /// Handles tapping a Markdown link inside timeline items; defaults to
  /// [openExternalMarkdownLink].
  final void Function(String text, String href, String? title)? onTapLink;

  /// The block below the header while there is no item: a loader while the
  /// session loads, or the empty conversation once it is known to be empty.
  /// Null for none.
  final WidgetBuilder? emptyBuilder;

  /// A message's actions beyond Copy all, offered in its action bar (#539):
  /// its turn's undo or rewind, a fork and the like. [turn] is the confirmed
  /// user turn the message belongs to. Null offers none.
  final List<MessageAction> Function(TimelineItem item, MessageTurn turn)?
  messageActions;

  /// Wraps a message's tile, as the forward selection does with its
  /// checkbox (#555); null leaves the tile as is.
  final Widget Function(TimelineItem item, Widget tile)? wrapMessage;

  /// Receives selected text for the live composer; null in read-only views.
  final ValueChanged<String>? onQuote;

  /// The item a search found (#462): its row is outlined.
  final ItemId? highlight;

  /// Grows each time [highlight] should be scrolled into view.
  final int reveals;

  @override
  State<SessionLiveTimeline> createState() => _SessionLiveTimelineState();
}

class _SessionLiveTimelineState extends State<SessionLiveTimeline> {
  /// The passes one follow may take, for content that keeps growing in
  /// successive frames.
  static const int _maxFollowPasses = 3;

  /// The deferrals one follow may take, for a scroll that is in progress
  /// when the follow would jump and reports no direction of its own.
  static const int _maxDeferrals = 3;

  int _followPasses = 0;
  int _deferrals = 0;
  bool _followScheduled = false;

  /// Whether the scroll in progress is the reader's drag.
  ///
  /// A drag reports the gesture that started it. A scroll that reports no
  /// direction of its own - a page key, a click on the scrollbar track -
  /// does not, and the framework's own start carries no gesture either.
  bool _readerDrag = false;

  /// The largest content extent the viewport reported, so a growth is known
  /// whatever made it: a new item or a longer one.
  double? _lastMaxScrollExtent;

  /// The number of items and the signature of every one of them the
  /// previous build saw, so the arrival of content is known from the items
  /// themselves, even when the row that changed is not laid out.
  int _lastItemCount = 0;
  List<_ItemSignature>? _lastSignature;

  /// What the previous signature showed: a change of it is the reader's
  /// choice, not an arrival.
  _Display? _lastDisplay;

  /// Whether the timeline already landed on the newest content.
  bool _landed = false;

  /// Whether a finished answer waits to be revealed once the follow settles.
  bool _revealPending = false;

  /// Whether content arrived and the follow has not accounted for it yet.
  ///
  /// The follow is also requested by a growth of the extent that carries no
  /// new content, such as a taller header or a smaller viewport, so the
  /// arrival is known apart from the follow that would carry it.
  bool _arrivalPending = false;

  /// The context of the last assistant answer, while the list builds it.
  BuildContext? _answerContext;

  /// The first row of the center sliver; every row before it is older
  /// history that paged in above. It changes only when that row leaves the
  /// window, and then the center restarts at the window's first row.
  ItemId? _pivot;

  /// The rows read above the center so far, in chronological order.
  int _olderCount = 0;

  /// The center sliver's key, which the scroll view anchors to.
  final _centerKey = UniqueKey();

  /// What each row keeps while it is not built.
  final _rowState = PageStorageBucket();
  final _expandedSubagentCalls = <ItemId>{};

  /// How the items are presented, and what the reader opened.
  final _presentation = SessionTimelinePresentation();

  /// The items, published after each build for the dialogs opened from rows.
  final _liveItems = ValueNotifier<List<TimelineItem>>(const []);

  /// Whether reaching the top may ask for an older page: armed once the
  /// reader is far from the top, so a list that stays near the top asks once.
  bool _olderArmed = false;

  /// Whether a jump to the first message waits for an older page.
  ///
  /// A second press while it waits is ignored: the first read is already in
  /// flight, and its landing belongs to the reader who asked once.
  bool _jumpToFirstPending = false;

  /// Bounded post-layout fill probe: loads at most 9 extra pages (up to 200
  /// native messages alongside the initial 20) while following a short
  /// viewport that cannot yet arm scroll-to-top pagination.
  static const int _maxFillPages = 9;
  int _fillPages = 0;
  bool _fillScheduled = false;
  bool _fillInFlight = false;

  /// The distance from the top within which the reader reached the top, and
  /// the distance that arms it again, in logical pixels; the retained
  /// reference's values.
  static const double _topReach = 72;
  static const double _topRearm = 220;

  @override
  void initState() {
    super.initState();
    widget.bottomEndOverlayShown?.addListener(_overlayChanged);
    widget.scroll.controller.addListener(widget.scroll.onViewportChanged);
    if (widget.scroll.timelineMemory case final _Memory memory) {
      // The session is shown again: the rows open around the same center, so
      // the kept offset is the reader's place, and what changed while it was
      // hidden is told as it would have been while it was shown.
      _pivot = memory.pivot;
      _lastSignature = memory.signature;
      _lastItemCount = memory.signature?.length ?? 0;
      _lastDisplay = memory.display;
      if (memory.settled != widget.settled) _settledChanged();
    } else {
      _revealPending = widget.settled;
    }
  }

  /// Whether the floating action shows, so its room is kept.
  bool get _overlayShown =>
      widget.bottomEndOverlay != null &&
      (widget.bottomEndOverlayShown?.value ?? true);

  void _overlayChanged() {
    if (mounted) setState(() {});
  }

  @override
  void didUpdateWidget(covariant SessionLiveTimeline old) {
    super.didUpdateWidget(old);
    if (old.bottomEndOverlayShown != widget.bottomEndOverlayShown) {
      old.bottomEndOverlayShown?.removeListener(_overlayChanged);
      widget.bottomEndOverlayShown?.addListener(_overlayChanged);
    }
    if (old.scroll != widget.scroll) {
      old.scroll.controller.removeListener(old.scroll.onViewportChanged);
      widget.scroll.controller.addListener(widget.scroll.onViewportChanged);
      _fillPages = 0;
    }
    if (old.settled != widget.settled) _settledChanged();
    if (widget.highlight == null) {
      // The search closed or found nothing: a reveal on its way stops, and
      // the follow it held is the reader's again.
      _revealRun++;
      if (old.highlight != null) widget.scroll.releaseHold();
    } else if (old.reveals != widget.reveals) {
      final target = widget.highlight!;
      _afterNextFrame(() => unawaited(_reveal(target)));
    }
  }

  /// The context of each row the list built, by row key, for [_reveal].
  final _rowContexts = <Key, BuildContext>{};

  /// The rows of the last build.
  List<SessionTimelineRow> _rows = const [];

  /// Each reveal supersedes the one before.
  int _revealRun = 0;

  /// Brings the row of [target] into view (#462). A finished turn's work
  /// collapsed behind its answer is opened, so the match itself shows. The
  /// list builds rows lazily, so it pages toward the row, one viewport at a
  /// time, for as long as that moves it, until the row is built, then
  /// aligns it near the top. Its moves are the timeline's own: they load no
  /// older page, and the follow stays off until the reader moves the list.
  /// A newer search, a closed search or the reader's own scroll stops it.
  Future<void> _reveal(ItemId target) async {
    final run = ++_revealRun;
    final scroll = widget.scroll;
    scroll
      ..markUserIntent()
      ..holdFollow();
    final moves = scroll.readerMoves;
    _olderArmed = false;
    var opened = false;
    // Only a safety net: the paging ends when the row is built, when the
    // list cannot move toward it, or when the reader or the search moves on.
    for (var pass = 0; pass < 10000; pass++) {
      if (!mounted ||
          run != _revealRun ||
          widget.highlight != target ||
          scroll.readerMoves != moves ||
          // The reader jumped to the newest content.
          scroll.following) {
        return;
      }
      final rows = _rows;
      var index = rows.indexWhere(
        (row) => row is SessionItemRow && row.item.id == target,
      );
      if (index < 0) {
        index = rows.indexWhere(
          (row) => row.items.any((item) => item.id == target),
        );
        if (index < 0) return;
        if (rows[index] case SessionActivityStretchRow(
          :final id,
          expanded: false,
        ) when !opened) {
          opened = true;
          setState(() => _presentation.toggle(id));
          await WidgetsBinding.instance.endOfFrame;
          continue;
        }
      }
      final shown = _rowContexts[rows[index].key];
      if (shown != null && shown.mounted) {
        scroll.runProgrammatic(
          () => Scrollable.ensureVisible(
            shown,
            alignment: 0.24,
            duration: Duration.zero,
          ),
        );
        return;
      }
      final controller = scroll.controller;
      if (!controller.hasClients) return;
      final built = [
        for (final (i, row) in rows.indexed)
          if (_rowContexts[row.key]?.mounted ?? false) i,
      ];
      if (built.isEmpty) return;
      final position = controller.position;
      final up = index < built.first;
      final to =
          (position.pixels + position.viewportDimension * 0.9 * (up ? -1 : 1))
              .clamp(position.minScrollExtent, position.maxScrollExtent);
      // At the end the list can reach: the row is not there.
      if (to == position.pixels) return;
      scroll.runProgrammatic(() => position.jumpTo(to));
      await WidgetsBinding.instance.endOfFrame;
    }
  }

  /// The session settled, or a new turn started.
  void _settledChanged() {
    if (widget.settled) {
      // The turn ended: its finished answer is offered from its start once
      // the follow reaches the tail, unless the reader is elsewhere.
      _revealPending = true;
      _requestFollow();
    } else {
      _revealPending = false;
      // A new turn started: a revealed answer was the timeline's choice, not
      // the reader's, so the timeline returns to the newest content.
      if (widget.scroll.revealed) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) widget.scroll.jumpToLatest();
        });
      }
    }
  }

  @override
  void dispose() {
    widget.bottomEndOverlayShown?.removeListener(_overlayChanged);
    _liveItems.dispose();
    widget.scroll.controller.removeListener(widget.scroll.onViewportChanged);
    widget.scroll.timelineMemory = (
      pivot: _pivot,
      signature: _lastSignature,
      display: _lastDisplay,
      settled: widget.settled,
    );
    super.dispose();
  }

  /// Whether a notification comes from the timeline's own list, not from a
  /// scrollable inside a row such as a code block, a formula or a diagram.
  static bool _ownList(ViewportNotificationMixin notification, Axis axis) =>
      notification.depth == 0 && axis == Axis.vertical;

  /// The reader's own scroll: a drag and the fling after it set a scroll
  /// direction, and so does a wheel; the timeline's jumps never do. A scroll
  /// that ends at the bottom, even one that could not move, gives the bottom
  /// back to the follow.
  ///
  /// The direction is the evidence only when the list can still move in it: a
  /// gesture against the boundary reports its direction even when the physics
  /// clamp the offset, and a reader who holds the list at the tail has not
  /// asked for anything.
  ///
  /// A scroll that reports no direction of its own — a page key, a click on
  /// the scrollbar track — is the reader's too, and the scroll rules know it
  /// from the offset it moved.
  bool _onScroll(ScrollNotification notification) {
    if (!_ownList(notification, notification.metrics.axis)) return false;
    if (notification is UserScrollNotification) {
      final direction = notification.direction;
      if (direction == ScrollDirection.idle) {
        widget.scroll.onViewportChanged();
      } else if (_canMove(direction)) {
        widget.scroll.markUserIntent();
      }
    } else if (notification is ScrollStartNotification) {
      _readerDrag = notification.dragDetails != null;
    } else if (notification is ScrollEndNotification) {
      widget.scroll.onViewportChanged();
    }
    if (notification is ScrollUpdateNotification &&
        !widget.scroll.programmatic) {
      _considerOlder(notification.metrics);
    }
    return false;
  }

  /// The reader reached the top: one older page is asked for, and the next
  /// one only after the reader went far enough from the top again. The
  /// timeline's own jumps never ask.
  void _considerOlder(ScrollMetrics metrics) {
    final fromTop = metrics.pixels - metrics.minScrollExtent;
    if (fromTop > _topRearm) {
      _olderArmed = true;
      return;
    }
    final load = widget.onLoadOlder;
    if (!_olderArmed || fromTop > _topReach || load == null) return;
    _olderArmed = false;
    unawaited(load());
  }

  /// Whether the list can still move in the direction of the gesture.
  ///
  /// A drag against the boundary reports its direction even when the physics
  /// clamp the offset, so the direction alone is not the reader's intent: a
  /// reader who pulls at the tail cannot move the list, and the follow must
  /// go on. A gesture that can move the list is the reader's.
  bool _canMove(ScrollDirection direction) {
    final controller = widget.scroll.controller;
    if (!controller.hasClients) return false;
    final position = controller.position;
    return switch (direction) {
      // The reverse direction grows the offset, towards the end of the
      // list; the forward direction shrinks it, towards the zero position.
      ScrollDirection.reverse => position.pixels < position.maxScrollExtent,
      ScrollDirection.forward => position.pixels > position.minScrollExtent,
      ScrollDirection.idle => false,
    };
  }

  /// The reader opened or closed a row's content: the growth that makes is
  /// the reader's own, so the follow does not chase it.
  void _onReaderToggle() => _lastMaxScrollExtent = null;

  void _toggle(String id) {
    _onReaderToggle();
    setState(() => _presentation.toggle(id));
  }

  /// The content dimensions changed. A growth is followed while the reader
  /// is at the bottom; it never marks the control, because a smaller viewport
  /// or a taller header also grows the extent without any new content.
  bool _onMetrics(ScrollMetricsNotification notification) {
    if (!_ownList(notification, notification.metrics.axis)) return false;
    final extent = notification.metrics.maxScrollExtent;
    final last = _lastMaxScrollExtent;
    _lastMaxScrollExtent = extent;
    if (last != null && extent > last) {
      if (widget.scroll.following) {
        _requestFollow();
      } else {
        // The growth moves the distance the first-message control depends
        // on, and no scroll reports it: the control is recomputed once the
        // layout settles.
        _afterNextFrame(widget.scroll.syncJumpToFirst);
      }
    }
    if (widget.scroll.following && widget.onFillOlder != null) {
      _scheduleFillOlder();
    }
    return false;
  }

  void _scheduleFillOlder() {
    if (_fillScheduled ||
        _fillInFlight ||
        _fillPages >= _maxFillPages ||
        widget.onFillOlder == null ||
        !widget.scroll.following) {
      return;
    }
    _fillScheduled = true;
    _afterNextFrame(() {
      _fillScheduled = false;
      _maybeFillOlder();
    });
  }

  void _maybeFillOlder() {
    if (!mounted ||
        _fillInFlight ||
        _fillPages >= _maxFillPages ||
        !widget.scroll.following) {
      return;
    }
    final fill = widget.onFillOlder;
    final controller = widget.scroll.controller;
    if (fill == null || !controller.hasClients) return;
    final position = controller.position;
    if (position.maxScrollExtent - position.minScrollExtent > _topRearm) {
      return;
    }
    _fillInFlight = true;
    _fillPages++;
    unawaited(
      fill().whenComplete(() {
        _fillInFlight = false;
        if (mounted) _scheduleFillOlder();
      }),
    );
  }

  /// Content arrived: a new item, or a last item that grew or changed. It is
  /// followed while the reader is at the bottom, and marked otherwise.
  void _contentArrived() {
    if (widget.scroll.following) {
      _requestFollow();
    } else {
      _arrivalPending = false;
      widget.scroll.onContentArrivedAway();
    }
  }

  /// Asks for one follow, coalesced to the next frame.
  void _requestFollow() {
    _followPasses = 0;
    _deferrals = 0;
    if (_followScheduled) return;
    _followScheduled = true;
    _afterNextFrame(() {
      _followScheduled = false;
      _follow();
    });
  }

  /// Runs [action] after the next frame and asks for that frame: a post-frame
  /// callback alone waits for a frame something else requests, which may
  /// never come on a still screen.
  void _afterNextFrame(VoidCallback action) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) action();
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  /// Moves the viewport to the newest content, in the frames the content
  /// takes to settle, then offers a pending finished answer.
  void _follow() {
    if (!widget.scroll.mayFollow) {
      // The reader is elsewhere: an answer that settled meanwhile is not
      // offered later, when it would pull the reader away from the tail,
      // and the content that arrived is under the reader now.
      _revealPending = false;
      if (_arrivalPending && !widget.scroll.revealed) {
        // The content that arrived is under the reader now. A revealed
        // answer is the reader's place, so it is not marked. A follow that
        // only a growth of the extent requested carries no arrival.
        _arrivalPending = false;
        widget.scroll.onContentArrivedAway();
      }
      return;
    }
    final controller = widget.scroll.controller;
    if (!controller.hasClients) return;
    if (controller.position.isScrollingNotifier.value && !_readerDrag) {
      // A scroll that reports no direction of its own - a page key, a click
      // on the scrollbar track - has not moved the viewport yet, so the
      // offset cannot tell it apart from the follow's own. The follow waits
      // for it instead of cancelling it.
      if (++_deferrals < _maxDeferrals) {
        _afterNextFrame(_follow);
        return;
      }
    }
    final target = controller.position.maxScrollExtent;
    if ((target - controller.position.pixels).abs() < 0.5) {
      _settled();
      return;
    }
    widget.scroll.runProgrammatic(() => controller.jumpTo(target));
    if (++_followPasses >= _maxFollowPasses) {
      _settled();
      return;
    }
    // The content may still grow in the next frame, and its extent is only
    // known then.
    _afterNextFrame(_follow);
  }

  /// The follow reached the tail: a pending finished answer is revealed.
  void _settled() {
    // The follow reached the content, so the arrival it may carry is
    // accounted for, whether the viewport was already there or the follow
    // jumped to it.
    _arrivalPending = false;
    if (!_revealPending || !widget.settled) return;
    _revealPending = false;
    _revealAnswer();
  }

  /// Aligns the start of a finished answer that does not fit the viewport.
  ///
  /// The answer is read while it is revealed, so the control that returns to
  /// the newest content stays hidden until the reader moves.
  void _revealAnswer() {
    if (!widget.scroll.mayFollow) return;
    final context = _answerContext;
    if (context == null || !context.mounted) return;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return;
    final controller = widget.scroll.controller;
    if (!controller.hasClients) return;
    if (box.size.height <= controller.position.viewportDimension) return;
    widget.scroll.runProgrammatic(() {
      Scrollable.ensureVisible(context, alignment: 0, duration: Duration.zero);
    });
    widget.scroll.reveal();
  }

  /// The rows of [items] as [display] shows them.
  List<SessionTimelineRow> _project(
    List<TimelineItem> items,
    _Display display,
  ) => [
    ..._presentation.project(
      items,
      settled: widget.settled,
      showReasoning: display.reasoning,
      showToolCalls: display.tools,
      expandTools: display.expanded,
      renderMode: display.mode,
    ),
    for (final prompt in widget.waiting)
      SessionItemRow(prompt, messageHeader: false),
  ];

  /// The signature of what [rows] show: a hidden call, or a response the
  /// Block render mode still holds, does not arrive. An opened work group
  /// lists its work twice, under its header and in its own rows.
  static List<_ItemSignature> _shownSignature(List<SessionTimelineRow> rows) {
    final shown = <ItemId>{};
    return _contentSignature([
      for (final row in rows)
        for (final item in row.items)
          if (shown.add(item.id)) item,
    ]);
  }

  /// The index of the row of the last assistant answer.
  int? _lastAnswerIndex(List<SessionTimelineRow> rows) {
    for (var i = rows.length - 1; i >= 0; i--) {
      if (rows[i] case SessionItemRow(item: AssistantText())) return i;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final items = widget.items;
    final appearance = ChatAppearance.maybeOf(context);
    final display = (
      reasoning: appearance?.showReasoning ?? true,
      tools: appearance?.showToolCalls ?? true,
      expanded: appearance?.expandedTools ?? true,
      mode: appearance?.renderMode ?? ChatRenderMode.live,
    );
    // What a new display choice shows or hides is not an arrival: the items
    // are compared as the previous choice showed them, so what arrived
    // meanwhile is still told.
    final last = _lastDisplay;
    final before = last == null || last == display
        ? null
        : _shownSignature(_project(items, last));
    final rows = _project(items, display);
    _rows = rows;
    _rowContexts.removeWhere((_, context) => !context.mounted);
    final signature = _shownSignature(rows);
    final now = before ?? signature;
    // Rows that paged in above the rows the previous build saw are history,
    // not an arrival: only what follows them is compared.
    final previous = _lastSignature;
    final kept = previous == null || previous.isEmpty
        ? 0
        : now.indexWhere((s) => s.id == previous.first.id);
    final compared = kept > 0 ? now.sublist(kept) : now;
    if (previous != null &&
        (compared.length > _lastItemCount ||
            (compared.length == _lastItemCount &&
                !listEquals(compared, previous)))) {
      // Content arrived, even if the row that changed is not laid out. A
      // removal is not an arrival.
      _arrivalPending = true;
      // A turn that ran and ended while the session was hidden is offered
      // like one that settled in view, once the follow reaches it.
      if (!_landed && widget.settled) _revealPending = true;
      _afterNextFrame(_contentArrived);
    }
    if (!_landed) {
      // The first build lands on the newest content.
      _landed = true;
      _requestFollow();
    }
    _lastItemCount = signature.length;
    _lastSignature = signature;
    _lastDisplay = display;
    if (!identical(_liveItems.value, items)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _liveItems.value = widget.items;
      });
    }
    final rowIndex = {for (final (i, row) in rows.indexed) row.key: i};
    _placePivot(rows);
    if (items.isEmpty) _fillPages = 0;
    if (widget.onFillOlder != null && widget.scroll.following) {
      _scheduleFillOlder();
    }
    // The answer row sets its context again when the list lays it out.
    _answerContext = null;
    final answerIndex = _lastAnswerIndex(rows);
    final turnTpsByItem = (appearance?.showTokensPerSecond ?? false)
        ? resolveTurnTokensPerSecondByAnswer(
            items,
            // While a turn runs, its finished steps are not the whole turn.
            trailingTurnClosed: widget.settled,
          )
        : const <ItemId, double>{};
    final inlineStats = inlineTurnStatsMessages(items, turnTpsByItem);
    // With no older rows above, the top block opens the center, so a list
    // that fits the screen still shows it; otherwise it tops the older rows.
    final topInCenter = widget.topBuilder != null && _olderCount == 0;
    final leads = <WidgetBuilder>[
      if (topInCenter) widget.topBuilder!,
      widget.headerBuilder,
    ];
    final lead = leads.length;
    final side = timelineSideInset(context);
    return ListenableBuilder(
      listenable: widget.scroll,
      builder: (context, _) => Stack(
        children: [
          Positioned.fill(
            child: NotificationListener<ScrollMetricsNotification>(
              onNotification: _onMetrics,
              child: NotificationListener<ReaderResizeNotification>(
                onNotification: (_) {
                  _onReaderToggle();
                  return true;
                },
                child: NotificationListener<ScrollNotification>(
                  onNotification: _onScroll,
                  // Rows keep what the reader opened while they leave the
                  // lazily built list and come back.
                  child: SessionTimelineScope(
                    items: _liveItems,
                    onReaderToggle: _onReaderToggle,
                    child: PageStorage(
                      bucket: _rowState,
                      child: CustomScrollView(
                        controller: widget.scroll.controller,
                        center: _centerKey,
                        slivers: [
                          if (widget.topBuilder case final top?
                              when _olderCount > 0)
                            SliverToBoxAdapter(
                              child: Padding(
                                padding: EdgeInsets.fromLTRB(side, 16, side, 0),
                                child: top(context),
                              ),
                            ),
                          // Older history, built from the center outwards: index
                          // 0 is the row right above the center.
                          SliverPadding(
                            padding: EdgeInsets.symmetric(horizontal: side),
                            sliver: SliverList(
                              delegate: SliverChildBuilderDelegate(
                                (context, index) => _row(
                                  rows,
                                  _olderCount - 1 - index,
                                  answerIndex,
                                  turnTpsByItem,
                                  inlineStats,
                                ),
                                childCount: _olderCount,
                                findChildIndexCallback: (key) {
                                  final at = rowIndex[key];
                                  return at == null || at >= _olderCount
                                      ? null
                                      : _olderCount - 1 - at;
                                },
                              ),
                            ),
                          ),
                          SliverPadding(
                            key: _centerKey,
                            padding: EdgeInsets.fromLTRB(side, 16, side, 16),
                            sliver: SliverList(
                              delegate: SliverChildBuilderDelegate(
                                (context, index) {
                                  if (index < lead) {
                                    return leads[index](context);
                                  }
                                  return _row(
                                    rows,
                                    _olderCount + index - lead,
                                    answerIndex,
                                    turnTpsByItem,
                                    inlineStats,
                                  );
                                },
                                childCount: rows.length - _olderCount + lead,
                                findChildIndexCallback: (key) {
                                  final at = rowIndex[key];
                                  return at == null || at < _olderCount
                                      ? null
                                      : at - _olderCount + lead;
                                },
                              ),
                            ),
                          ),
                          // Content can scroll clear of the floating action without
                          // giving up any of the timeline viewport beside it.
                          if (_overlayShown && rows.isNotEmpty)
                            const SliverToBoxAdapter(
                              child: SizedBox(height: 56),
                            ),
                          if (rows.isEmpty && widget.emptyBuilder != null)
                            SliverFillRemaining(
                              hasScrollBody: false,
                              child: _EmptySpace(builder: widget.emptyBuilder!),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (widget.olderLoading)
            PositionedDirectional(
              top: 12,
              start: 0,
              end: 0,
              child: Center(child: _olderPill(context)),
            ),
          if (widget.bottomStartOverlay case final overlay?)
            PositionedDirectional(start: 16, bottom: 4, child: overlay),
          if (_showJumpControl ||
              _showJumpToFirst ||
              widget.bottomEndOverlay != null)
            PositionedDirectional(
              top: 0,
              end: 16,
              bottom: _overlayShown ? 4 : 16,
              child: LayoutBuilder(
                builder: (context, constraints) {
                  // Short timelines keep all controls reachable side by side.
                  final horizontal =
                      _overlayShown && constraints.maxHeight < 156;
                  return Align(
                    alignment: AlignmentDirectional.bottomEnd,
                    widthFactor: 1,
                    child: Flex(
                      direction: horizontal ? Axis.horizontal : Axis.vertical,
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        if (_showJumpToFirst)
                          Padding(
                            padding: EdgeInsetsDirectional.only(
                              bottom: horizontal ? 0 : 8,
                              end: horizontal ? 8 : 0,
                            ),
                            child: _jumpToFirst(context),
                          ),
                        if (_showJumpControl) _jumpToLatest(context),
                        if (widget.bottomEndOverlay case final overlay?) ...[
                          if (_overlayShown &&
                              (_showJumpControl || _showJumpToFirst))
                            SizedBox(
                              height: horizontal ? 0 : 8,
                              width: horizontal ? 8 : 0,
                            ),
                          overlay,
                        ],
                      ],
                    ),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }

  /// Places the center: on the first rows the timeline shows, and again on
  /// the window's first row when the center item left the window. The center
  /// is an item, so it stays put while its row joins a run or a work group.
  void _placePivot(List<SessionTimelineRow> rows) {
    final pivot = _pivot;
    final at = pivot == null
        ? -1
        : rows.indexWhere((row) => row.items.any((item) => item.id == pivot));
    if (at >= 0) {
      _olderCount = at;
      return;
    }
    // The pending row holds no item.
    if (pivot != null) _fillPages = 0;
    _pivot = rows.expand((row) => row.items).firstOrNull?.id;
    _olderCount = 0;
  }

  /// One row. Every row has the same shape, so a row keeps its element when
  /// the last answer moves; the answer row keeps its context, so it can be
  /// measured and aligned.
  Widget _row(
    List<SessionTimelineRow> rows,
    int index,
    int? answerIndex,
    Map<ItemId, double> turnTpsByItem,
    Set<MessageRef> inlineStats,
  ) {
    final row = rows[index];
    final isAnswer = index == answerIndex;
    // The match's own row: a search opens a collapsed group to show it.
    final found =
        widget.highlight != null &&
        row is SessionItemRow &&
        row.item.id == widget.highlight;
    return Builder(
      key: row.key,
      builder: (context) {
        if (isAnswer) _answerContext = context;
        _rowContexts[row.key] = context;
        // Always the same shape, so a row keeps its state when a search
        // outlines it.
        return DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: found
              ? BoxDecoration(
                  // Outside the row, so it never covers text that sits
                  // on the page with no card around it.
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
                onTapLink:
                    widget.onTapLink ??
                    (_, href, _) =>
                        unawaited(openExternalMarkdownLink(context, href)),
                errorRecovery: widget.errorRecovery,
                onOpenChild: widget.onOpenChild,
                onTapFilePath: widget.onTapFilePath,
                messageHeader: messageHeader,
                turnTokensPerSecond: turnTpsByItem[item.id],
                showElapsed: !inlineStats.contains(item.meta.message?.message),
                onQuote: widget.onQuote,
                highlighted: found,
                actions:
                    widget.messageActions?.call(item, _turnOf(rows, item)) ??
                    const [],
              ),
            ),
            SessionSubagentCallsRow() => SessionSubagentCalls(
              row: row,
              inlineStats: inlineStats,
              expandedAnchors: _expandedSubagentCalls,
              onOpenChild: widget.onOpenChild,
              onTapLink:
                  widget.onTapLink ??
                  (_, href, _) =>
                      unawaited(openExternalMarkdownLink(context, href)),
            ),
            SessionReportRow() => SessionReportGroup(
              reports: row.reports,
              onOpenChild: widget.onOpenReportChild,
              onTapLink:
                  widget.onTapLink ??
                  (_, href, _) =>
                      unawaited(openExternalMarkdownLink(context, href)),
            ),
            SessionActivityStretchRow() => SessionActivityStretchHeader(
              row: row,
              onToggle: () => _toggle(row.id),
              inlineStats: inlineStats,
            ),
            SessionPendingRow() => const SessionGenerationPlaceholder(),
          },
        );
      },
    );
  }

  Widget _wrap(TimelineItem item, Widget tile) =>
      widget.wrapMessage?.call(item, tile) ?? tile;

  /// The pill shown while an older page is read, like the retained
  /// reference's.
  Widget _olderPill(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      key: const ValueKey('live-older-loading'),
      color: scheme.surfaceContainerHigh,
      shape: const StadiumBorder(),
      elevation: 2,
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: AppIndeterminateRing(
          size: 20,
          strokeWidth: 2.5,
          semanticsLabel: context.v2L10n.liveOlderLoading,
        ),
      ),
    );
  }

  /// Whether the control that returns to the newest content is offered: the
  /// reader is away from the bottom, and the answer shown is not one the
  /// timeline revealed.
  bool get _showJumpControl =>
      !widget.scroll.following && !widget.scroll.revealed;

  /// Whether the control that returns to the first message is offered, far
  /// enough from the bottom to be worth it.
  bool get _showJumpToFirst => widget.scroll.offersJumpToFirst;

  /// The reader asked for the start of the conversation: the follow stops and
  /// the viewport lands on the oldest row the window holds. When an older page
  /// can be read, that one page arrives first and the reader lands on its top,
  /// like the retained reference; the rest still pages in by reaching the top.
  Future<void> _onJumpToFirst() async {
    if (_jumpToFirstPending) return;
    final controller = widget.scroll.controller;
    widget.scroll.markUserIntent();
    if (!controller.hasClients) return;
    // The jump itself asks for nothing: the page this control reads is the
    // one call below, and a layout that lands at the top must not read
    // another.
    _olderArmed = false;
    widget.scroll.runProgrammatic(
      () => controller.jumpTo(controller.position.minScrollExtent),
    );
    final load = widget.onLoadOlder;
    if (load == null) return;
    // The page is read after the request, so the jump waits for it and lands
    // on the first message the window then holds. A move of the reader while
    // it loads cancels the landing instead of pulling the reader back.
    final moves = widget.scroll.readerMoves;
    _jumpToFirstPending = true;
    try {
      await load();
      if (!mounted || !controller.hasClients) return;
      if (_cancelled(moves)) return;
      // The window lays out with the page before the landing reads its first
      // row, and the reader may still move in that frame.
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || !controller.hasClients) return;
      if (_cancelled(moves)) return;
      _olderArmed = false;
      widget.scroll.runProgrammatic(
        () => controller.jumpTo(controller.position.minScrollExtent),
      );
    } finally {
      _jumpToFirstPending = false;
    }
  }

  /// Whether a pending landing on the first message lost the reader: a move
  /// of the list, or a return to the newest content, the timeline's own one
  /// included, which would otherwise pull the reader back to the top.
  bool _cancelled(int moves) =>
      widget.scroll.readerMoves != moves || widget.scroll.following;

  /// The reader asked for the newest content: a finished answer that waited
  /// is not offered on top of it.
  void _onJumpToLatest() {
    _revealPending = false;
    widget.scroll.jumpToLatest();
  }

  /// The control that returns to the first message the window holds.
  Widget _jumpToFirst(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return FloatingActionButton.small(
      key: const ValueKey('live-jump-first'),
      heroTag: 'live-jump-first',
      tooltip: context.v2L10n.chatGoToFirst,
      onPressed: _onJumpToFirst,
      backgroundColor: scheme.surfaceContainerHigh,
      foregroundColor: scheme.onSurfaceVariant,
      child: const Icon(Symbols.arrow_upward_rounded),
    );
  }

  /// The control that returns to the newest content, marked when content
  /// arrived below the reader.
  Widget _jumpToLatest(BuildContext context) {
    final unread = widget.scroll.unreadBelow;
    final scheme = Theme.of(context).colorScheme;
    return FloatingActionButton.small(
      key: const ValueKey('live-jump-latest'),
      heroTag: 'live-jump-latest',
      tooltip: context.v2L10n.chatGoToLatest,
      onPressed: _onJumpToLatest,
      backgroundColor: unread ? scheme.primary : scheme.surfaceContainerHigh,
      foregroundColor: unread ? scheme.onPrimary : scheme.onSurfaceVariant,
      child: Icon(
        unread ? Symbols.mark_chat_unread : Symbols.arrow_downward_rounded,
      ),
    );
  }

  List<SessionTimelineRow>? _turnsOf;
  Map<ItemId, MessageTurn> _turns = const {};

  /// The confirmed user turn [item] belongs to, read once per set of rows.
  MessageTurn _turnOf(List<SessionTimelineRow> rows, TimelineItem item) {
    if (!identical(_turnsOf, rows)) {
      _turnsOf = rows;
      _turns = messageTurns([
        for (final row in rows)
          if (row case SessionItemRow(:final item)) item,
      ]);
    }
    return _turns[item.id] ?? const MessageTurn();
  }
}

/// The block an empty timeline shows, in the space the header leaves: it
/// adds no scroll extent, so it never pushes the header away, and it scales
/// down, or steps aside, when that space is small.
class _EmptySpace extends SingleChildRenderObjectWidget {
  _EmptySpace({required WidgetBuilder builder})
    : super(
        child: LayoutBuilder(
          builder: (context, box) => box.maxHeight < 48
              ? const SizedBox.shrink()
              : Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Center(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: SizedBox(
                        width: max(0, box.maxWidth - 32),
                        child: Center(child: builder(context)),
                      ),
                    ),
                  ),
                ),
        ),
      );

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderNoIntrinsicHeight();
}

/// A box that asks for no height of its own, so the remaining space alone
/// sizes it.
class _RenderNoIntrinsicHeight extends RenderProxyBox {
  @override
  double computeMinIntrinsicHeight(double width) => 0;

  @override
  double computeMaxIntrinsicHeight(double width) => 0;
}

/// What the timeline keeps with its scroll while it is not shown: the center
/// row, the signature of the rows it last saw and whether the session was
/// settled then.
typedef _Memory = ({
  ItemId? pivot,
  List<_ItemSignature>? signature,
  _Display? display,
  bool settled,
});

/// What the reader chose to show: reasoning, tool calls and the render mode.
typedef _Display = ({
  bool reasoning,
  bool tools,
  bool expanded,
  ChatRenderMode mode,
});

/// A signature of one item: its identity, its known status, the content it
/// carries that can change and the outcome it carries, when it has one. A
/// change means content arrived.
///
/// The content is the value itself, not its size: a replacement of the same
/// size is a change too, and the reader has to be told about it. The
/// comparison costs the size of the content when the items are rebuilt, as
/// a rehydration does; the rows that did not change keep the same string.
typedef _ItemSignature = ({
  ItemId id,
  ItemStatus? status,
  String? text,
  OutcomeKind? outcome,
  int? exitCode,
  Object? payload,
});

/// The signature of every resident item, so a change in any of them — not
/// only in the last — is an arrival.
List<_ItemSignature> _contentSignature(List<TimelineItem> items) =>
    items.map(_itemSignature).toList(growable: false);

/// The signature of one item.
///
/// The generation is not part of it: a rehydration gives the item a new
/// generation without any new content, and the reader must not be told that
/// something arrived.
_ItemSignature _itemSignature(TimelineItem item) => (
  id: item.id,
  status: item.status.known,
  text: switch (item) {
    AssistantText(:final text) => text,
    Reasoning(:final text) => text,
    UserInput(:final text) => text,
    Notice(:final text) => text,
    TurnOutcome(:final reason) => reason,
    UnknownItem(:final fallbackText) => fallbackText,
    // The rows show these on demand, so a change in them is content too.
    ShellRun(:final outputText, :final exitToken) =>
      exitToken == null ? outputText : '$exitToken\n$outputText',
    ToolCall(:final error) => error?.rawMessage,
  },
  // The outcome the row shows, which the reason behind it does not replace.
  outcome: switch (item) {
    TurnOutcome(:final kind) => kind.known,
    _ => null,
  },
  exitCode: switch (item) {
    ShellRun(:final exitCode) => exitCode,
    Notice(:final shellReport?) => shellReport.exitCode,
    _ => null,
  },
  // A tool's input, output and runtime facts, compared by value: a re-read
  // that brings the same values back is not an arrival. A failed turn's error
  // card too.
  payload: switch (item) {
    ToolCall(
      :final input,
      :final output,
      :final outputRef,
      :final error,
      :final runFacts,
      :final label,
    ) =>
      (input, output, outputRef, error?.details, runFacts, label),
    Notice(:final shellReport?) => shellReport,
    TurnOutcome(:final error) => (error?.kind.value, error?.rawMessage),
    _ => null,
  },
);
