import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:provider/provider.dart';
import 'package:xterm/xterm.dart';

import '../../app/app_preferences_controller.dart';
import '../../shared/l10n/generated/v2_localizations.dart';
import '../../shared/l10n/l10n_context.dart';
import '../../shared/sessions/session_terminal.dart';
import '../../shared/theme/conversation_font_loader.dart';
import '../../shared/theme/conversation_fonts.dart';
import '../../shared/widgets/app_indeterminate_progress.dart';
import 'terminal_controller.dart';
import 'terminal_extra_keys.dart';
import 'terminal_interaction.dart';

/// Shared interactive terminal surface used by both the inline resizable panel
/// and the root-overlay maximized view (#291, #63, #124, #189).
///
/// Header controls live OUTSIDE [TerminalView]'s focus subtree and trigger on
/// `Listener.onPointerDown` (plus `onPressed` for keyboard users) so the first
/// tap always works while the Android IME is open and immediately triggers a
/// synchronous layout update.
class TerminalSurface extends StatelessWidget {
  const TerminalSurface({
    super.key,
    required this.controller,
    this.hasPendingInteraction = false,
  });

  final SessionTerminalController controller;
  final bool hasPendingInteraction;

  /// The system's font, with the bundled one for the icons (Nerd Font) that
  /// many programs draw and few devices have.
  static final _textStyle = TerminalStyle(
    fontFamilyFallback: [
      ...const TerminalStyle().fontFamilyFallback.take(5),
      monaspaceNeonFamily,
      ...const TerminalStyle().fontFamilyFallback.skip(5),
    ],
  );

  TerminalTheme _themeOf(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final base = dark
        ? TerminalThemes.defaultTheme
        : TerminalThemes.whiteOnBlack;
    return TerminalTheme(
      cursor: scheme.primary,
      selection: scheme.primary.withValues(alpha: 0.35),
      foreground: dark ? scheme.onSurface : const Color(0xFFE6EDF3),
      background: dark
          ? scheme.surfaceContainerLowest
          : const Color(0xFF0D1117),
      black: base.black,
      red: base.red,
      green: base.green,
      yellow: base.yellow,
      blue: base.blue,
      magenta: base.magenta,
      cyan: base.cyan,
      white: base.white,
      brightBlack: base.brightBlack,
      brightRed: base.brightRed,
      brightGreen: base.brightGreen,
      brightYellow: base.brightYellow,
      brightBlue: base.brightBlue,
      brightMagenta: base.brightMagenta,
      brightCyan: base.brightCyan,
      brightWhite: base.brightWhite,
      searchHitBackground: scheme.secondaryContainer,
      searchHitBackgroundCurrent: scheme.primaryContainer,
      searchHitForeground: scheme.onSecondaryContainer,
    );
  }

  String? _statusMessage(V2Localizations l10n) {
    if (controller.closeFailed) return l10n.terminalCloseFailed;
    if (controller.opening ||
        controller.phase == SessionTerminalPhase.connecting) {
      return l10n.terminalConnecting;
    }
    if (controller.phase == SessionTerminalPhase.reconnecting) {
      return l10n.terminalReconnecting;
    }
    return switch (controller.phase) {
      SessionTerminalPhase.exited => l10n.terminalExited,
      SessionTerminalPhase.refused => l10n.terminalRefused,
      SessionTerminalPhase.stale => l10n.terminalStale,
      SessionTerminalPhase.unavailable =>
        controller.lastFailure == SessionTerminalFailure.authRequired
            ? l10n.terminalAuthRequired
            : l10n.terminalUnavailable,
      SessionTerminalPhase.idle ||
      SessionTerminalPhase.connecting ||
      SessionTerminalPhase.reconnecting ||
      SessionTerminalPhase.live => null,
    };
  }

