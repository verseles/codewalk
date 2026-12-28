import 'dart:async';
import 'dart:math';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/foundation.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../shared/rendering/reading_place.dart';
import '../../shared/theme/chat_appearance.dart';
import 'message_action_bar.dart';
import 'session_error_card.dart';
import 'session_live_scroll.dart';
import 'session_message_turn.dart';
import 'session_pinned_media.dart';
import 'session_pinned_prompt.dart';
import 'session_timeline_controls.dart';
import 'session_timeline_place.dart';
import 'session_timeline_projection.dart';
import 'session_timeline_signature.dart';
import 'session_timeline_tile.dart';
import 'session_timeline_view.dart';
import 'session_timeline_window.dart';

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
/// A long conversation loads its newest messages only (#658): older resident
/// items leave the rows while the reader follows the newest content, and come
/// back, before any page of the harness, when the reader scrolls up.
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
    this.bottomEndAction,
    this.balloon,
    this.bottomStartOverlay,
    this.emptyBuilder,
    this.messageActions,
    this.wrapMessage,
    this.onQuote,
    this.highlight,
    this.reveals = 0,
    this.tailClosed = true,
    this.prompt,
    this.onShowPrompt,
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

  /// A control right above [bottomEndOverlay] (#667); null for none.
  final Widget? bottomEndAction;

  /// What [bottomEndAction] has to say; null for nothing.
  final Widget? balloon;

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

  /// Whether the last turn is whole; one cut by the end of [items] is not.
  final bool tailClosed;

  /// The last message the person sent, on one line at the top while its row is
  /// not on the screen (#731); null for none.
  final UserInput? prompt;

  /// Takes the reader to the pinned prompt.
  final ValueChanged<UserInput>? onShowPrompt;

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

  /// The prompt pinned at the top and whether it shows (#731, #757).
  final _pinned = TimelinePinnedPrompt();

  /// The audio or video that plays, and the way back to it (#750).
  late final _media = TimelinePinnedMedia(
    scroll: () => widget.scroll,
    places: _places,
    rows: () => mounted ? _rows : const [],
  );

  void _syncPrompt() => _pinned.sync(
    controller: widget.scroll.controller,
    rows: _rows,
    items: widget.items,
    places: _places,
    center: _olderCount,
    to: _screenEnd,
    fallback: widget.prompt,
    enabled: widget.onShowPrompt != null,
    busy: _centerMoved || _followScheduled,
    onShown: () => widget.scroll.clearRevealed(_answerContext),
  );

  void _tapPrompt(UserInput prompt) =>
      widget.scroll.isPast && timelineIndexOf(widget.items, prompt.id) >= 0
      ? unawaited(_reveal(prompt.id, matchHighlight: false))
      : widget.onShowPrompt?.call(prompt);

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

  /// The signature of every loaded item the previous build saw, so the
  /// arrival of content is known from the items themselves, even when the row
  /// that changed is not laid out.
  List<TimelineItemSignature>? _lastSignature;

  /// The resident items the previous build saw.
  List<TimelineItem> _lastItems = const [];

  /// What the previous signature showed: a change of it is the reader's
  /// choice, not an arrival.
  TimelineDisplay? _lastDisplay;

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
  ///
  /// The row's key goes with the item it opens with: a call of an opened
  /// group has a row of its own, below the header that opens with it too.
  ({ItemId item, Key row})? _pivot;

  /// Names the two lists around the center. A list keeps the offset each
  /// index had, so a center that restarts, or moves to a row the center list
  /// has not built, needs new ones; [_places] takes the rows along.
  int _lists = 0;

  /// The rows read above the center so far, in chronological order.
  int _olderCount = 0;

  /// The first resident item loaded into the rows; null when all of them are.
  ItemId? _from;

  /// How many loads an unload keeps: more than one once so little content did
  /// not fill the screen, as work that collapsed into a few rows.
  int _units = 1;

  /// Whether an unload moved the center to a row on the screen. The header
  /// then tops the older rows, so that row opens the center sliver and keeps
  /// its element.
  bool _rebased = false;

  /// An unload measured after a layout, for the next build to apply: the
  /// first item it keeps, the new center, if it moves, and what that adds to
  /// the offset.
  ({ItemId from, ({ItemId item, Key row})? pivot, double shift})? _cut;

  /// Whether this frame already loaded resident rows.
  bool _residentLoaded = false;

  /// Whether this frame already moved the center, so the last layout no longer
  /// tells where the rows are.
  bool _centerMoved = false;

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
    widget.scroll.loadThrough = _loadThrough;
    if (widget.scroll.timelineMemory case final TimelineMemory memory) {
      // The session is shown again: the rows open around the same center, so
      // the kept offset is the reader's place, and what changed while it was
      // hidden is told as it would have been while it was shown.
      _units = memory.units;
      if (widget.scroll.following &&
          timelineOverloaded(widget.items, memory.from, units: _units)) {
        // It outgrew its rows while hidden, and its reader follows the
        // newest content: only that is loaded.
        _land();
      } else {
        _pivot = memory.pivot;
        _from = memory.from;
        _rebased = memory.rebased;
      }
      _lastSignature = memory.signature;
      _lastItems = memory.items;
      _lastDisplay = memory.display;
      if (!widget.scroll.following) {
        _rows = memory.rows;
        _olderCount = memory.olderCount;
        _left = memory.screen;
      }
      if (memory.settled != widget.settled) _settledChanged();
    } else {
      _revealPending = widget.settled;
    }
  }

  /// Whether the floating action shows, so its room is kept.
  bool get _overlayShown =>
      widget.bottomEndOverlay != null &&
      (widget.bottomEndOverlayShown?.value ?? true);

  /// How many floating controls show at the end.
  int get _controls =>
      (_overlayShown ? 1 : 0) + (widget.bottomEndAction == null ? 0 : 1);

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
      if (old.scroll.loadThrough == _loadThrough) old.scroll.loadThrough = null;
      widget.scroll.loadThrough = _loadThrough;
      _media.leave(old.scroll);
      _fillPages = 0;
      _from = null;
      _units = 1;
      _cut = null;
    }
    if (old.settled != widget.settled) _settledChanged();
    if (old.prompt?.id != widget.prompt?.id) _afterNextFrame(_syncPrompt);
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

  /// Which rows are built, and where.
  final _places = TimelineRowPlaces();

  /// The rows of the last build, and the ones they are the end of: every row
  /// from the start of the turn that holds the first one.
  List<SessionTimelineRow> _rows = const [];
  List<SessionTimelineRow> _projected = const [];

  /// The rows on the screen when the timeline was last left by a reader away
  /// from the newest content.
  List<TimelineRowPlace> _left = const [];

  /// Each reveal supersedes the one before.
  int _revealRun = 0;

  /// Brings the row of [target] into view (#462). A finished turn's work
  /// collapsed behind its answer is opened, so the match itself shows. The
  /// list builds rows lazily, so it pages toward the row, one viewport at a
  /// time, for as long as that moves it, until the row is built, then
  /// aligns it near the top. Its moves are the timeline's own: they load no
  /// older page, and the follow stays off until the reader moves the list.
  /// A newer search, a closed search or the reader's own scroll stops it.
  Future<void> _reveal(ItemId target, {bool matchHighlight = true}) async {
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
          (matchHighlight && widget.highlight != target) ||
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
        if (index < 0) {
          // An unloaded match is loaded first.
          if (!(scroll.loadThrough?.call(target) ?? false)) return;
          await WidgetsBinding.instance.endOfFrame;
          continue;
        }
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
      final shown = _places.contextOf(rows[index]);
      // A row that plays may be built and still not laid out.
      if (shown != null && shown.mounted && _places.lays(rows[index])) {
        final isPrompt = switch (rows[index]) {
          SessionItemRow(:final UserInput item) when isPinnablePrompt(item) =>
            scroll.pinnedMediaTop == 0 && _media.controller.current == null,
          _ => false,
        };
        scroll.runProgrammatic(
          () => Scrollable.ensureVisible(
            shown,
            alignment: isPrompt ? 0.0 : 0.24,
            duration: Duration.zero,
          ),
        );
        return scroll.keepBelow(shown, isPrompt ? 0 : SessionPinnedPrompt.height);
      }
      if (!_places.pageToward(scroll, rows, index)) return;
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
  void deactivate() {
    // The rows are gone when the state is disposed.
    final end = _screenEnd;
    _left =
        widget.scroll.following ||
            widget.scroll.controller.positions.length != 1
        ? const []
        : [
            for (final row in _onScreen())
              if (row.offset < end) row,
          ];
    super.deactivate();
  }

  @override
  void dispose() {
    widget.bottomEndOverlayShown?.removeListener(_overlayChanged);
    _liveItems.dispose();
    _pinned.dispose();
    _media.dispose();
    widget.scroll.controller.removeListener(widget.scroll.onViewportChanged);
    if (widget.scroll.loadThrough == _loadThrough) {
      widget.scroll.loadThrough = null;
    }
    widget.scroll.timelineMemory = (
      pivot: _pivot,
      from: _from,
      rebased: _rebased,
      units: _units,
      rows: _rows,
      olderCount: _olderCount,
      screen: _left,
      signature: _lastSignature,
      items: _lastItems,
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
    if (notification is ScrollUpdateNotification) {
      // The rows a move of the timeline reaches are laid out after it.
      widget.scroll.programmatic ? _afterNextFrame(_syncPrompt) : _syncPrompt();
    }
    if (notification is UserScrollNotification) {
      final direction = notification.direction;
      if (direction == ScrollDirection.idle) {
        widget.scroll.onViewportChanged();
      } else if (widget.scroll.canMove(direction)) {
        widget.scroll.markUserIntent();
      }
    } else if (notification is ScrollStartNotification) {
      _readerDrag = notification.dragDetails != null;
    } else if (notification is ScrollEndNotification) {
      widget.scroll.onViewportChanged();
      if (!widget.scroll.programmatic) _afterNextFrame(_tidy);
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
  ///
  /// Resident rows come first, a viewport ahead, so a fling does not stop
  /// where the loaded rows end.
  void _considerOlder(ScrollMetrics metrics) {
    final fromTop = metrics.pixels - metrics.minScrollExtent;
    if (_from != null) {
      if (_residentLoaded || fromTop >= metrics.viewportDimension) return;
      _residentLoaded = true;
      _olderArmed = true;
      setState(_loadResident);
      _afterNextFrame(() {
        _residentLoaded = false;
        final controller = widget.scroll.controller;
        // Still at the top once the last of them came: the harness has more.
        if (!widget.scroll.following && controller.hasClients) {
          _considerOlder(controller.position);
        }
      });
      return;
    }
    if (fromTop > _topRearm) {
      _olderArmed = true;
      return;
    }
    final load = widget.onLoadOlder;
    if (!_olderArmed || fromTop > _topReach || load == null) return;
    _olderArmed = false;
    unawaited(load());
  }

  /// Takes back the resident rows right before the loaded ones.
  void _loadResident() => _from = timelineLoadedFrom(
    widget.items,
    end: timelineIndexOf(widget.items, _from),
  );

  /// Loads the rows from a little before [id] on, when it is resident and
  /// unloaded.
  bool _loadThrough(ItemId id) {
    final at = timelineIndexOf(widget.items, id);
    if (at < 0 || at >= timelineIndexOf(widget.items, _from)) return false;
    _cut = null;
    setState(() => _from = timelineLoadedFrom(widget.items, end: at));
    return true;
  }

  /// The reader opened or closed a row's content: the growth that makes is
  /// the reader's own, so the follow does not chase it, and no unload that
  /// waits moves it.
  ///
  /// A row above the center grows upwards, which would carry its header away:
  /// the first row on the screen becomes the center, so [pressed] and all
  /// that follows grow downwards.
  void _onReaderToggle([Key? pressed]) {
    _lastMaxScrollExtent = null;
    _cut = null;
    final at = _rows.indexWhere((row) => row.key == pressed);
    if (at < 0 || at >= _olderCount) return;
    if (_onScreen().firstOrNull case final first?) {
      setState(() => _centerOn(first));
    }
  }

  /// [_onReaderToggle] for the long message that shows [context], with the
  /// place moved [by] with it.
  void _onReaderResize(BuildContext context, double by) {
    final row = _places.rowOf(context);
    _onReaderToggle(row);
    // A row still above the center keeps its end in place by itself.
    final below = _rows.indexWhere((shown) => shown.key == row) >= _olderCount;
    widget.scroll.holdResize(below ? by : 0);
    _afterNextFrame(widget.scroll.leaveIfAway);
  }

  /// The loaded rows from the first one on the screen on, as the last layout
  /// placed them; none when it no longer tells.
  List<TimelineRowPlace> _onScreen() {
    if (!_landed) return _left;
    final controller = widget.scroll.controller;
    if (_centerMoved || !controller.hasClients) return const [];
    return _places.onScreen(
      _rows,
      center: _olderCount,
      pixels: controller.position.pixels,
    );
  }

  /// The offset where the screen ends.
  double get _screenEnd {
    final controller = widget.scroll.controller;
    if (!controller.hasClients) return double.infinity;
    final position = controller.position;
    return position.hasViewportDimension
        ? position.pixels + position.viewportDimension
        : double.infinity;
  }

  /// Makes [row] the center, showing where the last layout had its offset.
  void _centerOn(TimelineRowPlace row) {
    final (:at, :offset) = row;
    final item = _rows[at].items.firstOrNull;
    if (item == null) return;
    _pivot = (item: item.id, row: _rows[at].key);
    _olderCount = at;
    _rebased = true;
    _lists++;
    _moved();
    widget.scroll.shift(SessionTimelineList.centerTop - offset);
  }

  void _toggle(String id) {
    _onReaderToggle(ValueKey(id));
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
    _closeGap();
    _afterNextFrame(_syncPrompt);
    if (_from != null
        ? extent - notification.metrics.minScrollExtent <= _topRearm
        : widget.scroll.following && widget.onFillOlder != null) {
      _scheduleFillOlder();
    }
    return false;
  }

  void _scheduleFillOlder() {
    if (_fillScheduled ||
        (_from == null &&
            (_fillInFlight ||
                _fillPages >= _maxFillPages ||
                widget.onFillOlder == null ||
                !widget.scroll.following))) {
      return;
    }
    _fillScheduled = true;
    _afterNextFrame(() {
      _fillScheduled = false;
      _maybeFillOlder();
    });
  }

  void _maybeFillOlder() {
    if (_from != null) {
      _fillResident();
      return;
    }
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

  /// Takes back resident rows while the loaded ones do not fill the screen,
  /// and keeps as many from then on, so the next unload does not undo it.
  void _fillResident() {
    final controller = widget.scroll.controller;
    if (!controller.hasClients) return;
    final position = controller.position;
    if (position.maxScrollExtent - position.minScrollExtent > _topRearm) {
      return;
    }
    setState(() {
      _loadResident();
      do {
        _units++;
      } while (timelineOverloaded(widget.items, _from, units: _units));
      if (widget.scroll.following) _recenter();
    });
    // Rows that still fit the screen change no metrics.
    if (_from != null) _scheduleFillOlder();
  }

  /// Opens the center on the first loaded row again and lands on the newest
  /// content.
  void _recenter() {
    _restartCenter();
    _land();
  }

  /// Opens the center on the first loaded row again, whatever place the last
  /// layout gave it.
  void _restartCenter() {
    _cut = null;
    _pivot = null;
    _moved();
  }

  void _moved() {
    _centerMoved = true;
    _afterNextFrame(() => _centerMoved = false);
  }

  /// Lands the next layout on the newest content. A reader's scroll in
  /// progress ends there, and the next one is told apart from the landing.
  void _land() {
    widget.scroll.startOver();
    _afterNextFrame(() {
      final controller = widget.scroll.controller;
      if (!controller.hasClients) return;
      final position = controller.position;
      if (position.isScrollingNotifier.value) {
        widget.scroll.runProgrammatic(
          () => position.jumpTo(position.maxScrollExtent),
        );
      }
      widget.scroll.onViewportChanged();
    });
    if (widget.scroll.following) _requestFollow();
  }

  /// Leaves no blank space under the newest row: once the rows after the
  /// center no longer fill the viewport, as when their work collapses or the
  /// keyboard closes, the older ones above it have to.
  bool _closeGap() {
    final controller = widget.scroll.controller;
    if (_olderCount == 0 || !controller.hasClients) return false;
    final position = controller.position;
    if (position.maxScrollExtent > 0 ||
        position.pixels < position.maxScrollExtent ||
        position.isScrollingNotifier.value) {
      return false;
    }
    setState(_recenter);
    return true;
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

  /// The follow reached the tail: a pending finished answer is revealed, and
  /// the oldest rows are unloaded.
  void _settled() {
    // The follow reached the content, so the arrival it may carry is
    // accounted for, whether the viewport was already there or the follow
    // jumped to it.
    _arrivalPending = false;
    if (_revealPending && widget.settled) {
      _revealPending = false;
      _revealAnswer();
    }
    _tidy();
  }

  void _tidy() {
    if (!_closeGap()) _unloadOlder();
    _syncPrompt();
  }

  /// Unloads the oldest rows once too many are loaded (#658), while the
  /// reader is at the newest content and nothing moves the list.
  ///
  /// No row that is laid out goes. The first of them becomes the center, and
  /// the offset moves by as much as it does, so what is on the screen neither
  /// moves nor is built again. The next build applies it ([_applyCut]).
  void _unloadOlder() {
    final items = widget.items;
    if (!_mayUnload) return;
    // While a control or a text in the timeline holds the focus, both limits
    // double.
    final busy =
        FocusManager.instance.primaryFocus?.context
            ?.findAncestorStateOfType<_SessionLiveTimelineState>() ==
        this;
    if (!timelineOverloaded(
      items,
      _from,
      units: busy ? 2 * _units + 1 : _units,
    )) {
      return;
    }
    final rows = _rows;
    bool built(SessionTimelineRow row) => _places.contextOf(row) != null;
    final top = rows.lastIndexWhere((row) => !_places.lays(row)) + 1;
    // A row kept alive above, as by its open menu, would be lost.
    if (top == rows.length ||
        rows
            .take(top)
            .where(built)
            .any(
              (row) =>
                  lazyListPlace(
                    _places.contextOf(row)!.findRenderObject(),
                  )?.keptAlive ??
                  false,
            )) {
      return;
    }
    final center = rows[top].items.firstOrNull?.id;
    if (center == null) return;
    final from = timelineUnloadTo(
      items,
      rows,
      from: _from,
      laidOut: center,
      units: _units,
    );
    if (from == null) return;
    if (top <= _olderCount) {
      setState(() => _cut = (from: from, pivot: null, shift: 0));
      return;
    }
    final box = _places.contextOf(rows[top])!.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return;
    // From the layout alone: the follow may have moved the offset since.
    final at = RenderAbstractViewport.of(box).getOffsetToReveal(box, 0).offset;
    setState(
      () => _cut = (
        from: from,
        pivot: (item: center, row: rows[top].key),
        shift: SessionTimelineList.centerTop - at,
      ),
    );
  }

  /// Whether an unload cannot take anything from the reader now.
  bool get _mayUnload {
    final scroll = widget.scroll;
    return scroll.following &&
        scroll.controller.hasClients &&
        scroll.atBottom &&
        !scroll.userScrolling &&
        !scroll.controller.position.isScrollingNotifier.value &&
        widget.highlight == null &&
        !_jumpToFirstPending;
  }

  /// Applies the unload that waits, unless the reader or the conversation
  /// moved on since it was measured.
  void _applyCut() {
    final cut = _cut;
    _cut = null;
    if (cut == null || !_mayUnload) return;
    final items = widget.items;
    if (timelineIndexOf(items, cut.from) < 0) return;
    if (cut.pivot case final pivot?) {
      if (timelineIndexOf(items, pivot.item) < 0) return;
      _pivot = pivot;
      _rebased = true;
      widget.scroll.shift(cut.shift);
      // What arrives with it is followed in the same layout.
      _land();
    }
    _from = cut.from;
    _requestFollow();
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
    // Its start is read below the prompt that stays at the top.
    final prompt = widget.prompt != null && widget.onShowPrompt != null;
    final top =
        widget.scroll.pinnedMediaTop +
        (prompt ? SessionPinnedPrompt.height : 0.0);
    if (box.size.height <= controller.position.viewportDimension - top) return;
    widget.scroll.runProgrammatic(
      () => Scrollable.ensureVisible(context, duration: Duration.zero),
    );
    widget.scroll.reveal();
    if (top > 0) widget.scroll.clearRevealed(context, prompt: prompt);
  }

  /// The rows of [items] from [start] on as [display] shows them.
  List<SessionTimelineRow> _project(
    List<TimelineItem> items,
    int start,
    TimelineDisplay display,
  ) => [
    ..._presentation.project(
      start == 0 ? items : items.sublist(start),
      before: items.take(start),
      settled: widget.settled,
      showReasoning: display.reasoning,
      showToolCalls: display.tools,
      expandTools: display.expanded,
      renderMode: display.mode,
    ),
    for (final prompt in widget.waiting)
      SessionItemRow(prompt, messageHeader: false),
  ];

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
    _applyCut();
    if (timelineIndexOf(items, _from) < 0) _from = null;
    bool gone(ItemId? id) =>
        timelineIndexOf(items, id) < 0 &&
        !widget.waiting.any((prompt) => prompt.id == id);
    final pivot = _pivot?.item;
    final centerLost = gone(pivot);
    final following = widget.scroll.following;
    final placed = _onScreen();
    final end = _screenEnd;
    // An undo took the center and all that followed it. The new end is the
    // place of a reader who followed, or who saw some of that.
    final undone =
        centerLost &&
        pivot != null &&
        _lastItems.isNotEmpty &&
        timelineIndexOf(items, _lastItems.last.id) < 0 &&
        (following ||
            placed.isEmpty ||
            placed.any(
              (place) =>
                  place.offset < end &&
                  _rows[place.at].items.isNotEmpty &&
                  gone(_rows[place.at].items.first.id),
            ));
    // Too few of the loaded rows may be left to fill the screen.
    if (undone) _from = null;
    if (centerLost &&
        _from == null &&
        (following || undone) &&
        timelineOverloaded(items, _from, units: _units)) {
      // A conversation shown for the first time, or replaced, opens with its
      // newest messages.
      _from = timelineLoadedFrom(items, end: items.length, units: _units);
      if (_landed && !undone) _land();
    }
    if (undone) _land();
    final start = timelineTurnStart(items, _from);
    final before = last == null || last == display
        ? null
        : timelineShownSignature(_project(items, start, last));
    final projected = _projected = _project(items, start, display);
    // A row that stands for more than the first loaded item is loaded whole.
    final loaded = max(0, timelineRowAt(items, projected, _from));
    if (_from != null) {
      _from = projected.elementAtOrNull(loaded)?.items.firstOrNull?.id;
    }
    final rows = loaded == 0 ? projected : projected.sublist(loaded);
    final old = _rows;
    final center = _olderCount;
    final returned = !_landed;
    _rows = rows;
    _places.prune();
    final signature = timelineShownSignature(rows);
    if (timelineArrived(
      _lastSignature,
      before ?? signature,
      known: _lastItems,
    )) {
      // Content arrived, even if the row that changed is not laid out.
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
    _lastSignature = signature;
    _lastItems = items;
    _lastDisplay = display;
    if (!identical(_liveItems.value, items)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _liveItems.value = widget.items;
      });
    }
    _placePivot(rows);
    // The first older rows came above the center: the header goes to the top
    // of them, which takes its height from the center.
    final headed = !_rebased && _olderCount > 0;
    // Rows between the center and a reader away from the newest content left,
    // joined a group, or may have changed while the timeline was not shown:
    // the place holds.
    if (timelineHeldRow(
          items,
          old: old,
          oldCenter: center,
          screen: undone || (following && !headed) ? const [] : placed,
          now: rows,
          center: _olderCount,
          resized: headed || returned,
        )
        case final held?) {
      _centerOn(held);
      if (following) _land();
    }
    if (items.isEmpty) _fillPages = 0;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _syncPrompt();
    });
    if (widget.onFillOlder != null && widget.scroll.following) {
      _scheduleFillOlder();
    }
    // The answer row sets its context again when the list lays it out.
    _answerContext = null;
    final answerIndex = timelineLastAnswer(rows);
    final shown = start == 0 ? items : items.sublist(start);
    final turnTpsByItem = (appearance?.showTokensPerSecond ?? false)
        ? resolveTurnTokensPerSecondByAnswer(
            shown,
            // While a turn runs, its finished steps are not the whole turn.
            trailingTurnClosed: widget.settled && widget.tailClosed,
          )
        : const <ItemId, double>{};
    final inlineStats = inlineTurnStatsMessages(shown, turnTpsByItem);
    // With no older rows above, the top block opens the center, so a list
    // that fits the screen still shows it; otherwise it tops the older rows.
    // It speaks of what lies before the resident rows, so it waits for them.
    final top = _from == null ? widget.topBuilder : null;
    final leads = <WidgetBuilder>[
      if (!_rebased) ...[if (_olderCount == 0) ?top, widget.headerBuilder],
    ];
    final aboveOlder = <WidgetBuilder>[
      if (_rebased || _olderCount > 0) ?top,
      if (_rebased) widget.headerBuilder,
    ];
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
                    onReaderToggle: (context) =>
                        _onReaderToggle(_places.rowOf(context)),
                    onReaderResize: _onReaderResize,
                    child: PageStorage(
                      bucket: _rowState,
                      child: _media.scope(
                        child: SessionTimelineList(
                          controller: widget.scroll.controller,
                          lists: _lists,
                          rows: rows,
                          olderCount: _olderCount,
                          leads: leads,
                          aboveOlder: aboveOlder,
                          rowBuilder: (index) => _row(
                            rows,
                            index,
                            answerIndex,
                            turnTpsByItem,
                            inlineStats,
                          ),
                          controls: _controls,
                          emptyBuilder: widget.emptyBuilder,
                          covered: _pinned.away,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          PositionedDirectional(
            top: 0,
            start: 0,
            end: 0,
            child: SessionPinnedBars(
              pinnedPrompt: _pinned.prompt,
              promptAway: _pinned.away,
              onShowPrompt: widget.onShowPrompt == null ? null : _tapPrompt,
              media: _media,
              olderLoading: widget.olderLoading,
            ),
          ),
          if (widget.bottomStartOverlay case final overlay?)
            PositionedDirectional(start: 16, bottom: 4, child: overlay),
          if (_showJumpControl ||
              _showJumpToFirst ||
              widget.bottomEndAction != null ||
              widget.balloon != null ||
              widget.bottomEndOverlay != null)
            PositionedDirectional(
              top: 0,
              end: 16,
              bottom: _controls > 0 ? 4 : 16,
              child: SessionTimelineControls(
                overlay: widget.bottomEndOverlay,
                overlayShown: _overlayShown,
                action: widget.bottomEndAction,
                balloon: widget.balloon,
                unread: widget.scroll.unreadBelow,
                onJumpToFirst: _showJumpToFirst ? _onJumpToFirst : null,
                onJumpToLatest: _showJumpControl ? _onJumpToLatest : null,
              ),
            ),
        ],
      ),
    );
  }

  /// Places the center: on the first rows the timeline shows, and again on
  /// the window's first row when the center item left the window. The center
  /// is an item, so it stays put while its row joins a run or a work group;
  /// then the item that opens that row takes over, so the group's header stays
  /// the center when it opens.
  void _placePivot(List<SessionTimelineRow> rows) {
    final pivot = _pivot;
    var at = rows.indexWhere((row) => row.key == pivot?.row);
    if (at < 0) at = timelineRowAt(widget.items, rows, pivot?.item);
    if (at >= 0) {
      _pivot = (item: rows[at].items.first.id, row: rows[at].key);
      _olderCount = at;
      return;
    }
    _rebased = false;
    if (pivot != null) _fillPages = 0;
    _olderCount = 0;
    // The pending row holds no item.
    final first = rows.where((row) => row.items.isNotEmpty).firstOrNull;
    _pivot = first == null
        ? null
        : (item: first.items.first.id, row: first.key);
    if (first != null) _lists++;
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
        return PinnedMediaOwnerScope(
          ownerKey: row.key,
          child: SessionTimelineRowView(
            key: _places.keyOf(row),
            timeline: widget,
            row: row,
            found: found,
            turnTpsByItem: turnTpsByItem,
            inlineStats: inlineStats,
            turnOf: _turnOf,
            expandedSubagentCalls: _expandedSubagentCalls,
            onToggleGroup: _toggle,
          ),
        );
      },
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
    // Every resident row is loaded, and the first one opens the center, so
    // the landing builds no row in between.
    setState(() {
      _from = null;
      _restartCenter();
    });
    widget.scroll.startAtFirst();
    final load = widget.onLoadOlder;
    if (load == null) return widget.scroll.keepAtFirst();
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
      await widget.scroll.keepAtFirst();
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
    if (widget.scroll.isPast) return widget.scroll.jumpToLatest();
    _revealPending = false;
    _cut = null;
    final items = widget.items;
    // What plays keeps its row, and so its line at the top (#750).
    if (_media.controller.current != null ||
        !timelineOverloaded(items, _from, units: _units)) {
      widget.scroll.jumpToLatest();
      return;
    }
    // Only the newest messages are laid out, not all that lie in between.
    setState(() {
      _from = timelineLoadedFrom(items, end: items.length, units: _units);
      _restartCenter();
    });
    widget.scroll.jumpToLatest(move: false);
    _land();
  }

  List<SessionTimelineRow>? _turnsOf;
  Map<ItemId, MessageTurn> _turns = const {};

  /// The confirmed user turn [item] belongs to, read once per set of rows.
  /// Its prompt may be unloaded.
  MessageTurn _turnOf(TimelineItem item) {
    if (!identical(_turnsOf, _projected)) {
      _turnsOf = _projected;
      _turns = messageTurns([
        for (final row in _projected)
          if (row case SessionItemRow(:final item)) item,
      ]);
    }
    return _turns[item.id] ?? const MessageTurn();
  }
}
