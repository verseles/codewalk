// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import 'terminal_controller.dart';
import 'terminal_panel.dart';

/// Synchronizes a root [OverlayEntry] when [controller.maximized] is true so
/// the SAME live `Terminal` instance lifts above AppBar, sidebar/drawer,
/// composer, and timeline without reconnecting (#63).
class TerminalFullscreenHost extends StatefulWidget {
  const TerminalFullscreenHost({
    super.key,
    required this.controller,
    required this.hasPendingInteraction,
    required this.child,
  });

  final SessionTerminalController controller;
  final bool hasPendingInteraction;
  final Widget child;

  @override
  State<TerminalFullscreenHost> createState() => _TerminalFullscreenHostState();
}

class _TerminalFullscreenHostState extends State<TerminalFullscreenHost> {
  OverlayEntry? _entry;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) => _sync());
  }

  @override
  void didUpdateWidget(covariant TerminalFullscreenHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller, widget.controller)) {
      oldWidget.controller.removeListener(_onChanged);
      widget.controller.addListener(_onChanged);
      WidgetsBinding.instance.addPostFrameCallback((_) => _sync());
    } else if (oldWidget.hasPendingInteraction !=
            widget.hasPendingInteraction &&
        _entry != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _entry?.markNeedsBuild();
      });
    }
  }

  void _onChanged() {
    if (!mounted) return;
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _sync());
    } else {
      _sync();
    }
  }

  void _sync() {
    if (!mounted) return;
    final show = widget.controller.panelOpen && widget.controller.maximized;
    if (show && _entry == null) {
      final overlay = Overlay.maybeOf(context, rootOverlay: true);
      if (overlay == null) return;
      final entry = OverlayEntry(
        builder: (overlayContext) {
          final insets = MediaQuery.viewInsetsOf(overlayContext);
          return Positioned.fill(
            child: Material(
              key: const ValueKey('terminal-fullscreen-overlay'),
              color: Theme.of(
                overlayContext,
              ).colorScheme.surfaceContainerLowest,
              child: SafeArea(
                child: Padding(
                  padding: EdgeInsets.only(bottom: insets.bottom),
                  child: TerminalSurface(
                    controller: widget.controller,
                    hasPendingInteraction: widget.hasPendingInteraction,
                  ),
                ),
              ),
            ),
          );
        },
      );
      _entry = entry;
      overlay.insert(entry);
    } else if (!show && _entry != null) {
      _removeEntry();
    }
  }

  void _removeEntry() {
    final entry = _entry;
    _entry = null;
    entry?.remove();
    entry?.dispose();
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onChanged);
    _removeEntry();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
