import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Tells the list around a block that the reader is about to change heights
/// in it, so the growth is not followed as if new content had arrived.
class ReaderResizeNotification extends Notification {
  const ReaderResizeNotification();
}

/// How the lazily built list around [box] holds its row; null outside one.
///
/// A row the list just moved to another index has no layout offset until the
/// list is laid out, and one it only keeps alive is not on the screen.
SliverMultiBoxAdaptorParentData? lazyListPlace(RenderObject? box) {
  for (var node = box; node != null; node = node.parent) {
    if (node.parentData case final SliverMultiBoxAdaptorParentData place) {
      return place;
    }
  }
  return null;
}

/// Where a block sits on screen in each vertical list around it, taken
/// before a change of the heights above it and given back by [restore].
final class ReadingPlace {
  /// [resizing] are the blocks that may change height with this one.
  ReadingPlace.of(
    BuildContext context, {
    Iterable<BuildContext> resizing = const [],
  }) {
    var anchor = context.findRenderObject()! as RenderBox;
    var list = Scrollable.maybeOf(context, axis: Axis.vertical);
    while (list != null) {
      final viewport = list.context.findRenderObject()! as RenderBox;
      final top = _top(anchor, viewport);
      _lists.add((
        list: list,
        anchor: anchor,
        top: top,
        above: [
          for (final other in resizing)
            if (Scrollable.maybeOf(other, axis: Axis.vertical) == list)
              if (other.findRenderObject() case final RenderBox box
                  when box != anchor && _top(box, viewport) < top)
                (box: box, height: box.size.height),
        ],
      ));
      anchor = viewport;
      list = Scrollable.maybeOf(list.context, axis: Axis.vertical);
    }
  }

  final _lists = <_Held>[];

  /// Not finite for a box the list keeps alive without laying it out.
  static double _top(RenderBox box, RenderBox viewport) => box.attached
      ? box.localToGlobal(Offset.zero, ancestor: viewport).dy
      : double.nan;

  /// How many frames the change may take to settle: rows the first correction
  /// brings in take their own height a frame later.
  static const _maxPasses = 3;
  int _passes = 0;

  /// Scrolls each list by what its block moved, so it shows where it was,
  /// after the next frame and the ones it takes to settle.
  void restore() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _lists.forEach(_correct);
      if (++_passes < _maxPasses) restore();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _correct(_Held held) {
    final (:list, :anchor, :top, :above) = held;
    if (!list.mounted || !list.position.hasContentDimensions) return;
    var moved =
        _top(anchor, list.context.findRenderObject()! as RenderBox) - top;
    if (!moved.isFinite) {
      if (_passes > 0) return;
      // Pushed so far that the list no longer lays it out: what the blocks
      // above it grew is how far it went.
      moved = 0;
      for (final (:box, :height) in above) {
        if (box.attached) moved += box.size.height - height;
      }
    }
    if (moved.abs() < 0.5) return;
    final position = list.position;
    if (axisDirectionIsReversed(position.axisDirection)) moved = -moved;
    position.jumpTo(
      (position.pixels + moved).clamp(
        position.minScrollExtent,
        position.maxScrollExtent,
      ),
    );
  }
}

/// A list around a block, the box that stands for the block in it with its
/// top in the list's viewport, and the blocks above that box with their
/// heights.
typedef _Held = ({
  ScrollableState list,
  RenderBox anchor,
  double top,
  List<({RenderBox box, double height})> above,
});
