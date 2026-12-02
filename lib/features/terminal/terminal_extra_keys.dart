import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../shared/l10n/l10n_context.dart';
import 'terminal_controller.dart';

/// Whether the mobile extra-key bar should appear for this environment:
/// mobile platform only (never Web or desktop) AND soft keyboard visible (#122).
///
/// Checks both [MediaQuery.viewInsetsOf] (also subscribing to metrics updates)
/// and [View.maybeOf] because an ancestor `Scaffold` consumes `MediaQuery`
/// insets while resizing its body.
bool shouldShowTerminalExtraKeys(BuildContext context) {
  if (kIsWeb) return false;
  final mobile = const {
    TargetPlatform.android,
    TargetPlatform.iOS,
    TargetPlatform.fuchsia,
  }.contains(defaultTargetPlatform);
  if (!mobile) return false;
  final mediaBottom = MediaQuery.viewInsetsOf(context).bottom;
  final viewBottom = View.maybeOf(context)?.viewInsets.bottom ?? 0;
  return mediaBottom > 0 || viewBottom > 0;
}

/// Mobile soft-keyboard extra-key strip for the embedded terminal (#122/#183).
///
/// Height is 48 dp; keys shrink down to a 24 dp width floor before wrapping.
/// Uses pointer-down listeners so tapping keys never steals focus from
/// `TerminalView` or dismisses the soft keyboard. Arrow keys repeat while held
/// (400 ms initial delay, 50 ms repeat).
class TerminalExtraKeys extends StatelessWidget {
  const TerminalExtraKeys({super.key, required this.controller});

  static const double barHeight = 48;
  static const double minKeyWidth = 24;
  static const int _keyCount = 8;

  final SessionTerminalController controller;

  @override
  Widget build(BuildContext context) {
    if (!shouldShowTerminalExtraKeys(context)) {
      return const SizedBox.shrink();
    }
    final l10n = context.v2L10n;
    final colors = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final buttons = <Widget>[
          _ExtraKeyButton(
            key: const ValueKey('terminal-key-esc'),
            label: l10n.terminalKeyEsc,
            onTrigger: () => controller.sendExtraKey(TerminalExtraKey.escape),
          ),
          _ExtraKeyButton(
            key: const ValueKey('terminal-key-tab'),
            label: l10n.terminalKeyTab,
            onTrigger: () => controller.sendExtraKey(TerminalExtraKey.tab),
          ),
          _ExtraKeyButton(
            key: const ValueKey('terminal-key-ctrl'),
            label: l10n.terminalKeyCtrl,
            active: controller.ctrlArmed,
            onTrigger: controller.toggleCtrl,
          ),
          _ExtraKeyButton(
            key: const ValueKey('terminal-key-alt'),
            label: l10n.terminalKeyAlt,
            active: controller.altArmed,
            onTrigger: controller.toggleAlt,
          ),
          _ExtraKeyButton(
            key: const ValueKey('terminal-key-left'),
            icon: Symbols.arrow_back,
            semanticsLabel: 'Left arrow',
            repeat: true,
            onTrigger: () => controller.sendExtraKey(TerminalExtraKey.left),
          ),
          _ExtraKeyButton(
            key: const ValueKey('terminal-key-down'),
            icon: Symbols.arrow_downward,
            semanticsLabel: 'Down arrow',
            repeat: true,
            onTrigger: () => controller.sendExtraKey(TerminalExtraKey.down),
          ),
          _ExtraKeyButton(
            key: const ValueKey('terminal-key-up'),
            icon: Symbols.arrow_upward,
            semanticsLabel: 'Up arrow',
            repeat: true,
            onTrigger: () => controller.sendExtraKey(TerminalExtraKey.up),
          ),
          _ExtraKeyButton(
            key: const ValueKey('terminal-key-right'),
            icon: Symbols.arrow_forward,
            semanticsLabel: 'Right arrow',
            repeat: true,
            onTrigger: () => controller.sendExtraKey(TerminalExtraKey.right),
          ),
        ];

        return Container(
          key: const ValueKey('terminal-extra-keys'),
          decoration: BoxDecoration(
            color: colors.surfaceContainerHigh,
            border: Border(top: BorderSide(color: colors.outlineVariant)),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
          child: LayoutBuilder(
            builder: (context, constraints) {
              const spacing = 4.0;
              const totalGaps = spacing * (_keyCount - 1);
              final fitsSingleRow =
                  constraints.maxWidth >= (_keyCount * minKeyWidth) + totalGaps;
              if (fitsSingleRow) {
                return SizedBox(
                  height: barHeight - 8,
                  child: Row(
                    children: [
                      for (var i = 0; i < buttons.length; i++) ...[
                        if (i > 0) const SizedBox(width: spacing),
                        Expanded(child: buttons[i]),
                      ],
                    ],
                  ),
                );
              }
              return Wrap(
                spacing: spacing,
                runSpacing: spacing,
                children: [
                  for (final button in buttons)
                    SizedBox(
                      width: minKeyWidth,
                      height: barHeight - 8,
                      child: button,
                    ),
                ],
              );
            },
          ),
        );
      },
    );
  }
}

