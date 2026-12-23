import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:provider/provider.dart';

import '../../platform/sessions/session_tabs_store.dart';
import '../../shared/l10n/l10n_context.dart';
import '../../shared/sessions/server_path.dart';
import '../../shared/sessions/session_history_source.dart';
import '../../shared/sessions/session_live_source.dart';
import '../../shared/widgets/app_snack_bar.dart';
import 'project_contexts_controller.dart';
import 'session_actions_menu.dart';
import 'session_history_launcher.dart';
import 'session_mute.dart';
import 'session_tab_icon_picker.dart';
import 'session_tab_projection.dart';
import 'session_tabs_controller.dart';
import 'sessions_controller.dart';

/// The sidebar's session actions, opened from the tab body without selecting
/// it, plus its local glyph and project actions.
class SessionTabMenu extends StatefulWidget {
  const SessionTabMenu({
    super.key,
    required this.tabs,
    required this.tab,
    required this.onCloseMany,
    required this.child,
  });
  final SessionTabsController tabs;
  final SessionTab tab;
  final void Function(SessionTab tab, SessionTabCloseScope scope) onCloseMany;
  final Widget child;
  @override
  State<SessionTabMenu> createState() => _SessionTabMenuState();
}

class _SessionTabMenuState extends State<SessionTabMenu> {
  final _menu = MenuController();
  final _menuFocus = FocusNode(
    debugLabel: 'session-tab-menu',
    skipTraversal: true,
  );
  final _anchor = GlobalKey();
  bool _openingHistory = false;

  @override
  void dispose() {
    _menuFocus.dispose();
    super.dispose();
  }

