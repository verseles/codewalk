import 'dart:async';
import 'dart:ui' show AppExitType;

import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/foundation.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:provider/provider.dart';

import '../features/agent_rules/agent_rules_card.dart';
import '../features/files/project_file_editor_controller.dart';
import '../features/files/project_files_page.dart';
import '../features/hosts/endpoint_health_controller.dart';
import '../features/hosts/endpoint_health_view.dart';
import '../features/sessions/project_contexts_controller.dart';
import '../features/sessions/project_icon_view.dart';
import '../features/sessions/project_picker_dialog.dart';
import '../features/sessions/session_mute.dart';
import '../features/sessions/session_row_menu.dart';
import '../features/sessions/session_tab_strip.dart';
import '../features/sessions/session_tabs_controller.dart';
import '../features/sessions/sessions_controller.dart';
import '../features/sessions/sessions_page.dart';
import '../features/sessions/workspace_draft_controller.dart';
import '../features/sessions/workspace_draft_page.dart';
import '../features/settings/release_announcements_host.dart';
import '../features/settings/update_activity_host.dart';
import '../features/settings/update_discovery_host.dart';
import '../features/setup/setup_assistant_controller.dart';
import '../features/setup/tour.dart';
import '../shared/l10n/l10n_context.dart';
import '../shared/layout/window_size_class.dart';
import '../shared/sessions/session_live_source.dart';
import '../shared/shortcuts/shortcut_action.dart';
import '../shared/theme/app_theme.dart';
import '../shared/theme/theme_preferences.dart';
import '../shared/widgets/route_covered.dart';
import 'app_keyboard_shortcuts.dart';
import 'app_preferences_controller.dart';
import 'desktop_window_band.dart';
import 'desktop_window_controller.dart';
import 'project_files_sidebar.dart';
import 'resizable_session_pane.dart';
import 'workspace_actions.dart';
import 'workspace_chrome.dart';
import 'workspace_chrome_controller.dart';
import 'workspace_controller.dart';

/// The workspace of the legacy client: the projects and their sessions on the
/// start side, the chat beside them.
///
/// A compact window gives the chat the whole window, the open session or the
/// workspace home, and keeps the list in a drawer; from 600 dp the list stays
/// beside the chat in a pane that can be hidden, its project and settings
/// then reached from the bar. A medium window keeps the pane at 260 dp; from
/// 840 dp it is resizable (160–500 dp, 300 by default) and leaves the chat
/// at least 320 dp. From 1100 dp the shown conversation's project files can
/// sit between them (#588). Servers, settings and pairing are
/// secondary pages with a way back to the workspace.
class AppShell extends StatelessWidget {
  const AppShell({super.key, required this.location, required this.child});

  final String location;
  final Widget child;

  static bool isWorkspace(String location) =>
      location == '/' || location == '/sessions' || location.startsWith('/s/');

  @override
  Widget build(BuildContext context) {
    final notices =
        isWorkspace(location) &&
        !(context.watch<TourController?>()?.busy ?? false);
    return ReleaseAnnouncementsHost(
      enabled: notices,
      child: UpdateDiscoveryHost(
        enabled: notices,
        child: UpdateActivityHost(child: _build(context)),
      ),
    );
  }