  KeyEventResult _handleTerminalKey(FocusNode node, KeyEvent event) {
    if (controller.maximized &&
        event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.escape) {
      final kb = HardwareKeyboard.instance;
      if (!kb.isControlPressed &&
          !kb.isAltPressed &&
          !kb.isMetaPressed &&
          !kb.isShiftPressed) {
        controller.setMaximized(false);
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    // Loads it once; until then the icons are the system's.
    unawaited(
      context.read<ConversationFontLoader?>()?.use(
        ConversationTextFont.system,
        ConversationCodeFont.monaspaceNeon,
      ),
    );
    final preferences = context.watch<AppPreferencesController?>();
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final l10n = context.v2L10n;
        final scheme = Theme.of(context).colorScheme;
        final status = _statusMessage(l10n);
        final busy =
            controller.opening ||
            controller.phase == SessionTerminalPhase.connecting ||
            controller.phase == SessionTerminalPhase.reconnecting;
        final disconnected =
            controller.phase == SessionTerminalPhase.exited ||
            controller.phase == SessionTerminalPhase.refused ||
            controller.phase == SessionTerminalPhase.stale ||
            controller.phase == SessionTerminalPhase.unavailable;

        final letters =
            preferences?.terminalFontSize ??
            AppPreferencesController.terminalFontSizeDefault;
        return LayoutBuilder(
          builder: (context, constraints) => Column(
            children: [
              // Header sits as a sibling OUTSIDE TerminalView's focus subtree (#124/#189).
              Container(
                key: const ValueKey('terminal-header'),
                height: 36,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHigh,
                  border: Border(
                    bottom: BorderSide(color: scheme.outlineVariant),
                  ),
                ),
                child: Row(
                  children: [
                    Icon(Symbols.terminal, size: 16, color: scheme.onSurface),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        l10n.terminalTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.labelLarge,
                      ),
                    ),
                    if (busy)
                      const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 6),
                        child: AppIndeterminateRing(size: 14, strokeWidth: 2),
                      ),
                    if (controller.maximized && hasPendingInteraction)
                      Padding(
                        padding: const EdgeInsets.only(right: 4),
                        child: _ImmediateTerminalActionChip(
                          key: const ValueKey('terminal-pending-badge'),
                          label: l10n.terminalPendingActionBadge,
                          onAction: () => controller.setMaximized(false),
                        ),
                      ),
                    _ImmediateTerminalIconButton(
                      key: const ValueKey('terminal-reconnect'),
                      icon: Symbols.refresh,
                      tooltip: l10n.terminalReconnect,
                      onAction: () => unawaited(controller.reconnect()),
                    ),
                    _ImmediateTerminalIconButton(
                      key: ValueKey(
                        controller.maximized
                            ? 'terminal-restore'
                            : 'terminal-maximize',
                      ),
                      icon: controller.maximized
                          ? Symbols.close_fullscreen
                          : Symbols.open_in_full,
                      tooltip: controller.maximized
                          ? l10n.terminalRestore
                          : l10n.terminalMaximize,
                      onAction: controller.toggleMaximized,
                    ),
                    _ImmediateTerminalIconButton(
                      key: const ValueKey('terminal-minimize'),
                      icon: Symbols.minimize,
                      tooltip: l10n.terminalMinimize,
                      onAction: controller.minimize,
                    ),
                    _ImmediateTerminalIconButton(
                      key: const ValueKey('terminal-close'),
                      icon: Symbols.close,
                      tooltip: l10n.terminalClose,
                      onAction: () => unawaited(controller.closeTerminal()),
                    ),
                  ],
                ),
              ),
              if (status != null)
                Container(
                  key: const ValueKey('terminal-status-banner'),
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  color: disconnected
                      ? scheme.errorContainer
                      : scheme.surfaceContainer,
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          status,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(
                                color: disconnected
                                    ? scheme.onErrorContainer
                                    : scheme.onSurfaceVariant,
                              ),
                        ),
                      ),
                      if (disconnected)
                        TextButton(
                          key: ValueKey(
                            controller.closeFailed
                                ? 'terminal-banner-close'
                                : 'terminal-banner-reconnect',
                          ),
                          style: TextButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          onPressed: controller.closeFailed
                              ? () => unawaited(controller.closeTerminal())
                              : () => unawaited(controller.reconnect()),
                          child: Text(switch ((
                            controller.closeFailed,
                            controller.dismissFailedClose,
                          )) {
                            (true, true) => l10n.chatClose,
                            (true, false) => l10n.terminalClose,
                            (false, _) => l10n.terminalReconnect,
                          }),
                        ),
                    ],
                  ),
                ),
              Expanded(
                child: FocusScope(
                  child: TerminalInteraction(
                    terminal: controller.terminal,
                    selection: controller.viewController,
                    focusNode: controller.focusNode,
                    shell: () => controller.liveShell,
                    build: (context, hooks) => TerminalView(
                      controller.terminal,
                      key: hooks.key,
                      scrollController: hooks.scroll,
                      shortcuts: hooks.shortcuts,
                      onTapUp: hooks.onTapUp,
                      onSecondaryTapUp: hooks.onSecondaryTapUp,
                      onLongPressEnd: hooks.onLongPressEnd,
                      controller: controller.viewController,
                      focusNode: controller.focusNode,
                      autofocus: true,
                      theme: _themeOf(context),
                      textStyle: _textStyle.copyWith(fontSize: hooks.fontSize),
                      padding: const EdgeInsets.all(6),
                      readOnly: controller.phase != SessionTerminalPhase.live,
                      // Android keyboards keep suggesting words on the default
                      // email field and a password field has no suggestions;
                      // delete detection lets a touch keyboard's Backspace
                      // reach the shell after a committed word (#591).
                      keyboardType:
                          defaultTargetPlatform == TargetPlatform.android
                          ? TextInputType.visiblePassword
                          : TextInputType.emailAddress,
                      deleteDetection:
                          defaultTargetPlatform == TargetPlatform.android ||
                          defaultTargetPlatform == TargetPlatform.iOS,
                      onKeyEvent: _handleTerminalKey,
                      onRawTextInput: controller.handleRawTextInput,
                    ),
                  ),
                ),
              ),
              // The shell comes first: below that one line of it, and where
              // a message takes its place, the strip is left out.
              if (constraints.maxHeight >= 200 ||
                  (status == null &&
                      constraints.maxHeight >= 93 + letters * 1.2))
                TerminalExtraKeys(
                  controller: controller,
                  compact: constraints.maxHeight < 160 + letters * 3,
                ),
            ],
          ),
        );
      },
    );
  }
}