  void _open({Offset? point, bool haptic = false}) {
    if (haptic) unawaited(HapticFeedback.selectionClick());
    final box = _anchor.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return;
    final offset = point == null
        ? Offset.zero
        : point - box.localToGlobal(Offset.zero);
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        if (mounted) _menu.open(position: offset);
      })
      ..ensureVisualUpdate();
  }

  void _notice(String text) {
    if (!mounted) return;
    showAppSnackBar(ScaffoldMessenger.maybeOf(context), text);
  }

  Future<void> _icon() async {
    final tabs = widget.tabs;
    final tab = widget.tab;
    final result = await showSessionTabIconPicker(
      context,
      currentPresetId: tabs.iconFor(tab.ref),
      projectIcon: context.read<SessionsController?>()?.projects.iconFor(
        tab.project,
      ),
    );
    if (result == null || !mounted) return;
    final contexts = context.read<ProjectContextsController?>();
    final directory = tab.project?.canonicalDirectory;
    final allowed =
        !tabs.deleted(tab.ref) &&
        (directory == null || contexts?.open.contains(directory) == true);
    if (!allowed || !await tabs.setIcon(tab, result.presetId)) {
      if (mounted) _notice(context.v2L10n.sessionTabIconSaveFailed);
    }
  }

  Future<void> _closeProject() async {
    final contexts = context.read<ProjectContextsController?>();
    final directory = widget.tab.project?.canonicalDirectory;
    if (contexts == null ||
        directory == null ||
        contexts.busy ||
        contexts.open.length <= 1) {
      return;
    }
    final router = GoRouter.of(context);
    final messenger = ScaffoldMessenger.maybeOf(context);
    final failed = context.v2L10n.projectsUnavailable;
    final before = router.routeInformationProvider.value.uri;
    final shown = contexts.active == directory;
    final saved = await contexts.close(directory);
    // This menu leaves with the project's tabs; the router and messenger it
    // captured still finish the close.
    if (!saved) {
      if (messenger?.mounted ?? false) {
        showAppSnackBar(messenger, failed);
      }
    } else if (shown && router.routeInformationProvider.value.uri == before) {
      final next = contexts.active;
      final view = next == null ? null : contexts.viewOf(next);
      router.go(
        view == null
            ? '/sessions'
            : Uri(
                pathSegments: ['', 's', view.host.value, view.nativeId],
              ).toString(),
      );
    }
  }

  Future<void> _history(SessionsController catalog, SessionSummary row) async {
    final factory = context.read<SessionHistoryFactory?>();
    final profile = catalog.selectedProfile;
    if (_openingHistory ||
        factory == null ||
        profile == null ||
        catalog.loading ||
        catalog.hosts.loading ||
        catalog.hosts.storageError ||
        profile.id != row.info.ref.host.value ||
        catalog.findSession(row.info.ref) == null) {
      return;
    }
    setState(() => _openingHistory = true);
    try {
      await pushSessionHistory(context, catalog: catalog, row: row);
    } finally {
      if (mounted) setState(() => _openingHistory = false);
    }
  }

  Widget _closeTabsMenu() {
    final l10n = context.v2L10n;
    final projection = widget.tabs.projection(widget.tab.ref.host);
    List<SessionTab> targets(SessionTabCloseScope scope) =>
        projection.closeTargets(widget.tab, scope);
    Widget item(String key, SessionTabCloseScope scope, String label) =>
        MenuItemButton(
          key: ValueKey(key),
          onPressed: targets(scope).isEmpty
              ? null
              : () => widget.onCloseMany(widget.tab, scope),
          child: Text(label),
        );
    return SubmenuButton(
      key: const ValueKey('session-tab-close-menu'),
      menuChildren: [
        item(
          'session-tab-close-right',
          SessionTabCloseScope.toRight,
          l10n.sessionTabCloseToRight,
        ),
        if (widget.tab.project != null)
          item(
            'session-tab-close-others-project',
            SessionTabCloseScope.othersInProject,
            l10n.sessionTabCloseOthersInProject,
          ),
        item(
          'session-tab-close-others',
          SessionTabCloseScope.others,
          l10n.sessionTabCloseOthers,
        ),
      ],
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Symbols.close),
          const SizedBox(width: 8),
          Flexible(child: Text(l10n.sessionTabCloseMenu)),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.v2L10n;
    final catalog = context.watch<SessionsController?>();
    final contexts = context.watch<ProjectContextsController?>();
    final row = catalog?.findSession(widget.tab.ref);
    final directory = widget.tab.project?.canonicalDirectory;
    final open =
        contexts != null &&
        directory != null &&
        contexts.open.contains(directory);
    final closeLabel = open
        ? l10n.chatCloseProject(serverPathName(directory))
        : null;
    final closeReason = contexts?.open.length == 1
        ? l10n.projectProviderErrorAtLeastOneContext
        : contexts?.busy == true
        ? l10n.sessionsActionUnavailableBusy
        : null;
    final history =
        context.watch<SessionHistoryFactory?>() != null &&
        context.watch<SessionLiveDirectory?>() != null;
    final muted = watchSessionMuted(context, widget.tab.ref);
    final control = row != null && catalog != null
        ? SessionActionsMenu(
            controller: catalog,
            row: row,
            menuController: _menu,
            menuFocusNode: _menuFocus,
            anchorBeforeCloseProject: [_closeTabsMenu()],
            pinned: widget.tabs.isPinned(widget.tab),
            commands: catalog.lists(row.info.ref),
            onPin: open
                ? (pin) => unawaited(contexts.setPinned(row, pinned: pin))
                : null,
            onHistory: history ? () => unawaited(_history(catalog, row)) : null,
            historyEnabled:
                !_openingHistory &&
                !catalog.loading &&
                !catalog.hosts.loading &&
                !catalog.hosts.storageError,
            onChangeIcon: () => unawaited(_icon()),
            onCloseProject: open ? () => unawaited(_closeProject()) : null,
            closeProjectLabel: closeLabel,
            closeProjectReason: closeReason,
            child: Focus(
              focusNode: _menuFocus,
              skipTraversal: true,
              child: const SizedBox(width: 1, height: 1),
            ),
          )
        : MenuAnchor(
            controller: _menu,
            childFocusNode: _menuFocus,
            consumeOutsideTap: true,
            crossAxisUnconstrained: false,
            menuChildren: [
              if (muted != null)
                MenuItemButton(
                  key: ValueKey('session-mute-${widget.tab.ref.storageKey}'),
                  onPressed: () => unawaited(
                    setSessionMuted(context, widget.tab.ref, muted: !muted),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        muted
                            ? Symbols.notifications
                            : Symbols.notifications_off,
                      ),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          muted
                              ? l10n.sessionUnmuteNotifications
                              : l10n.sessionMuteNotifications,
                        ),
                      ),
                    ],
                  ),
                ),
              MenuItemButton(
                onPressed: () => unawaited(_icon()),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Symbols.category),
                    const SizedBox(width: 8),
                    Flexible(child: Text(l10n.sessionTabChangeIconAction)),
                  ],
                ),
              ),
              _closeTabsMenu(),
              if (closeLabel != null)
                MenuItemButton(
                  onPressed: closeReason == null
                      ? () => unawaited(_closeProject())
                      : null,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Symbols.close,
                        color: Theme.of(context).colorScheme.error,
                      ),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              closeLabel,
                              style: TextStyle(
                                color: Theme.of(context).colorScheme.error,
                              ),
                            ),
                            if (closeReason != null)
                              Text(
                                closeReason,
                                style: Theme.of(context).textTheme.bodySmall
                                    ?.copyWith(
                                      color: Theme.of(
                                        context,
                                      ).colorScheme.onSurfaceVariant,
                                    ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
            ],
            child: Focus(
              focusNode: _menuFocus,
              skipTraversal: true,
              child: const SizedBox(width: 1, height: 1),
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
        child: Semantics(
          customSemanticsActions: {
            CustomSemanticsAction(label: l10n.sessionsActionsMenu): () =>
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
    );
  }
}
