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
import 'sessions_controller.dart';

/// The tabs-off toolbar title's session-row actions, without selecting or
/// navigating the shown session merely to open the menu.
class SessionTitleActionsMenu extends StatefulWidget {
  const SessionTitleActionsMenu({
    super.key,
    required this.catalog,
    required this.contexts,
    required this.row,
    required this.child,
  });

  final SessionsController catalog;
  final ProjectContextsController contexts;
  final SessionSummary row;
  final Widget child;

  @override
  State<SessionTitleActionsMenu> createState() =>
      _SessionTitleActionsMenuState();
}

class _SessionTitleActionsMenuState extends State<SessionTitleActionsMenu> {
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
    final commands = catalog.lists(row.info.ref);
    if (!commands && !canPin && !historyAvailable) return widget.child;
    final historyEnabled =
        !_openingHistory &&
        !catalog.loading &&
        !catalog.hosts.loading &&
        !catalog.hosts.storageError;
    final control = SessionActionsMenu(
      controller: catalog,
      row: row,
      menuKey: _menu,
      containerKey: const ValueKey('workspace-session-title-actions'),
      pinned: widget.contexts.isPinned(row),
      commands: commands,
      onPin: canPin
          ? (pin) => unawaited(widget.contexts.setPinned(row, pinned: pin))
          : null,
      onHistory: historyAvailable ? () => unawaited(_history()) : null,
      historyEnabled: historyEnabled,
      offset: _offset,
      child: const SizedBox(width: 1, height: 1),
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
        child: Focus(
          child: Semantics(
            customSemanticsActions: {
              CustomSemanticsAction(
                label: context.v2L10n.sessionsActionsMenu,
              ): () =>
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
                        child: ExcludeSemantics(child: control),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
