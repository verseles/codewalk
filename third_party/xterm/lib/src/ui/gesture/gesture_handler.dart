import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:xterm/src/core/mouse/button.dart';
import 'package:xterm/src/core/mouse/button_state.dart';
import 'package:xterm/src/terminal_view.dart';
import 'package:xterm/src/ui/controller.dart';
import 'package:xterm/src/ui/gesture/gesture_detector.dart';
import 'package:xterm/src/ui/pointer_input.dart';
import 'package:xterm/src/ui/render.dart';

class TerminalGestureHandler extends StatefulWidget {
  const TerminalGestureHandler({
    super.key,
    required this.terminalView,
    required this.terminalController,
    this.child,
    this.onTapUp,
    this.onSingleTapUp,
    this.onTapDown,
    this.onSecondaryTapDown,
    this.onSecondaryTapUp,
    this.onTertiaryTapDown,
    this.onTertiaryTapUp,
    this.onLongPressEnd,
    this.readOnly = false,
  });

  final TerminalViewState terminalView;

  final TerminalController terminalController;

  final Widget? child;

  final GestureTapUpCallback? onTapUp;

  final GestureTapUpCallback? onSingleTapUp;

  final GestureTapDownCallback? onTapDown;

  final GestureTapDownCallback? onSecondaryTapDown;

  final GestureTapUpCallback? onSecondaryTapUp;

  final GestureTapDownCallback? onTertiaryTapDown;

  final GestureTapUpCallback? onTertiaryTapUp;

  final GestureLongPressEndCallback? onLongPressEnd;

  final bool readOnly;

  @override
  State<TerminalGestureHandler> createState() => _TerminalGestureHandlerState();
}

class _TerminalGestureHandlerState extends State<TerminalGestureHandler> {
  TerminalViewState get terminalView => widget.terminalView;

  RenderTerminal get renderTerminal => terminalView.renderTerminal;

  DragStartDetails? _lastDragStartDetails;

  LongPressStartDetails? _lastLongPressStartDetails;

  @override
  Widget build(BuildContext context) {
    return TerminalGestureDetector(
      child: widget.child,
      onTapUp: onTapUp,
      onSingleTapUp: onSingleTapUp,
      onTapDown: onTapDown,
      onTapCancel: () => _release(TerminalMouseButton.left),
      onSecondaryTapDown: onSecondaryTapDown,
      onSecondaryTapUp: onSecondaryTapUp,
      onSecondaryTapCancel: () => _release(TerminalMouseButton.right),
      onTertiaryTapDown: onTertiaryTapDown,
      onTertiaryTapUp: onTertiaryTapUp,
      onTertiaryTapCancel: () => _release(TerminalMouseButton.middle),
      onLongPressStart: onLongPressStart,
      onLongPressMoveUpdate: onLongPressMoveUpdate,
      onLongPressEnd: widget.onLongPressEnd,
      onDragStart: onDragStart,
      onDragUpdate: onDragUpdate,
      onDoubleTapDown: onDoubleTapDown,
    );
  }

  /// With Shift, Ctrl or ⌘ the click is for the terminal and not for the
  /// program that reads the mouse, which is told of no such key.
  bool get _shouldSendTapEvent =>
      !widget.readOnly &&
      !HardwareKeyboard.instance.isShiftPressed &&
      !HardwareKeyboard.instance.isControlPressed &&
      !HardwareKeyboard.instance.isMetaPressed &&
      widget.terminalController.shouldSendPointerInput(PointerInput.tap);

  /// The buttons whose press the program was told of, with where. It is told of
  /// their release too, whatever keys are held by then, and nothing else acts.
  final _pressed = <TerminalMouseButton, Offset>{};

  void _tapDown(
    GestureTapDownCallback? callback,
    TapDownDetails details,
    TerminalMouseButton button, {
    bool forceCallback = false,
  }) {
    final handled = _shouldSendTapEvent &&
        renderTerminal.mouseEvent(
          button,
          TerminalMouseButtonState.down,
          details.localPosition,
        );
    if (handled) _pressed[button] = details.localPosition;
    // If the event was not handled by the terminal, use the supplied callback.
    if (!handled || forceCallback) {
      callback?.call(details);
    }
  }

  /// Whether the press was the program's.
  bool _release(TerminalMouseButton button, [Offset? at]) {
    final pressed = _pressed.remove(button);
    if (pressed == null) return false;
    renderTerminal.mouseEvent(
      button,
      TerminalMouseButtonState.up,
      at ?? pressed,
    );
    return true;
  }

  void onTapDown(TapDownDetails details) {
    // onTapDown is special, as it will always call the supplied callback.
    // The TerminalView depends on it to bring the terminal into focus.
    _tapDown(
      widget.onTapDown,
      details,
      TerminalMouseButton.left,
      forceCallback: true,
    );
  }

  bool _tapWasPrograms = false;

  void onTapUp(TapUpDetails details) {
    _tapWasPrograms = _release(TerminalMouseButton.left, details.localPosition);
    widget.onTapUp?.call(details);
  }

  void onSingleTapUp(TapUpDetails details) {
    if (!_tapWasPrograms) widget.onSingleTapUp?.call(details);
  }

  void onSecondaryTapDown(TapDownDetails details) {
    _tapDown(widget.onSecondaryTapDown, details, TerminalMouseButton.right);
  }

  void onSecondaryTapUp(TapUpDetails details) {
    if (!_release(TerminalMouseButton.right, details.localPosition)) {
      widget.onSecondaryTapUp?.call(details);
    }
  }

  void onTertiaryTapDown(TapDownDetails details) {
    _tapDown(widget.onTertiaryTapDown, details, TerminalMouseButton.middle);
  }

  void onTertiaryTapUp(TapUpDetails details) {
    if (!_release(TerminalMouseButton.middle, details.localPosition)) {
      widget.onTertiaryTapUp?.call(details);
    }
  }

  void onDoubleTapDown(TapDownDetails details) {
    if (_pressed.containsKey(TerminalMouseButton.left)) return;
    renderTerminal.selectWord(details.localPosition);
  }

  void onLongPressStart(LongPressStartDetails details) {
    _lastLongPressStartDetails = details;
    renderTerminal.selectWord(details.localPosition);
  }

  void onLongPressMoveUpdate(LongPressMoveUpdateDetails details) {
    // Cleared meanwhile, as by a second finger.
    if (widget.terminalController.selection == null) return;
    renderTerminal.selectWord(
      _lastLongPressStartDetails!.localPosition,
      details.localPosition,
    );
  }

  void onDragStart(DragStartDetails details) {
    _lastDragStartDetails = details;

    details.kind == PointerDeviceKind.mouse
        ? renderTerminal.selectCharacters(details.localPosition)
        : renderTerminal.selectWord(details.localPosition);
  }

  void onDragUpdate(DragUpdateDetails details) {
    renderTerminal.selectCharacters(
      _lastDragStartDetails!.localPosition,
      details.localPosition,
    );
  }
}
