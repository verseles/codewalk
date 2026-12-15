import 'dart:math';

import 'package:flutter/foundation.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// The state of a composer's + panel (#620): whether it is open, which entry
/// the keys or the mouse are on, and what the list is searched for.
///
/// The panel is no route: opening it leaves the focus, and so the phone's
/// keyboard, as they are.
final class ComposerExtrasController extends ChangeNotifier {
  final search = FocusNode(debugLabel: 'quick reply search');

  /// Takes the keys on a desktop when nothing in the composer has them.
  final keys = FocusNode(debugLabel: 'composer extras', skipTraversal: true);

  bool _open = false;
  int? _active;
  bool _byKey = false;
  String _query = '';
  bool _disposed = false;

  /// What Enter runs, in the order the arrows go through them.
  List<VoidCallback> entries = const [];

  bool get open => _open;
  int? get active => _active;

  /// [active] was moved by the keys, so the list brings it into view.
  bool get byKey => _byKey;
  String get query => _query;

  void toggle() => _open ? close() : show();

  void show() {
    if (_open || _disposed) return;
    _open = true;
    _notify();
  }

  void close() {
    if (!_open) return;
    _open = false;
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
      // With nothing chosen, Enter never sends the field's text under the
      // panel; on a button it presses that button.
      final typing =
          FocusManager.instance.primaryFocus?.context
              ?.findAncestorWidgetOfExactType<EditableText>() !=
          null;
      return typing ? KeyEventResult.handled : KeyEventResult.ignored;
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
    keys.dispose();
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
      // A search took the focus from the field: the keyboard stays as it was
      // before it.
      if (controller.search.hasFocus && _fieldHadFocus) {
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
    final view = View.of(context);
    final top = view.viewPadding.top / view.devicePixelRatio + _gap;
    final bottom =
        max(view.viewPadding.bottom, view.viewInsets.bottom) /
        view.devicePixelRatio;
    final above = anchor.top - _gap - top;
    final below = info.overlaySize.height - bottom - anchor.bottom - 2 * _gap;
    final up = above >= 200 || above >= below;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final start = rtl ? info.overlaySize.width - anchor.right : anchor.left;
    // The bubble's width; alone, the button has the rest of the screen.
    final width = max(
      anchor.width,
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
            Size(width, (up ? above : below).clamp(0.0, _maxHeight)),
          ),
        ),
      ),
    );
    return Stack(
      children: [
        PositionedDirectional(
          start: start,
          top: up ? null : anchor.bottom + _gap,
          bottom: up ? info.overlaySize.height - anchor.top + _gap : null,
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
