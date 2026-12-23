import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../shared/l10n/l10n_context.dart';
import '../../shared/sessions/session_history_source.dart';
import '../../shared/sessions/session_live_source.dart';
import 'project_contexts_controller.dart';
import 'session_actions_menu.dart';
import 'session_history_launcher.dart';
import 'session_mute.dart';
import 'sessions_controller.dart';

/// The session-row actions of a surface without a menu button, the tabs-off
/// toolbar title and a Recent row (#666): a long press, a secondary click, the
/// Menu key, Shift+F10 or the semantic action open them, without selecting or
/// navigating to the session merely to open the menu.
class SessionRowMenu extends StatefulWidget {
  const SessionRowMenu({
    super.key,
    required this.catalog,
    required this.contexts,
    required this.row,
    required this.commands,
    required this.containerKey,
    this.focusable = false,
    required this.child,
  });

  final SessionsController catalog;
  final ProjectContextsController contexts;
  final SessionSummary row;

  /// See [SessionActionsMenu.commands] and [SessionActionsMenu.containerKey].
  final bool commands;
  final Key containerKey;

  /// Whether the surface takes the focus itself; a [child] that already does
  /// stays the only focus stop.
  final bool focusable;
  final Widget child;

  @override
  State<SessionRowMenu> createState() => _SessionRowMenuState();
}

class _SessionRowMenuState extends State<SessionRowMenu> {
  final _menu = GlobalKey<PopupMenuButtonState>();
  final _anchor = GlobalKey();
  Offset _offset = Offset.zero;
  bool _openingHistory = false;

  void _open({Offset? point, bool haptic = false}) {
    if (haptic) unawaited(HapticFeedback.selectionClick());
    final box = _anchor.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return;
    setState(
      () => _offset = point == null
          ? Offset.zero
          : point - box.localToGlobal(Offset.zero),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _menu.currentState?.showButtonMenu();
    });
  }

  Future<void> _history() async {
    final catalog = widget.catalog;
    final row = widget.row;
    if (_openingHistory ||
        catalog.loading ||
        catalog.hosts.loading ||
        catalog.hosts.storageError) {
      return;
    }
    setState(() => _openingHistory = true);
    try {
      await pushSessionHistory(context, catalog: catalog, row: row);
    } finally {
      if (mounted) setState(() => _openingHistory = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final catalog = widget.catalog;
    final row = widget.row;
    final directory = row.info.project?.canonicalDirectory;
    final canPin =
        row.info.lineage.parent == null &&
        directory != null &&
        widget.contexts.open.contains(directory);
    final historyAvailable =
        context.watch<SessionHistoryFactory?>() != null &&
        context.watch<SessionLiveDirectory?>() != null;
    final canMute =
        row.info.lineage.parent == null &&
        watchSessionMuted(context, row.info.ref) != null;
    if (!widget.commands && !canPin && !historyAvailable && !canMute) {
      return widget.child;
    }
    final historyEnabled =
        !_openingHistory &&
        !catalog.loading &&
        !catalog.hosts.loading &&
        !catalog.hosts.storageError;
    final control = SessionActionsMenu(
      controller: catalog,
      row: row,
      menuKey: _menu,
      containerKey: widget.containerKey,
      pinned: widget.contexts.isPinned(row),
      commands: widget.commands,
      onPin: canPin
          ? (pin) => unawaited(widget.contexts.setPinned(row, pinned: pin))
          : null,
      onHistory: historyAvailable ? () => unawaited(_history()) : null,
      historyEnabled: historyEnabled,
      offset: _offset,
      child: const SizedBox(width: 1, height: 1),
    );
    final surface = Semantics(
      customSemanticsActions: {
        CustomSemanticsAction(label: context.v2L10n.sessionsActionsMenu): () =>
            _open(haptic: true),
      },
      child: Stack(
        alignment: Alignment.center,
        children: [
          widget.child,
          Positioned.fill(
            child: IgnorePointer(
              child: Center(
                child: SizedBox(
                  key: _anchor,
                  width: 1,
                  height: 1,
                  child: ExcludeSemantics(
                    child: ExcludeFocus(
                      excluding: !widget.focusable,
                      child: control,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onSecondaryTapUp: (details) => _open(point: details.globalPosition),
      onLongPress: () => _open(haptic: true),
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.contextMenu): _open,
          const SingleActivator(LogicalKeyboardKey.f10, shift: true): _open,
        },
        child: widget.focusable ? Focus(child: surface) : surface,
      ),
    );
  }
}