  Widget _build(BuildContext context) {
    final l10n = context.v2L10n;
    // The window band replaces the system title bar on every page and width.
    final window = context.watch<DesktopWindowController?>();
    final band = window != null && window.active ? window : null;
    if (!isWorkspace(location)) {
      // A launch on another page spends the return to the last tab, so a
      // later visit to the list stays there.
      context.read<SessionTabsController?>()?.takeLaunchTab();
      // The add form is a dialog there, over the assistant and its bar.
      final overSetup =
          location == '/pair' &&
          !context.windowSizeClass.isCompact &&
          (context.watch<SetupAssistantController?>()?.active ?? false);
      final title = switch (location) {
        '/hosts' || '/pair' => l10n.settingsServersTitle,
        _ => 'CodeWalk',
      };
      return _banded(
        band,
        Scaffold(
          // Settings bring their own bar, which knows the open section
          // (#551), and so does the assistant, which knows its step.
          appBar: location == '/settings' || location == '/setup' || overSetup
              ? null
              : AppBar(
                  // A page opened from the list returns to it; one opened by
                  // a link has nothing under it and goes to the list.
                  leading: BackButton(
                    key: const ValueKey('workspace-back'),
                    onPressed: () => context.canPop()
                        ? context.pop()
                        : context.go('/sessions'),
                  ),
                  title: Text(title),
                ),
          body: child,
        ),
      );
    }
    final home = location == '/' || location == '/sessions';
    final hasServer =
        context.watch<SessionsController?>()?.selectedProfile != null;
    final tabs = context.read<SessionTabsController?>();
    final workspace = KeyboardActionScope(
      handlers: {
        ShortcutAction.newChat: () => _create(context),
        ShortcutAction.focusInput: () => _focusComposer(context),
        ShortcutAction.quickOpen: () => _quickOpen(context),
        ShortcutAction.refresh: () => _refresh(context),
        ShortcutAction.closeApp: () {
          if (!(context.read<WorkspaceActions?>()?.closeTab() ?? false)) {
            _closeWindow(context);
          }
        },
        if (_desktop) ShortcutAction.quitApp: _quit,
      },
      // Keeps the keyboard inside the workspace when nothing in it has the
      // focus, or a field in it lets the focus go, so its shortcuts reach
      // this scope.
      child: FocusScope(
        autofocus: true,
        skipTraversal: true,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            final size = WindowSizeClass.fromWidth(width);
            final density =
                context.watch<AppPreferencesController?>()?.density ??
                AppDensity.normal;
            if (size.isCompact) {
              // The toolbar and chat share traversal; the open drawer keeps
              // its own focus scope and handles Escape before the composer.
              return _WorkspaceEscape(
                child: _banded(
                  band,
                  Scaffold(
                    appBar: _WorkspaceAppBar(
                      bar: AppBar(
                        toolbarHeight: _toolbarHeight(density, compact: true),
                        leadingWidth: 42,
                        titleSpacing: 0,
                        leading: Builder(
                          builder: (context) => TourAnchor(
                            TourTarget.conversations,
                            child: WorkspaceMenuButton(
                              openDrawer: Scaffold.of(context).openDrawer,
                            ),
                          ),
                        ),
                        title: hasServer
                            ? const _ToolbarProjectTitle(compact: true)
                            : const Text('CodeWalk'),
                        actions: [
                          WorkspaceAppBarActions(
                            compact: true,
                            pinBudget: WorkspaceAppBarActions.computePinBudget(
                              context,
                              toolbarWidth: width,
                              leadingWidth: 42,
                              titleSpacing: 0,
                              compact: true,
                            ),
                          ),
                        ],
                      ),
                    ),
                    drawer: Drawer(
                      child: _WorkspaceEscape(
                        child: SafeArea(
                          child: _SessionList(location, drawer: true),
                        ),
                      ),
                    ),
                    body: _WorkspaceEscape(
                      keepFocus: false,
                      child: _WorkspaceBack(
                        child: _homeTabs(context, tabs, home),
                      ),
                    ),
                  ),
                ),
              );
            }
            final preferences = context.watch<AppPreferencesController?>();
            final hidden = preferences?.sessionPaneHidden ?? false;
            // From 1100 dp the project files sit beside the chat (#588).
            final files = ProjectFilesSidebarFrame.fits(width);
            final chat = ProjectFilesSidebarFrame(
              enabled: files,
              chat: _WorkspaceBack(child: AgentRulesHost(child: child)),
            );
            // With the tabs turned off the toolbar rides in the window band,
            // and its free space drags the window (#607).
            // A narrower workspace keeps the toolbar's own row: beside the
            // window controls its actions would not fit.
            final barInBand =
                band != null &&
                size.isAtLeastExpanded &&
                !(preferences?.showSessionTabs ?? true);
            final hiddenActions = hidden
                ? _hiddenPaneActions(context, preferences)
                : const <Widget>[];
            final widePinBudget = WorkspaceAppBarActions.computePinBudget(
              context,
              toolbarWidth: width,
              leadingWidth: kToolbarHeight,
              titleSpacing: AppDensitySpacing.appBarTitleSpacing(density),
              compact: false,
              extraActionCount: hiddenActions.length + (files ? 1 : 0),
              windowBandReserve: barInBand ? 140 : 0,
            );
            final bar = _WorkspaceAppBar(
              bar: AppBar(
                flexibleSpace: barInBand
                    ? DesktopWindowDragArea(
                        key: const ValueKey('workspace-toolbar-window-drag'),
                        window: band,
                      )
                    : null,
                toolbarHeight: _toolbarHeight(density, compact: false),
                titleSpacing: AppDensitySpacing.appBarTitleSpacing(density),
                leading: TourAnchor(
                  TourTarget.conversations,
                  child: IconButton(
                    key: const ValueKey('workspace-pane-toggle'),
                    tooltip: hidden
                        ? l10n.chatOpenSidebar
                        : l10n.chatHideConversationsSidebar,
                    icon: Icon(hidden ? Symbols.menu : Symbols.menu_open),
                    onPressed: preferences == null
                        ? null
                        : () => preferences.setSessionPaneHidden(!hidden),
                  ),
                ),
                title: hasServer
                    ? const _ToolbarProjectTitle(compact: false)
                    : const Text('CodeWalk'),
                actions: [
                  if (hidden) ...hiddenActions,
                  if (files) const ProjectFilesSidebarToggle(),
                  WorkspaceAppBarActions(
                    compact: false,
                    pinBudget: widePinBudget,
                  ),
                ],
              ),
            );
            final body = hidden
                ? chat
                : ResizableSessionPane(
                    preferences: preferences,
                    resizable: size.isAtLeastExpanded,
                    pane: _SessionList(location, drawer: false),
                    chat: chat,
                  );
            // With the band the tabs lead the window and the toolbar follows
            // them; otherwise the toolbar leads and the tabs follow.
            return _WorkspaceEscape(
              child: band == null
                  ? Scaffold(
                      appBar: bar,
                      body: _tabsAboveWorkspace(context, tabs, location, body),
                    )
                  : Scaffold(
                      body: _tabsAboveWorkspace(
                        context,
                        tabs,
                        location,
                        body,
                        band: band,
                        header: bar,
                        headerInBand: barInBand,
                      ),
                    ),
            );
          },
        ),
      ),
    );
    final observed = WorkspaceWarningObserver(child: workspace);
    if (tabs == null) return observed;
    return SessionTabsWatcher(
      tabs: tabs,
      catalog: context.read<SessionsController?>(),
      home: home,
      child: observed,
    );
  }

  /// On a wide window the tab strip spans the pane and the chat, as in v1; the
  /// session pages then leave their strip to this one.
  Widget _tabsAboveWorkspace(
    BuildContext context,
    SessionTabsController? tabs,
    String location,
    Widget workspace, {
    DesktopWindowController? band,
    PreferredSizeWidget? header,
    bool headerInBand = false,
  }) {
    if (tabs == null) {
      if (band == null) return workspace;
      return Column(
        children: [
          DesktopWindowBand(window: band, header: headerInBand ? header : null),
          if (header != null && !headerInBand)
            SizedBox(height: header.preferredSize.height, child: header),
          Expanded(child: workspace),
        ],
      );
    }
    final catalog = context.watch<SessionsController?>();
    return SessionTabsAboveWorkspace(
      child: SessionTabsFrame(
        tabs: tabs,
        current: sessionRefOfLocation(location),
        project: catalog?.selectedProject?.project,
        band: band == null
            ? null
            : (strip, header) =>
                  DesktopWindowBand(window: band, strip: strip, header: header),
        header: header,
        headerInBand: headerInBand,
        child: workspace,
      ),
    );
  }

  /// The window band above a page that does not hold the tabs.
  static Widget _banded(DesktopWindowController? band, Widget page) =>
      DesktopWindowBand.over(band, page);

  /// Opens the local draft without sending a session command.
  Widget _homeTabs(
    BuildContext context,
    SessionTabsController? tabs,
    bool home,
  ) {
    final catalog = context.watch<SessionsController?>();
    // A session's page holds the card itself, under its own tabs.
    if (!home) return child;
    final chat = AgentRulesHost(child: child);
    if (tabs == null || catalog?.selectedProfile == null) return chat;
    return SessionTabsFrame(
      tabs: tabs,
      current: null,
      project: catalog?.selectedProject?.project,
      child: chat,
    );
  }

  /// With the pane hidden, its project and the settings stay one tap away.
  List<Widget> _hiddenPaneActions(
    BuildContext context,
    AppPreferencesController? preferences,
  ) {
    final l10n = context.v2L10n;
    final catalog = context.read<SessionsController?>();
    final contexts = context.read<ProjectContextsController?>();
    final pins = preferences?.appBarPins ?? const [];
    return [
      if (catalog != null && contexts != null && contexts.available)
        IconButton(
          key: const ValueKey('workspace-project-context'),
          tooltip: l10n.chatProjectContext,
          icon: const Icon(Symbols.folder_open),
          onPressed: () => unawaited(
            pickWorkspaceProject(context, catalog: catalog, contexts: contexts),
          ),
        ),
      if (!pins.contains(WorkspacePinnedAction.settings))
        IconButton(
          key: const ValueKey('workspace-settings'),
          tooltip: l10n.settingsTitle,
          icon: const Icon(Symbols.settings),
          onPressed: () => context.push('/settings'),
        ),
    ];
  }

  /// Focuses the shown session's composer, else the New Chat draft's.
  static void _focusComposer(BuildContext context) {
    if (context.read<WorkspaceActions?>()?.focusComposer() ?? false) return;
    context.read<WorkspaceDraftController?>()?.focusComposer();
  }

  /// Opens the shown session's project files with Quick Open focused (#289).
  static void _quickOpen(BuildContext context) {
    final live = context.read<WorkspaceChromeController?>()?.activeLive;
    final files = live?.projectFiles;
    if (live == null || files == null) return;
    unawaited(
      showProjectFiles(
        context,
        files,
        owner: live,
        current: () => live.projectFiles,
        writer: live.keptProjectFileWriter,
        currentWriter: () => live.keptProjectFileWriter,
        preferences: context.read<AppPreferencesController?>(),
        profile: live.profile,
        mentionFile: () => live.draft.mentionFile,
        onAddToChat: (snippet) =>
            insertProjectFileSnippetIntoDraft(live.draft, snippet),
        search: true,
      ),
    );
  }

  /// Reads the list and wakes the live views again, keeping what is open.
  static void _refresh(BuildContext context) {
    final catalog = context.read<SessionsController?>();
    if (catalog == null || catalog.loading) return;
    context.read<SessionLiveDirectory?>()?.wake();
    unawaited(catalog.refresh());
  }

  static bool get _desktop =>
      !kIsWeb &&
      const {
        TargetPlatform.linux,
        TargetPlatform.macOS,
        TargetPlatform.windows,
      }.contains(defaultTargetPlatform);

  /// How a shortcut asks the platform to exit; tests stand in for it.
  @visibleForTesting
  static Future<void> Function(AppExitType type) exitApp = (type) =>
      ServicesBinding.instance.exitApplication(type);

  /// The window's ordinary close: the app quits once nothing objects.
  static Future<void> closeApp() => exitApp(AppExitType.cancelable);

  /// mod+W without a tab to close: the window's close, which follows the
  /// close choice on a desktop window that holds its close request.
  static void _closeWindow(BuildContext context) {
    final window = context.read<DesktopWindowController?>();
    unawaited(
      window != null
          ? window.requestClose()
          : _desktop
          ? closeApp()
          : SystemNavigator.pop(),
    );
  }

  /// mod+Q on a desktop: the app quits. A required exit would skip writing
  /// the drafts (#743), and nothing refuses a cancelable one.
  static void _quit() => unawaited(closeApp());

  void _create(BuildContext context) {
    final controller = context.read<SessionsController?>();
    if (controller == null || !canCreate(controller)) return;
    openWorkspaceDraft(context);
  }

  /// Whether the workspace can open a local draft for the selected server.
  static bool canCreate(SessionsController controller) =>
      canOpenWorkspaceDraft(controller);
}

