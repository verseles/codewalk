import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/widgets.dart';

import '../../shared/rendering/reading_place.dart';
import '../../shared/theme/chat_appearance.dart';
import 'session_live_scroll.dart';
import 'session_timeline_projection.dart';
import 'session_timeline_signature.dart';
import 'session_timeline_view.dart';
import 'session_timeline_window.dart';

/// A row the last layout placed: its index and its offset in the list.
typedef TimelineRowPlace = ({int at, double offset});

/// The rows of the live timeline that are built, and where.
///
/// Each one has a global key, so it keeps its element, with its focus and
/// what is open in it, when it goes from one side of the center to the other.
final class TimelineRowPlaces {
  final _keys = <Key, GlobalKey>{};

  /// The global key of what [row] shows.
  GlobalKey keyOf(SessionTimelineRow row) => _keys[row.key] ??= GlobalKey();

  /// The context of [row] while the list builds it.
  BuildContext? contextOf(SessionTimelineRow row) =>
      _keys[row.key]?.currentContext;

  /// Whether the list lays [row] out now, and not only keeps it alive.
  bool lays(SessionTimelineRow row) {
    final box = contextOf(row)?.findRenderObject();
    return box != null && !(lazyListPlace(box)?.keptAlive ?? true);
  }

  /// Moves the list one step toward the row at [index] of [rows], which it
  /// has not built: almost a viewport, so nothing is skipped. False when it
  /// cannot move that way.
  bool pageToward(
    SessionLiveScroll scroll,
    List<SessionTimelineRow> rows,
    int index,
  ) {
    if (!scroll.controller.hasClients) return false;
    final first = rows.indexWhere(lays);
    if (first < 0) return false;
    final position = scroll.controller.position;
    final step = position.viewportDimension * 0.9 * (index < first ? -1 : 1);
    final to = (position.pixels + step).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    if (to == position.pixels) return false;
    scroll.runProgrammatic(() => position.jumpTo(to));
    return true;
  }

  /// Forgets the rows no longer built.
  void prune() => _keys.removeWhere((_, key) => key.currentContext == null);

  /// The key of the row that shows [context].
  Key? rowOf(BuildContext context) {
    Key? found;
    context.visitAncestorElements((element) {
      final key = element.widget.key;
      if (key is GlobalKey) {
        for (final MapEntry(key: row, :value) in _keys.entries) {
          if (value == key) found = row;
        }
      }
      return found == null;
    });
    return found;
  }

  /// Where [row] starts and ends in the list, one of the [older] rows or not;
  /// null while the list does not lay it out.
  ({double offset, double end})? placeOf(
    SessionTimelineRow row, {
    required bool older,
  }) {
    final box = contextOf(row)?.findRenderObject();
    final place = lazyListPlace(box);
    final from = place?.layoutOffset;
    if (box is! RenderBox ||
        !box.hasSize ||
        place == null ||
        place.keptAlive ||
        from == null) {
      return null;
    }
    // The rows before the center are laid out from it upwards.
    final offset = older
        ? -from - box.size.height
        : SessionTimelineList.centerTop + from;
    return (offset: offset, end: offset + box.size.height);
  }

  /// Whether nothing of what stands for [id] lies between [from] and [to].
  bool away(
    List<SessionTimelineRow> rows,
    ItemId id, {
    required int center,
    required double from,
    required double to,
  }) {
    final at = timelineRowOf(rows, id);
    final place = at < 0 ? null : placeOf(rows[at], older: at < center);
    return place == null || place.end <= from || place.offset >= to;
  }

  /// The rows of [rows] placed from the first one on the screen on, with the
  /// list at [pixels] and the one at [center] opening the center.
  ///
  /// Read from the lists alone, so it also tells while the list goes away.
  List<TimelineRowPlace> onScreen(
    List<SessionTimelineRow> rows, {
    required int center,
    required double pixels,
  }) {
    final placed = <TimelineRowPlace>[];
    for (final (at, row) in rows.indexed) {
      final place = placeOf(row, older: at < center);
      if (place != null && place.end > pixels) {
        placed.add((at: at, offset: place.offset));
      }
    }
    return placed;
  }
}

/// The index of the row of the last assistant answer; null when the last
/// prompt has none, as after a stop: an older one is not what settled.
int? timelineLastAnswer(List<SessionTimelineRow> rows) {
  for (var i = rows.length - 1; i >= 0; i--) {
    switch (rows[i]) {
      case SessionItemRow(item: AssistantText()):
        return i;
      case SessionItemRow(item: UserInput(confirmed: true)):
        return null;
      default:
    }
  }
  return null;
}

/// The index of the row that stands for [id], or for the nearest of [items]
/// before it when it has none now, as an answer the Block render mode holds
/// or a call the reader hid; -1 for none.
int timelineRowAt(
  List<TimelineItem> items,
  List<SessionTimelineRow> rows,
  ItemId? id,
) {
  if (id == null) return -1;
  var row = timelineRowOf(rows, id);
  for (var i = timelineIndexOf(items, id) - 1; row < 0 && i >= 0; i--) {
    row = timelineRowOf(rows, items[i].id);
  }
  return row;
}

/// The row of [now] to open the center with so the reader's place holds, and
/// the offset it takes; null while the first row on the screen holds by
/// itself, because the same rows lie between it and the center and none of
/// them [resized].
///
/// [screen] tells where the rows of [old] were, and each center is an index
/// of the rows beside it. The first row on the screen, or the group it
/// joined, takes the place; when it left, the next one that did not, or else
/// the row before them.
TimelineRowPlace? timelineHeldRow(
  List<TimelineItem> items, {
  required List<SessionTimelineRow> old,
  required int oldCenter,
  required List<TimelineRowPlace> screen,
  required List<SessionTimelineRow> now,
  required int center,
  bool resized = false,
}) {
  if (screen.isEmpty) return null;
  final first = screen.first;
  final step = first.at < oldCenter ? -1 : 1;
  var same = !resized;
  for (var i = 0; same && i <= (first.at - oldCenter).abs(); i++) {
    final at = center + i * step;
    same =
        at >= 0 &&
        at < now.length &&
        now[at].key == old.elementAtOrNull(oldCenter + i * step)?.key;
  }
  if (same) return null;
  for (final (:at, :offset) in screen) {
    var row = now.indexWhere((row) => row.key == old[at].key);
    if (row < 0 && at == first.at) {
      if (old[at].items.firstOrNull case final item?) {
        row = timelineRowOf(now, item.id);
      }
    }
    if (row >= 0 && now[row].items.isNotEmpty) return (at: row, offset: offset);
  }
  final row = timelineRowAt(items, now, old[first.at].items.firstOrNull?.id);
  return row < 0 ? null : (at: row, offset: first.offset);
}

/// What the timeline keeps with its scroll while it is not shown: the center
/// row, the rows loaded, the place of a reader away from the newest content,
/// the signature of the rows it last saw and whether the session was settled
/// then.
typedef TimelineMemory = ({
  ({ItemId item, Key row})? pivot,
  ItemId? from,
  bool rebased,
  int units,
  List<SessionTimelineRow> rows,
  int olderCount,
  List<TimelineRowPlace> screen,
  List<TimelineItemSignature>? signature,
  List<TimelineItem> items,
  TimelineDisplay? display,
  bool settled,
});

/// What the reader chose to show: reasoning, tool calls and the render mode.
typedef TimelineDisplay = ({
  bool reasoning,
  bool tools,
  bool expanded,
  ChatRenderMode mode,
});
