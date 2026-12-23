import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import '../../shared/rendering/reading_place.dart';
import 'session_timeline_projection.dart';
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

  /// The rows of [rows] placed from the first one on the screen on, with the
  /// list at [pixels].
  List<TimelineRowPlace> onScreen(
    List<SessionTimelineRow> rows,
    double pixels,
  ) {
    final placed = <TimelineRowPlace>[];
    for (final (at, row) in rows.indexed) {
      final box = contextOf(row)?.findRenderObject();
      final place = lazyListPlace(box);
      if (box is! RenderBox ||
          !box.hasSize ||
          place == null ||
          place.keptAlive ||
          place.layoutOffset == null) {
        continue;
      }
      final offset = RenderAbstractViewport.of(
        box,
      ).getOffsetToReveal(box, 0).offset;
      if (offset + box.size.height > pixels) {
        placed.add((at: at, offset: offset));
      }
    }
    return placed;
  }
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
/// itself, because the same rows lie between it and the center.
///
/// [screen] tells where the rows of [old] were, and each center is an index
/// of the rows beside it. When every row on the screen left or joined a
/// group, that group, or the row before them, takes the place.
TimelineRowPlace? timelineHeldRow(
  List<TimelineItem> items, {
  required List<SessionTimelineRow> old,
  required int oldCenter,
  required List<TimelineRowPlace> screen,
  required List<SessionTimelineRow> now,
  required int center,
}) {
  if (screen.isEmpty) return null;
  final first = screen.first;
  final step = first.at < oldCenter ? -1 : 1;
  var same = true;
  for (var i = 0; same && i <= (first.at - oldCenter).abs(); i++) {
    final at = center + i * step;
    same =
        at >= 0 &&
        at < now.length &&
        now[at].key == old.elementAtOrNull(oldCenter + i * step)?.key;
  }
  if (same) return null;
  for (final (:at, :offset) in screen) {
    final row = now.indexWhere((row) => row.key == old[at].key);
    if (row >= 0 && now[row].items.isNotEmpty) return (at: row, offset: offset);
  }
  final row = timelineRowAt(items, now, old[first.at].items.firstOrNull?.id);
  return row < 0 ? null : (at: row, offset: first.offset);
}