/// The bar shares the workspace Escape policy, including an open drawer.
/// The v1 toolbar height for a density tier (chat_page_chrome.dart `_toolbarHeightForDensity`).
double _toolbarHeight(AppDensity density, {required bool compact}) {
  final base = compact ? 46.0 : 44.0;
  return switch (density) {
    AppDensity.extraDense => base - 4,
    AppDensity.dense => base - 2,
    AppDensity.normal => base,
    AppDensity.spacious => base + 4,
    AppDensity.extraSpacious => base + 8,
  };
}

/// The toolbar title is the active project; tapping it opens the project
/// picker (v1 `_buildProjectSelectorTitle`, chat_page_selector_flow.dart).
/// Without session tabs, a shown session takes the title instead: its
/// project's icon leads it and opens the picker (#535).
class _ToolbarProjectTitle extends StatelessWidget {
  const _ToolbarProjectTitle({required this.compact});

  final bool compact;

  @override
  Widget build(BuildContext context) {
    final catalog = context.watch<SessionsController?>();
    final contexts = context.watch<ProjectContextsController?>();
    final active = contexts?.active;
    if (catalog == null || contexts == null) return const Text('CodeWalk');
    final theme = Theme.of(context);
    final tabs = context.watch<AppPreferencesController?>()?.showSessionTabs;
    if (tabs == false) {
      final session = context
          .watch<WorkspaceChromeController?>()
          ?.currentSession;
      final title = session == null
          ? null
          : _sessionTitle(
              session,
              catalog,
              context.watch<SessionTabsController?>(),
            );
      if (title != null) {
        return _sessionTitleRow(
          context,
          catalog,
          contexts,
          active,
          session!,
          title,
        );
      }
    }
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: Tooltip(
        message: context.v2L10n.chatChooseDirectory,
        child: InkWell(
          key: const ValueKey('workspace-project-title'),
          borderRadius: BorderRadius.circular(10),
          onTap: () => unawaited(
            pickWorkspaceProject(context, catalog: catalog, contexts: contexts),
          ),
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: compact ? 2 : 4,
              vertical: 2,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: compact ? 100 : 300),
                    child: Text(
                      active == null
                          ? context.v2L10n.chatChooseDirectory
                          : serverPathTitle(active),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelLarge?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 1),
                const Icon(Symbols.arrow_drop_down, size: 16),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// The shown session's title: its open view (the live stream's latest,
  /// then its summary), else the list's or an open project's row, else its
  /// tab, never a guess; an empty one gives way to the next. A session of
  /// another server than the one selected, or whose title is unknown, keeps
  /// the project title.
  static String? _sessionTitle(
    SessionRef session,
    SessionsController catalog,
    SessionTabsController? tabs,
  ) {
    if (session.host.value != catalog.selectedProfile?.id) return null;
    String? named(String? title) =>
        title == null || title.trim().isEmpty ? null : title;
    final view = tabs?.warmViews
        .where((view) => !view.disposed && view.session == session)
        .firstOrNull;
    return named(view?.state?.info?.title) ??
        named(view?.summary.info.title) ??
        named(catalog.findSession(session)?.info.title) ??
        named(
          tabs
              ?.projection(session.host)
              .ordered
              .where((tab) => tab.ref == session)
              .firstOrNull
              ?.title,
        );
  }

  Widget _sessionTitleRow(
    BuildContext context,
    SessionsController catalog,
    ProjectContextsController contexts,
    String? active,
    SessionRef session,
    String title,
  ) {
    final theme = Theme.of(context);
    final row = catalog.findSession(session);
    final titleText = Text(
      title,
      key: const ValueKey('workspace-session-title'),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
    );
    // A toolbar crowded with actions can leave the title almost no room:
    // the row then gives way instead of overflowing (#535).
    return LayoutBuilder(
      builder: (context, box) => box.maxWidth < 48
          ? const SizedBox.shrink()
          : Row(
              children: [
                IconButton(
                  key: const ValueKey('workspace-project-icon'),
                  tooltip: active == null
                      ? context.v2L10n.chatChooseDirectory
                      : '${serverPathTitle(active)} · '
                            '${context.v2L10n.chatChooseDirectory}',
                  visualDensity: VisualDensity.compact,
                  onPressed: () => unawaited(
                    pickWorkspaceProject(
                      context,
                      catalog: catalog,
                      contexts: contexts,
                    ),
                  ),
                  icon: ProjectIconView(
                    source: active == null
                        ? null
                        : catalog.projects.iconAt(active),
                    size: 20,
                  ),
                ),
                Flexible(
                  child: row == null
                      ? titleText
                      : SessionRowMenu(
                          catalog: catalog,
                          contexts: contexts,
                          row: row,
                          commands: catalog.lists(row.info.ref),
                          containerKey: const ValueKey(
                            'workspace-session-title-actions',
                          ),
                          focusable: true,
                          child: titleText,
                        ),
                ),
                if (box.maxWidth >= 96)
                  SessionMutedIcon(
                    session: session,
                    size: 16,
                    padding: const EdgeInsetsDirectional.only(start: 4),
                  ),
              ],
            ),
    );
  }
}

class _WorkspaceAppBar extends StatelessWidget implements PreferredSizeWidget {
  const _WorkspaceAppBar({required this.bar});

  final AppBar bar;

  @override
  Size get preferredSize => bar.preferredSize;

  @override
  Widget build(BuildContext context) =>
      _WorkspaceEscape(keepFocus: false, child: bar);
}

/// The session list, which tells the projects while it is on screen (#670).
/// Its own mounting says it: a drawer reports no close when the window widens
/// with it open.
class _SessionList extends StatefulWidget {
  const _SessionList(this.location, {required this.drawer});

  final String location;
  final bool drawer;

  @override
  State<_SessionList> createState() => _SessionListState();
}

class _SessionListState extends State<_SessionList> {
  late final ProjectContextsController? _contexts;

  @override
  void initState() {
    super.initState();
    _contexts = context.read<ProjectContextsController?>()
      ?..listShown(shown: true, drawer: widget.drawer);
  }

  @override
  void dispose() {
    _contexts?.listShown(shown: false, drawer: widget.drawer);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      SessionsPage(onScreen: sessionRefOfLocation(widget.location));
}

/// A single Escape in the workspace: it closes the list drawer when it is
/// open, else it focuses the composer. Overlays, dialogs and a focused
/// composer keep their own Escape; a field inside that lets the focus go
/// leaves it in this scope, so Escape still arrives.
class _WorkspaceEscape extends StatelessWidget {
  const _WorkspaceEscape({required this.child, this.keepFocus = true});

  final Widget child;
  final bool keepFocus;

  @override
  Widget build(BuildContext context) => KeyboardActionScope(
    handlers: {
      ShortcutAction.escape: () {
        // Opening a drawer focuses its own scope, outside our child handler.
        // The shared scope sits above Scaffold, so use that focused context.
        final focused = FocusManager.instance.primaryFocus?.context;
        final shell =
            Scaffold.maybeOf(context) ??
            (focused == null ? null : Scaffold.maybeOf(focused));
        if (shell != null && shell.isDrawerOpen) {
          shell.closeDrawer();
        } else {
          AppShell._focusComposer(context);
        }
      },
    },
    // Fields in the body keep a fallback when they unfocus. The app bar's
    // controls keep their own focus and must let Tab leave the bar.
    child: keepFocus ? FocusScope(child: child) : child,
  );
}

/// The system back at the root of the workspace, as in the legacy client: it
/// opens the list drawer while it is closed, and once it is open it sends
/// the app to the background. Without a drawer it goes straight there.
class _WorkspaceBack extends StatelessWidget {
  const _WorkspaceBack({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    onPopInvokedWithResult: (didPop, _) {
      if (didPop) return;
      if (context.read<WorkspaceActions?>()?.handleTerminalBack() == true) {
        return;
      }
      final shell = Scaffold.maybeOf(context);
      final drawerOpen = shell?.isDrawerOpen ?? false;
      // A sub-conversation goes back to its immediate parent first.
      final parent = drawerOpen ? null : _shownParent(context);
      if (parent != null) {
        context.go(sessionTabLocation(parent));
      } else if (shell != null && shell.hasDrawer && !drawerOpen) {
        shell.openDrawer();
      } else {
        unawaited(SystemNavigator.pop());
      }
    },
    child: child,
  );

  /// The parent of the session the route shows, when its view knows one.
  static SessionRef? _shownParent(BuildContext context) {
    final router = GoRouter.of(context);
    final config = router.routerDelegate.currentConfiguration;
    final path = config.isNotEmpty
        ? router.state.uri
        : config.isError
        ? config.uri
        : router.routeInformationProvider.value.uri;
    final segments = path.pathSegments;
    if (segments.length != 3 || segments.first != 's') return null;
    final views = context.read<SessionTabsController?>()?.warmViews ?? [];
    for (final view in views) {
      final shown = view.session;
      if (shown.host.value == segments[1] && shown.nativeId == segments[2]) {
        return view.summary.info.lineage.parent;
      }
    }
    return null;
  }
}

/// The chat of the workspace when no session is open: the way to start one,
/// or what keeps it from starting and the way out.
///
/// It asks the workspace for its server when it first shows, so a saved
/// server opens without being chosen.
class WorkspaceHome extends StatefulWidget {
  const WorkspaceHome({super.key});

  @override
  State<WorkspaceHome> createState() => _WorkspaceHomeState();
}

class _WorkspaceHomeState extends State<WorkspaceHome> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) context.read<WorkspaceController?>()?.restoreServer();
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.v2L10n;
    final catalog = context.watch<SessionsController?>();
    final health = context.watch<EndpointHealthController?>();
    final drafts = context.watch<WorkspaceDraftController?>();
    if (drafts != null && drafts.isDraftActive) {
      return TourHost(
        ready: !drafts.loading,
        child: WorkspaceDraftPage(controller: drafts),
      );
    }
    if (catalog == null) {
      return _HomeState(
        icon: Symbols.chat_bubble_outline,
        title: l10n.sessionsUnavailable,
      );
    }
    final hosts = catalog.hosts;
    void openServers() => context.push('/hosts');
    // Nor is a list with parts unread one without servers.
    if (hosts.storageError ||
        (hosts.loaded &&
            !hosts.loading &&
            !hosts.complete &&
            hosts.profiles.isEmpty)) {
      return _HomeState(
        icon: Symbols.error_outline,
        title: l10n.hostsProfileStorageError,
        actions: [
          FilledButton(
            key: const ValueKey('workspace-open-servers'),
            onPressed: openServers,
            child: Text(l10n.liveErrorOpenServers),
          ),
        ],
      );
    }
    if (hosts.loading || !hosts.loaded) return const _HomeLoading();
    // No server, no chat: the home says so and leads to the setup.
    final setup = context.watch<SetupAssistantController?>();
    if (hosts.profiles.isEmpty) {
      // A new installation starts with the assistant, once in each run.
      if (setup != null &&
          setup.offers &&
          hosts.complete &&
          (ModalRoute.isCurrentOf(context) ?? true) &&
          !routeCovered(context)) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || !setup.offers) return;
          // Covered meanwhile: the empty workspace waits under it.
          if (routeCovered(context)) return setState(() {});
          setup.offered();
          unawaited(context.push('/setup'));
        });
        return const _HomeLoading();
      }
      return _HomeState(
        icon: Symbols.dns,
        title: l10n.chatNoServerYet,
        body: l10n.chatAddServerToStart,
        actions: [
          FilledButton.icon(
            key: const ValueKey('workspace-set-up-server'),
            onPressed: () => context.push('/setup'),
            icon: const Icon(Symbols.add),
            label: Text(l10n.chatSetUpServer),
          ),
        ],
      );
    }
    if (setup != null && setup.pending && hosts.complete) {
      // A server is there: nothing is left to assist with.
      WidgetsBinding.instance.addPostFrameCallback((_) => setup.done());
    }
    final profile = catalog.selectedProfile;
    if (profile == null) return const _HomeLoading();
    if (health?.view(profile).status == EndpointHealthStatus.offline) {
      return _HomeState(
        icon: Symbols.cloud_off,
        title: profile.label,
        actions: [
          if (AppShell.canCreate(catalog))
            FilledButton.icon(
              key: const ValueKey('workspace-new-chat'),
              onPressed: () => openWorkspaceDraft(context),
              icon: const Icon(Symbols.add),
              label: Text(l10n.chatNewChat),
            ),
          EndpointHealthRecovery(profile: profile, health: health!),
        ],
      );
    }
    // A saved server that does not answer limits the chat, and the home
    // keeps the ways out of it.
    if (catalog.failure case final failure?) {
      return _HomeState(
        icon: Symbols.cloud_off,
        title: profile.label,
        body: sessionCatalogFailureText(l10n, failure),
        actions: [
          if (AppShell.canCreate(catalog))
            FilledButton.icon(
              key: const ValueKey('workspace-new-chat'),
              onPressed: () => openWorkspaceDraft(context),
              icon: const Icon(Symbols.add),
              label: Text(l10n.chatNewChat),
            ),
          FilledButton(
            key: const ValueKey('workspace-retry'),
            onPressed: catalog.loading ? null : catalog.refresh,
            child: Text(l10n.chatRetry),
          ),
          OutlinedButton(
            key: const ValueKey('workspace-open-servers'),
            onPressed: openServers,
            child: Text(l10n.liveErrorOpenServers),
          ),
        ],
      );
    }
    final create = AppShell.canCreate(catalog);
    return _HomeState(
      icon: Symbols.chat_bubble_outline,
      title: l10n.chatSelectOrCreate,
      actions: [
        FilledButton.icon(
          key: const ValueKey('workspace-new-chat'),
          onPressed: create ? () => openWorkspaceDraft(context) : null,
          icon: const Icon(Symbols.add),
          label: Text(l10n.chatNewChat),
        ),
      ],
    );
  }
}

/// The home while the saved servers load or one is being chosen: a short
/// local wait that shows nothing rather than a flicker.
class _HomeLoading extends StatelessWidget {
  const _HomeLoading();

  @override
  Widget build(BuildContext context) =>
      const SizedBox.expand(key: ValueKey('workspace-loading'));
}

class _HomeState extends StatelessWidget {
  const _HomeState({
    required this.icon,
    required this.title,
    this.body,
    this.actions = const [],
  });

  final IconData icon;
  final String title;
  final String? body;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      key: const ValueKey('workspace-empty'),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 64, color: theme.colorScheme.primary),
            const SizedBox(height: 16),
            Text(
              title,
              style: theme.textTheme.titleMedium,
              textAlign: TextAlign.center,
            ),
            if (body case final body?) ...[
              const SizedBox(height: 8),
              Text(
                body,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                textAlign: TextAlign.center,
              ),
            ],
            if (actions.isNotEmpty) ...[
              const SizedBox(height: 16),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: actions,
              ),
            ],
          ],
        ),
      ),
    );
  }
}
