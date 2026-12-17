import 'dart:math';

import 'package:flutter/foundation.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// The state of a composer's + panel (#620): whether it is open, which entry
/// the keys or the mouse are on, what the list is searched for, and whether
/// the goal shows in the list's place (#641).
///
/// The panel is no route: opening it leaves the focus, and so the phone's
/// keyboard, as they are.
final class ComposerExtrasController extends ChangeNotifier {
  final search = FocusNode(debugLabel: 'quick reply search');

  /// The goal's objective field.
  final objective = FocusNode(debugLabel: 'goal objective');

  /// Takes the keys on a desktop when nothing in the composer has them.
  final keys = FocusNode(debugLabel: 'composer extras', skipTraversal: true);

  /// The + button's own focus.
  final plus = FocusNode(debugLabel: 'composer plus');

  bool _open = false;
  int? _active;
  bool _byKey = false;
  String _query = '';
  bool _goalShown = false;
  bool _disposed = false;

  /// What Enter runs, in the order the arrows go through them.
  List<VoidCallback> entries = const [];

  bool get open => _open;
  int? get active => _active;

  /// [active] was moved by the keys, so the list brings it into view.
  bool get byKey => _byKey;
  String get query => _query;
  bool get goalShown => _goalShown;

  /// A field of the panel has the focus.
  bool get writing => search.hasFocus || objective.hasFocus;

  void toggle() => _open ? close() : show();

  /// [goal] opens on the conversation's goal, not as the list was left.
  void show({bool goal = false}) {
    if (_open || _disposed) return;
    _open = true;
    _goalShown = goal;
    _notify();
  }

  void close() {
    if (!_open) return;
    _open = false;
    _active = null;
    _query = '';
    _notify();
  }

  void showGoal(bool shown) {
    if (_goalShown == shown) return;
    _goalShown = shown;
    _active = null;
    _query = '';
    _notify();
  }

  void searchFor(String query) {
    if (_query == query) return;
    _query = query;
    _active = null;
    _notify();
  }

  void hover(int? index) {
    if (_active == index || !_open) return;
    _active = index;
    _byKey = false;
    _notify();
  }

  /// The panel's keys, before the composer's own: arrows, Enter and Escape.
  KeyEventResult handleKey(KeyEvent event) {
    final keyboard = HardwareKeyboard.instance;
    if (!_open ||
        keyboard.isControlPressed ||
        keyboard.isAltPressed ||
        keyboard.isMetaPressed ||
        keyboard.isShiftPressed) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.escape) {
      if (event is KeyDownEvent) close();
      return KeyEventResult.handled;
    }
    // Elsewhere the keys are the objective's, as in any field.
    if (objective.hasFocus) return KeyEventResult.ignored;
    if (key == LogicalKeyboardKey.arrowDown ||
        key == LogicalKeyboardKey.arrowUp) {
      if (event is! KeyUpEvent && entries.isNotEmpty) {
        final step = key == LogicalKeyboardKey.arrowDown ? 1 : -1;
        final from = _active ?? (step > 0 ? -1 : 0);
        _active = (from + step) % entries.length;
        _byKey = true;
        _notify();
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter) {
      final index = _active;
      if (index != null && index < entries.length) {
        if (event is KeyDownEvent) entries[index]();
        return KeyEventResult.handled;
      }
      // With nothing chosen, Enter presses what the focus is on in the panel
      // or +, and nothing under it: not the composer's Send.
      final own =
          plus.hasFocus ||
          (keys.hasFocus && !keys.hasPrimaryFocus && !search.hasFocus);
      return own ? KeyEventResult.ignored : KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    search.dispose();
    objective.dispose();
    keys.dispose();
    plus.dispose();
    super.dispose();
  }
}

/// Floats the + panel over the conversation, from the edge of [child] (the
/// composer's bubble), and closes it on a tap elsewhere, Escape, Back, or
/// once the user types.
class ComposerExtras extends StatefulWidget {
  const ComposerExtras({
    super.key,
    required this.controller,
    required this.panel,
    required this.child,
    this.field,
    this.fieldFocus,
  });

  final ComposerExtrasController controller;

  /// Built with the most room the panel may take.
  final Widget Function(BuildContext context, Size room) panel;
  final Widget child;
  final TextEditingController? field;
  final FocusNode? fieldFocus;

  @override
  State<ComposerExtras> createState() => _ComposerExtrasState();
}

class _ComposerExtrasState extends State<ComposerExtras> {
  static const _gap = 6.0;
  static const _maxHeight = 420.0;
  static const _least = 200.0;

  /// The room the + takes at the composer's start.
  static const _plus = 56.0;

  final _portal = OverlayPortalController();
  String? _textBefore;
  bool _fieldHadFocus = false;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_changed);
    widget.field?.addListener(_typed);
  }

  @override
  void didUpdateWidget(ComposerExtras old) {
    super.didUpdateWidget(old);
    if (!identical(old.controller, widget.controller)) {
      old.controller.removeListener(_changed);
      widget.controller.addListener(_changed);
    }
    if (!identical(old.field, widget.field)) {
      old.field?.removeListener(_typed);
      widget.field?.addListener(_typed);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // A tab behind another keeps its composer, not its open panel.
    if (!TickerMode.valuesOf(context).enabled && widget.controller.open) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => widget.controller.close(),
      );
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_changed);
    widget.field?.removeListener(_typed);
    super.dispose();
  }

  void _typed() {
    if (_portal.isShowing && widget.field?.text != _textBefore) {
      widget.controller.close();
    }
  }

  static bool get _desktop => const {
    TargetPlatform.linux,
    TargetPlatform.macOS,
    TargetPlatform.windows,
  }.contains(defaultTargetPlatform);

  void _changed() {
    final controller = widget.controller;
    if (controller.open == _portal.isShowing) return;
    if (controller.open) {
      _textBefore = widget.field?.text;
      _fieldHadFocus = widget.fieldFocus?.hasFocus ?? false;
      _portal.show();
      // The arrows work however + was pressed; the panel's own focus opens
      // no keyboard.
      if (_desktop && !(Focus.maybeOf(context)?.hasFocus ?? false)) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && controller.open) controller.keys.requestFocus();
        });
      }
    } else {
      // A field of the panel took the focus from the composer's: the keyboard
      // stays as it was before it.
      if (controller.writing && _fieldHadFocus) {
        widget.fieldFocus?.requestFocus();
      }
      _portal.hide();
    }
  }

  Widget _overlay(BuildContext context, OverlayChildLayoutInfo info) {
    final controller = widget.controller;
    final anchor = MatrixUtils.transformRect(
      info.childPaintTransform,
      Offset.zero & info.childSize,
    );
    // The overlay may itself sit under a page's bar or shrink with the
    // keyboard, so the screen's insets count only where they reach into it.
    final view = View.of(context);
    final ratio = view.devicePixelRatio;
    final box = Overlay.of(context).context.findRenderObject();
    final offset = box is RenderBox && box.attached
        ? box.localToGlobal(Offset.zero).dy
        : 0.0;
    final height = info.overlaySize.height;
    final top = max(0.0, view.viewPadding.top / ratio - offset) + _gap;
    final hidden = max(view.viewPadding.bottom, view.viewInsets.bottom) / ratio;
    final end =
        min(height, view.physicalSize.height / ratio - hidden - offset) - _gap;
    final above = anchor.top - _gap - top;
    final below = end - anchor.bottom - _gap;
    final up = above >= _least || above >= below;
    final least = min(_least, end - top);
    // Under an open keyboard on a short screen the panel covers part of the
    // composer rather than shrink out of use.
    final room = max(up ? above : below, least);
    final lowest = min(max(anchor.top - _gap, top + least), end);
    final highest = max(top, min(anchor.bottom + _gap, end - least));
    final rtl = Directionality.of(context) == TextDirection.rtl;
    // Then it leaves the + beside it, which still closes it.
    final covers = up ? lowest > anchor.top : highest < anchor.bottom;
    final start =
        (rtl ? info.overlaySize.width - anchor.right : anchor.left) +
        (covers ? _plus : 0);
    // The bubble's width; alone, the button has the rest of the screen.
    final width = max(
      anchor.width - (covers ? _plus : 0),
      min(360.0, info.overlaySize.width - start - _gap),
    );
    final Widget panel = TapRegion(
      groupId: controller,
      onTapOutside: (_) => controller.close(),
      child: TextFieldTapRegion(
        child: Focus(
          focusNode: controller.keys,
          onKeyEvent: (_, event) => controller.handleKey(event),
          child: widget.panel(
            context,
            Size(width, room.clamp(0.0, _maxHeight)),
          ),
        ),
      ),
    );
    return Stack(
      children: [
        PositionedDirectional(
          start: start,
          top: up ? null : highest,
          bottom: up ? height - lowest : null,
          child: Router.maybeOf(context)?.backButtonDispatcher == null
              ? panel
              : BackButtonListener(
                  onBackButtonPressed: () async {
                    controller.close();
                    return true;
                  },
                  child: panel,
                ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => OverlayPortal.overlayChildLayoutBuilder(
    controller: _portal,
    overlayChildBuilder: (context, info) => ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) => _overlay(context, info),
    ),
    child: Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: (_, event) => widget.controller.handleKey(event),
      child: widget.child,
    ),
  );
}
