import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

/// Whether some of [card] is inside every list around it; null when it is not
/// laid out in one.
bool? insideItsLists(RenderObject? card) {
  if (card is! RenderBox || !card.attached || !card.hasSize) return null;
  var list = RenderAbstractViewport.maybeOf(card);
  if (list == null) return null;
  for (; list != null; list = RenderAbstractViewport.maybeOf(list.parent)) {
    final place = MatrixUtils.transformRect(
      card.getTransformTo(list),
      Offset.zero & card.size,
    );
    // A row kept alive out of the list has a zero transform: its place is not
    // a number, which `overlaps` would take for inside.
    if (!place.isFinite || !place.overlaps(list.paintBounds)) return false;
  }
  return true;
}

/// Metadata and callbacks of the single inline audio or video eligible for
/// the timeline's 1-line pinned media bar (#750).
final class PinnedMediaItem {
  const PinnedMediaItem({
    required this.reporter,
    required this.id,
    required this.name,
    required this.isVideo,
    required this.playing,
    required this.away,
    required this.onToggle,
    required this.onStop,
    required this.card,
    this.ownerKey,
  });

  /// The card that tells this; one that takes its place tells anew.
  final Object reporter;
  final String id;
  final String name;
  final bool isVideo;
  final bool playing;

  /// Whether the player card is currently scrolled out of view.
  final bool away;

  /// Key of the owning timeline row so jumping back works even when a
  /// kept-alive card is parked offscreen by `SliverList`.
  final Object? ownerKey;

  final VoidCallback onToggle;
  final VoidCallback onStop;

  /// The card's context; null once it is gone.
  final BuildContext? Function() card;
}

/// Tracks the active inline media inside one timeline so it can show a 1-line
/// bar at the top when the card scrolls out of view (#750).
final class PinnedMediaController extends ChangeNotifier {
  PinnedMediaItem? _item;

  /// Keeps the bar and video decoder alive when paused from the pinned bar
  /// while scrolled away, until the user closes it, starts another media, or
  /// scrolls back to the card.
  String? _heldPausedId;
  bool _notifyScheduled = false;
  bool _disposed = false;

  PinnedMediaItem? get current => _item;

  /// The bar shows only when the active media is scrolled out of view and
  /// either playing or paused from the bar itself.
  PinnedMediaItem? get shown {
    final item = _item;
    if (item == null || !item.away) return null;
    if (!item.playing && _heldPausedId != item.id) return null;
    return item;
  }

  /// Whether the timeline should keep [id]'s widget and decoder mounted.
  bool holds(String id) {
    final item = _item;
    if (item == null || item.id != id) return false;
    return item.playing || _heldPausedId == id;
  }

  /// [id] was paused from outside its card: it stays as if from the bar.
  void hold(String id) {
    if (_item?.id == id) _heldPausedId = id;
  }

  void report(PinnedMediaItem next) {
    final before = _item;
    final beforeHeld = _heldPausedId;
    if (before != null && before.id != next.id) _heldPausedId = null;
    // Play and pause take a while: until the player obeys, what it still says
    // does not undo what the bar asked.
    final resumed = next.playing && before != null && !before.playing;
    if (_heldPausedId == next.id && (!next.away || resumed)) {
      _heldPausedId = null;
    }
    _item = next;
    final changed =
        before == null ||
        before.id != next.id ||
        before.name != next.name ||
        before.isVideo != next.isVideo ||
        before.playing != next.playing ||
        before.away != next.away ||
        beforeHeld != _heldPausedId;
    if (changed) _notify();
  }

  /// [reporter] has nothing of [id] to show; another card of it may.
  void clear(Object reporter, String id) {
    if (_item?.id != id || _item?.reporter != reporter) return;
    _item = null;
    if (_heldPausedId == id) _heldPausedId = null;
    _notify();
  }

  void toggleFromBar() {
    final item = shown;
    if (item == null) return;
    _heldPausedId = item.id;
    item.onToggle();
    notifyListeners();
  }

  void stopFromBar() {
    final item = shown;
    if (item == null) return;
    if (_heldPausedId == item.id) _heldPausedId = null;
    _item = null;
    notifyListeners();
    item.onStop();
  }

  void _notify() {
    if (_disposed) return;
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      if (_notifyScheduled) return;
      _notifyScheduled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _notifyScheduled = false;
        if (!_disposed) notifyListeners();
      });
      return;
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// Provides a [PinnedMediaController] inside a timeline. Cards outside a
/// timeline (sheets, project files, isolated tests) see `null` and keep their
/// existing lifecycle unchanged (#736).
final class PinnedMediaScope extends InheritedWidget {
  const PinnedMediaScope({
    super.key,
    required this.controller,
    required super.child,
  });

  final PinnedMediaController controller;

  static PinnedMediaController? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<PinnedMediaScope>()
      ?.controller;

  @override
  bool updateShouldNotify(PinnedMediaScope oldWidget) =>
      controller != oldWidget.controller;
}

/// Identifies the timeline row holding a media player so the pinned bar can
/// scroll back even while the card is parked offscreen by keep-alive.
final class PinnedMediaOwnerScope extends InheritedWidget {
  const PinnedMediaOwnerScope({
    super.key,
    required this.ownerKey,
    required super.child,
  });

  final Object? ownerKey;

  static Object? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<PinnedMediaOwnerScope>()
      ?.ownerKey;

  @override
  bool updateShouldNotify(PinnedMediaOwnerScope oldWidget) =>
      ownerKey != oldWidget.ownerKey;
}