/// Resizable inline terminal panel docked below the timeline (#291).
///
/// Persists height to `AppPreferencesController.setTerminalPanelHeight` only
/// on drag end — temporary clamping for a short viewport or open mobile
/// keyboard never overwrites the user's saved preference.
class TerminalInlinePanel extends StatefulWidget {
  const TerminalInlinePanel({
    super.key,
    required this.controller,
    required this.maxHeight,
    this.hasPendingInteraction = false,
  });

  final SessionTerminalController controller;
  final double maxHeight;
  final bool hasPendingInteraction;

  @override
  State<TerminalInlinePanel> createState() => _TerminalInlinePanelState();
}

class _TerminalInlinePanelState extends State<TerminalInlinePanel> {
  double? _dragHeight;
  bool _dragMoved = false;

  @override
  Widget build(BuildContext context) {
    if (!widget.controller.panelOpen || widget.controller.maximized) {
      return const SizedBox.shrink();
    }
    final preferences = context.watch<AppPreferencesController?>();
    final saved =
        preferences?.terminalPanelHeight ??
        AppPreferencesController.terminalPanelHeightDefault;
    final desired = _dragHeight ?? saved;
    final availableMax = max(
      AppPreferencesController.terminalPanelHeightMin,
      widget.maxHeight,
    );
    final keyboardOpen =
        MediaQuery.viewInsetsOf(context).bottom > 0 ||
        (View.maybeOf(context)?.viewInsets.bottom ?? 0) > 0;
    final clampedByViewport = availableMax < saved;
    final displayHeight = min(
      desired.clamp(
        AppPreferencesController.terminalPanelHeightMin,
        AppPreferencesController.terminalPanelHeightMax,
      ),
      availableMax,
    );
    final scheme = Theme.of(context).colorScheme;

    return Container(
      key: const ValueKey('terminal-inline-panel'),
      height: displayHeight,
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLowest,
        border: Border(top: BorderSide(color: scheme.outlineVariant)),
      ),
      child: Column(
        children: [
          MouseRegion(
            cursor: SystemMouseCursors.resizeRow,
            child: GestureDetector(
              key: const ValueKey('terminal-resize-handle'),
              behavior: HitTestBehavior.opaque,
              onVerticalDragStart: (_) => setState(() {
                _dragHeight = displayHeight;
                _dragMoved = false;
              }),
              onVerticalDragUpdate: (details) {
                final next = ((_dragHeight ?? displayHeight) - details.delta.dy)
                    .clamp(
                      AppPreferencesController.terminalPanelHeightMin,
                      min(
                        AppPreferencesController.terminalPanelHeightMax,
                        availableMax,
                      ),
                    )
                    .toDouble();
                setState(() {
                  _dragHeight = next;
                  _dragMoved = true;
                });
              },
              onVerticalDragEnd: (_) {
                final persisted = _dragHeight;
                final moved = _dragMoved;
                setState(() {
                  _dragHeight = null;
                  _dragMoved = false;
                });
                // Never overwrite the saved preference with a height clamped
                // by an open soft keyboard or shrunk viewport (#122).
                if (persisted != null &&
                    moved &&
                    !keyboardOpen &&
                    (!clampedByViewport || persisted >= saved)) {
                  preferences?.setTerminalPanelHeight(persisted);
                }
              },
              onVerticalDragCancel: () => setState(() {
                _dragHeight = null;
                _dragMoved = false;
              }),
              child: SizedBox(
                height: 10,
                width: double.infinity,
                child: Center(
                  child: Container(
                    width: 36,
                    height: 3,
                    decoration: BoxDecoration(
                      color: scheme.outlineVariant,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
              ),
            ),
          ),
          Expanded(
            child: TerminalSurface(
              controller: widget.controller,
              hasPendingInteraction: widget.hasPendingInteraction,
            ),
          ),
        ],
      ),
    );
  }
}

/// Header action button that runs immediately on `onPointerDown` (preventing
/// Android IME focus-loss from swallowing the first tap, #124/#189) while
/// still honoring keyboard activation via `onPressed` without double-firing.
class _ImmediateTerminalIconButton extends StatefulWidget {
  const _ImmediateTerminalIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onAction,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onAction;

  @override
  State<_ImmediateTerminalIconButton> createState() =>
      _ImmediateTerminalIconButtonState();
}

class _ImmediateTerminalIconButtonState
    extends State<_ImmediateTerminalIconButton> {
  bool _handledPointer = false;

  void _onPointerDown(PointerDownEvent event) {
    _handledPointer = true;
    widget.onAction();
  }

  void _onPressed() {
    if (_handledPointer) {
      _handledPointer = false;
      return;
    }
    widget.onAction();
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: _onPointerDown,
      onPointerCancel: (_) => _handledPointer = false,
      child: IconButton(
        tooltip: widget.tooltip,
        icon: Icon(widget.icon, size: 18),
        padding: const EdgeInsets.all(6),
        constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
        visualDensity: VisualDensity.compact,
        onPressed: _onPressed,
      ),
    );
  }
}

class _ImmediateTerminalActionChip extends StatefulWidget {
  const _ImmediateTerminalActionChip({
    super.key,
    required this.label,
    required this.onAction,
  });

  final String label;
  final VoidCallback onAction;

  @override
  State<_ImmediateTerminalActionChip> createState() =>
      _ImmediateTerminalActionChipState();
}

class _ImmediateTerminalActionChipState
    extends State<_ImmediateTerminalActionChip> {
  bool _handledPointer = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: (_) {
        _handledPointer = true;
        widget.onAction();
      },
      onPointerCancel: (_) => _handledPointer = false,
      child: ActionChip(
        label: Text(
          widget.label,
          style: Theme.of(
            context,
          ).textTheme.labelSmall?.copyWith(color: scheme.onTertiaryContainer),
        ),
        backgroundColor: scheme.tertiaryContainer,
        visualDensity: VisualDensity.compact,
        padding: EdgeInsets.zero,
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        onPressed: () {
          if (_handledPointer) {
            _handledPointer = false;
            return;
          }
          widget.onAction();
        },
      ),
    );
  }
}
