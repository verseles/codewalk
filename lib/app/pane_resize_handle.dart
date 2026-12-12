import 'package:flutter/gestures.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

/// The divider at the end edge of a pane on the start side of the chat: a
/// drag resizes the pane (wider toward the end edge, in either reading
/// direction), a double tap restores its default and the arrow-key steps of
/// assistive technologies resize it by 16.
class PaneResizeHandle extends StatelessWidget {
  const PaneResizeHandle({
    super.key,
    required this.label,
    required this.shown,
    required this.saved,
    required this.min,
    required this.max,
    required this.dragging,
    required this.onDrag,
    required this.onEnd,
    required this.onReset,
    required this.onStep,
  });

  /// What the handle takes beside the pane.
  static const thickness = 8.0;

  final String label;

  /// The width the pane has on screen, and the one saved.
  final double shown;
  final double saved;
  final double min;
  final double max;
  final bool dragging;

  /// How far the pointer moved toward the end edge.
  final ValueChanged<double> onDrag;
  final VoidCallback onEnd;
  final VoidCallback onReset;
  final ValueChanged<double> onStep;

  double _bounded(double width) => width.clamp(min, max);

  @override
  Widget build(BuildContext context) => Semantics(
    label: label,
    value: '${shown.round()}',
    increasedValue: '${_bounded(saved + 16).round()}',
    decreasedValue: '${_bounded(saved - 16).round()}',
    onIncrease: () => onStep(16),
    onDecrease: () => onStep(-16),
    child: MouseRegion(
      cursor: SystemMouseCursors.resizeColumn,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        // The handle follows the pointer from where it went down.
        dragStartBehavior: DragStartBehavior.down,
        onHorizontalDragUpdate: (details) {
          final rtl = Directionality.of(context) == TextDirection.rtl;
          onDrag(rtl ? -details.delta.dx : details.delta.dx);
        },
        onHorizontalDragEnd: (_) => onEnd(),
        onHorizontalDragCancel: onEnd,
        onDoubleTap: onReset,
        child: SizedBox(
          width: thickness,
          child: Center(
            child: VerticalDivider(
              width: 1,
              color: dragging ? Theme.of(context).colorScheme.primary : null,
            ),
          ),
        ),
      ),
    ),
  );
}
