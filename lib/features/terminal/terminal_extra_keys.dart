import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../shared/l10n/l10n_context.dart';
import 'terminal_controller.dart';
import 'terminal_interaction.dart';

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
/// Two rows where they do not fit in one, as in Termux (#773); keys shrink down
/// to a 24 dp width floor before wrapping. Ctrl and Alt count once, or until
/// they are tapped again after being held.
/// Uses pointer-down listeners so tapping keys never steals focus from
/// `TerminalView` or dismisses the soft keyboard. Arrow keys repeat while held
/// (400 ms initial delay, 50 ms repeat).
class TerminalExtraKeys extends StatelessWidget {
  const TerminalExtraKeys({
    super.key,
    required this.controller,
    this.compact = false,
  });

  static const double keyHeight = 36;
  static const double minKeyWidth = 24;
  static const double _comfortableWidth = 40;
  static const double _spacing = 4;

  final SessionTerminalController controller;

  /// One row with the most needed keys, where two would hide the terminal.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    if (!shouldShowTerminalExtraKeys(context)) {
      return const SizedBox.shrink();
    }
    final l10n = context.v2L10n;
    final colors = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: controller,
      // The context of the strip outlives its keys, which leave with the
      // keyboard while a paste may still wait for the clipboard.
      builder: (_, _) {
        final upper = <Widget>[
          _ExtraKeyButton(
            key: const ValueKey('terminal-key-esc'),
            label: l10n.terminalKeyEsc,
            onTrigger: () => controller.sendExtraKey(TerminalExtraKey.escape),
          ),
          _ExtraKeyButton(
            key: const ValueKey('terminal-key-slash'),
            label: '/',
            onTrigger: () => controller.sendExtraKey(TerminalExtraKey.slash),
          ),
          _ExtraKeyButton(
            key: const ValueKey('terminal-key-minus'),
            label: '-',
            onTrigger: () => controller.sendExtraKey(TerminalExtraKey.minus),
          ),
          _ExtraKeyButton(
            key: const ValueKey('terminal-key-pipe'),
            label: '|',
            onTrigger: () => controller.sendExtraKey(TerminalExtraKey.pipe),
          ),
          _ExtraKeyButton(
            key: const ValueKey('terminal-key-home'),
            label: 'Home',
            onTrigger: () => controller.sendExtraKey(TerminalExtraKey.home),
          ),
          _ExtraKeyButton(
            key: const ValueKey('terminal-key-up'),
            icon: Symbols.arrow_upward,
            semanticsLabel: 'Up arrow',
            repeat: true,
            onTrigger: () => controller.sendExtraKey(TerminalExtraKey.up),
          ),
          _ExtraKeyButton(
            key: const ValueKey('terminal-key-end'),
            label: 'End',
            onTrigger: () => controller.sendExtraKey(TerminalExtraKey.end),
          ),
          _ExtraKeyButton(
            key: const ValueKey('terminal-key-pgup'),
            label: 'PgUp',
            repeat: true,
            onTrigger: () => controller.sendExtraKey(TerminalExtraKey.pageUp),
          ),
        ];
        final lower = <Widget>[
          _ExtraKeyButton(
            key: const ValueKey('terminal-key-tab'),
            label: l10n.terminalKeyTab,
            onTrigger: () => controller.sendExtraKey(TerminalExtraKey.tab),
          ),
          _ExtraKeyButton(
            key: const ValueKey('terminal-key-ctrl'),
            label: l10n.terminalKeyCtrl,
            active: controller.ctrlArmed,
            locked: controller.ctrlLocked,
            onTrigger: controller.toggleCtrl,
            onHold: controller.lockCtrl,
          ),
          _ExtraKeyButton(
            key: const ValueKey('terminal-key-alt'),
            label: l10n.terminalKeyAlt,
            active: controller.altArmed,
            locked: controller.altLocked,
            onTrigger: controller.toggleAlt,
            onHold: controller.lockAlt,
          ),
          _ExtraKeyButton(
            key: const ValueKey('terminal-key-paste'),
            icon: Symbols.content_paste,
            semanticsLabel: l10n.filesMenuPaste,
            onTrigger: () => unawaited(
              pasteInTerminal(
                context,
                controller.terminal,
                () => controller.liveShell,
              ),
            ),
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
            key: const ValueKey('terminal-key-right'),
            icon: Symbols.arrow_forward,
            semanticsLabel: 'Right arrow',
            repeat: true,
            onTrigger: () => controller.sendExtraKey(TerminalExtraKey.right),
          ),
          _ExtraKeyButton(
            key: const ValueKey('terminal-key-pgdn'),
            label: 'PgDn',
            repeat: true,
            onTrigger: () => controller.sendExtraKey(TerminalExtraKey.pageDown),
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
              final width = constraints.maxWidth;
              Widget row(List<Widget> keys) => SizedBox(
                height: keyHeight,
                child: Row(
                  spacing: _spacing,
                  children: [for (final key in keys) Expanded(child: key)],
                ),
              );
              double needed(int keys, double each) =>
                  keys * each + (keys - 1) * _spacing;
              if (compact) {
                return row([
                  upper.first,
                  ...lower.take(4),
                  upper[5],
                  ...lower.skip(4).take(3),
                ]);
              }
              final all = [...upper, ...lower];
              if (width >= needed(all.length, _comfortableWidth)) {
                return row(all);
              }
              if (width >= needed(upper.length, minKeyWidth)) {
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  spacing: _spacing,
                  children: [row(upper), row(lower)],
                );
              }
              return Wrap(
                spacing: _spacing,
                runSpacing: _spacing,
                children: [
                  for (final key in all)
                    SizedBox(width: minKeyWidth, height: keyHeight, child: key),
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
    this.locked = false,
    this.repeat = false,
    required this.onTrigger,
    this.onHold,
  });

  final String? label;
  final IconData? icon;
  final String? semanticsLabel;
  final bool active;
  final bool locked;
  final bool repeat;
  final VoidCallback onTrigger;
  final VoidCallback? onHold;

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
    if (widget.onHold case final onHold?) {
      _delayTimer = Timer(_initialDelay, () {
        if (mounted && _pressed) onHold();
      });
    }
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
              width: widget.locked ? 2.5 : 1,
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
