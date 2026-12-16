import 'package:flutter/foundation.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../shared/l10n/l10n_context.dart';

/// One row of a menu whose rows are reordered in place (#637): Alt+Up and
/// Alt+Down move it from the keyboard while anything in it has the focus.
class WorkspaceMenuRow extends StatelessWidget {
  const WorkspaceMenuRow({
    super.key,
    required this.divided,
    required this.onMove,
    required this.child,
  });

  /// Whether a divider separates it from the row above.
  final bool divided;

  /// Moves the row by so many places; null while the order cannot change.
  final ValueChanged<int>? onMove;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final move = onMove;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (divided) const Divider(height: 1),
        CallbackShortcuts(
          bindings: {
            if (move != null) ...{
              const SingleActivator(
                LogicalKeyboardKey.arrowUp,
                alt: true,
              ): () =>
                  move(-1),
              const SingleActivator(
                LogicalKeyboardKey.arrowDown,
                alt: true,
              ): () =>
                  move(1),
            },
          },
          child: child,
        ),
      ],
    );
  }
}

/// The grip at the end of a menu row: dragging it up or down moves the row
/// among [rows], each place as it is crossed, while the menu stays open. A
/// screen reader moves it with its own actions.
class WorkspaceMenuDragHandle extends StatefulWidget {
  const WorkspaceMenuDragHandle({
    super.key,
    required this.rows,
    required this.index,
    required this.onMove,
  });

  /// The keys of the menu's rows, as they stand now.
  final List<GlobalKey> rows;

  /// This row's place in [rows].
  final int index;

  /// Moves the row by so many places; null while the order cannot change.
  final ValueChanged<int>? onMove;

  @override
  State<WorkspaceMenuDragHandle> createState() =>
      _WorkspaceMenuDragHandleState();
}

class _WorkspaceMenuDragHandleState extends State<WorkspaceMenuDragHandle> {
  EdgeDraggingAutoScroller? _scroller;
  Offset? _pointer;

  static Rect? _rect(GlobalKey key) {
    final box = key.currentContext?.findRenderObject();
    return box is RenderBox && box.hasSize
        ? box.localToGlobal(Offset.zero) & box.size
        : null;
  }

  void _start(Offset pointer) {
    final scrollable = Scrollable.maybeOf(context);
    _scroller = scrollable == null
        ? null
        : EdgeDraggingAutoScroller(
            scrollable,
            onScrollViewScrolled: _follow,
            velocityScalar: 30,
          );
    setState(() => _pointer = pointer);
  }

  void _update(Offset pointer) {
    if (_pointer == null) return;
    _pointer = pointer;
    _follow();
  }

  /// Puts the row where the pointer is: after every other row whose middle
  /// the pointer has passed.
  void _follow() {
    final pointer = _pointer;
    if (!mounted || pointer == null) return;
    var place = 0;
    for (final (index, key) in widget.rows.indexed) {
      if (index == widget.index) continue;
      final rect = _rect(key);
      if (rect == null) return;
      if (pointer.dy > rect.center.dy) place++;
    }
    if (place != widget.index) widget.onMove?.call(place - widget.index);
    // A menu taller than the window scrolls while the pointer is at its edge.
    _scroller?.startAutoScrollIfNecessary(
      Rect.fromCenter(center: pointer, width: 1, height: 24),
    );
  }

  void _end() {
    _scroller?.stopAutoScroll();
    _scroller = null;
    if (mounted && _pointer != null) setState(() => _pointer = null);
  }

  @override
  void dispose() {
    _scroller?.stopAutoScroll();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.v2L10n;
    final names = WidgetsLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final move = widget.onMove;
    final dragging = _pointer != null;
    final touch = const {
      TargetPlatform.android,
      TargetPlatform.iOS,
      TargetPlatform.fuchsia,
    }.contains(defaultTargetPlatform);
    return Semantics(
      label: l10n.chatAppBarReorderActions,
      customSemanticsActions: {
        if (move != null && widget.index > 0)
          CustomSemanticsAction(label: names.reorderItemUp): () => move(-1),
        if (move != null && widget.index < widget.rows.length - 1)
          CustomSemanticsAction(label: names.reorderItemDown): () => move(1),
      },
      child: Tooltip(
        message: touch
            ? l10n.chatAppBarReorderActions
            : '${l10n.chatAppBarReorderActions} (Alt+↑/↓)',
        excludeFromSemantics: true,
        // Holding the grip before dragging it must not open the tooltip,
        // which would take the gesture.
        triggerMode: TooltipTriggerMode.manual,
        child: MouseRegion(
          cursor: move == null
              ? MouseCursor.defer
              : dragging
              ? SystemMouseCursors.grabbing
              : SystemMouseCursors.grab,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            // A plain tap on the grip never runs the row's action.
            onTap: () {},
            onVerticalDragStart: move == null
                ? null
                : (details) => _start(details.globalPosition),
            onVerticalDragUpdate: move == null
                ? null
                : (details) => _update(details.globalPosition),
            onVerticalDragEnd: move == null ? null : (_) => _end(),
            onVerticalDragCancel: move == null ? null : _end,
            child: DecoratedBox(
              decoration: ShapeDecoration(
                shape: const CircleBorder(),
                color: dragging ? scheme.primaryContainer : null,
              ),
              child: SizedBox.square(
                dimension: 34,
                child: Icon(
                  Symbols.drag_indicator,
                  size: 18,
                  color: dragging
                      ? scheme.onPrimaryContainer
                      : scheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