class _ExtraKeyButton extends StatefulWidget {
  const _ExtraKeyButton({
    super.key,
    this.label,
    this.icon,
    this.semanticsLabel,
    this.active = false,
    this.repeat = false,
    required this.onTrigger,
  });

  final String? label;
  final IconData? icon;
  final String? semanticsLabel;
  final bool active;
  final bool repeat;
  final VoidCallback onTrigger;

  @override
  State<_ExtraKeyButton> createState() => _ExtraKeyButtonState();
}

class _ExtraKeyButtonState extends State<_ExtraKeyButton> {
  static const _initialDelay = Duration(milliseconds: 400);
  static const _repeatInterval = Duration(milliseconds: 50);

  Timer? _delayTimer;
  Timer? _repeatTimer;
  int? _activePointer;
  bool _pressed = false;

  void _startPress(PointerDownEvent event) {
    _clearPointerRoute();
    _cancelTimers();
    _activePointer = event.pointer;
    // Track global pointer up/cancel so sliding a finger off an arrow key
    // always stops auto-repeat (#122).
    GestureBinding.instance.pointerRouter.addRoute(
      event.pointer,
      _handleGlobalPointer,
    );
    if (!_pressed) setState(() => _pressed = true);
    widget.onTrigger();
    if (widget.repeat) {
      _delayTimer = Timer(_initialDelay, () {
        if (!mounted || !_pressed) return;
        widget.onTrigger();
        _repeatTimer = Timer.periodic(_repeatInterval, (_) {
          if (!mounted || !_pressed) {
            _cancelTimers();
            return;
          }
          widget.onTrigger();
        });
      });
    }
  }

  void _handleGlobalPointer(PointerEvent event) {
    if (event is PointerUpEvent || event is PointerCancelEvent) {
      _endPress();
    }
  }

  void _clearPointerRoute() {
    final pointer = _activePointer;
    if (pointer == null) return;
    _activePointer = null;
    GestureBinding.instance.pointerRouter.removeRoute(
      pointer,
      _handleGlobalPointer,
    );
  }

  void _endPress() {
    _clearPointerRoute();
    _cancelTimers();
    if (_pressed && mounted) setState(() => _pressed = false);
  }

  void _cancelTimers() {
    _delayTimer?.cancel();
    _delayTimer = null;
    _repeatTimer?.cancel();
    _repeatTimer = null;
  }

  @override
  void dispose() {
    _clearPointerRoute();
    _cancelTimers();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final background = widget.active
        ? colors.primaryContainer
        : _pressed
        ? colors.surfaceContainerHighest
        : colors.surfaceContainer;
    final foreground = widget.active
        ? colors.onPrimaryContainer
        : colors.onSurface;
    return Semantics(
      button: true,
      toggled: widget.active ? true : null,
      label: widget.semanticsLabel ?? widget.label,
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: _startPress,
        onPointerUp: (_) => _endPress(),
        onPointerCancel: (_) => _endPress(),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: background,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(
              color: widget.active ? colors.primary : colors.outlineVariant,
            ),
          ),
          child: Center(
            child: widget.icon != null
                ? Icon(widget.icon, size: 16, color: foreground)
                : FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 2),
                      child: Text(
                        widget.label ?? '',
                        maxLines: 1,
                        style: Theme.of(context).textTheme.labelMedium
                            ?.copyWith(
                              color: foreground,
                              fontWeight: widget.active
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                            ),
                      ),
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}
