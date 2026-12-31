// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../features/hosts/add_server_panel.dart';
import '../features/hosts/hosts_filter_target.dart';
import '../features/hosts/hosts_page.dart';
import '../features/pairing/pairing_page.dart';
import '../features/sessions/session_route_page.dart';
import '../features/settings/settings_shell_page.dart';
import '../features/setup/setup_page.dart';
import '../shared/l10n/l10n_context.dart';
import 'app_navigation_controller.dart';
import 'app_shell.dart';
import 'desktop_window_band.dart';
import 'desktop_window_controller.dart';

GoRouter createAppRouter({
  required AppNavigationController navigation,
  required String initialLocation,
  GlobalKey<NavigatorState>? navigatorKey,
}) {
  return GoRouter(
    navigatorKey: navigatorKey,
    initialLocation: initialLocation,
    overridePlatformDefaultLocation: true,
    debugLogDiagnostics: false,
    redirect: (context, state) {
      final uri = state.uri;
      if (uri.toString() == '/unsupported') return null;
      // Preserve an already captured pairing link when its sanitized route mounts.
      if (uri.toString() == '/pair' &&
          navigation.pendingIntent is PairingNavigationIntent) {
        return null;
      }
      final route = navigation.prepareLink(uri);
      return route == uri.toString() ? null : route;
    },
    // Outside the shell, so it brings the window band itself.
    errorBuilder: (context, state) => DesktopWindowBand.over(
      context.watch<DesktopWindowController?>(),
      Scaffold(body: Center(child: Text(context.v2L10n.unsupportedLink))),
    ),
    routes: [
      ShellRoute(
        builder: (context, state, child) =>
            AppShell(location: state.uri.path, child: child),
        routes: [
          GoRoute(path: '/', builder: _sessions),
          GoRoute(path: '/sessions', builder: _sessions),
          GoRoute(
            path: '/hosts',
            pageBuilder: (context, state) => _noTransition(
              state,
              HostsPage(
                revealFilter: state.extra == hostsSelectionFilterTarget,
              ),
            ),
          ),
          GoRoute(
            path: '/settings',
            pageBuilder: (context, state) => _noTransition(
              state,
              SettingsShellPage(
                initial: SettingsSection.values
                    .asNameMap()[state.uri.queryParameters['section']],
                initialTab: state.uri.queryParameters['tab'],
              ),
            ),
          ),
          GoRoute(
            path: '/pair',
            pageBuilder: (context, state) => PairingRoutePage(
              key: state.pageKey,
              byLink: state.extra == addServerByLink,
            ),
          ),
          GoRoute(
            path: '/setup',
            pageBuilder: (context, state) => _noTransition(
              state,
              SetupPage(forServers: state.extra == setupForServers),
            ),
          ),
          GoRoute(
            path: '/s/:host/:session',
            builder: (context, state) => SessionRoutePage(
              host: state.pathParameters['host']!,
              session: state.pathParameters['session']!,
            ),
          ),
          GoRoute(
            path: '/unsupported',
            builder: (context, state) =>
                _Placeholder(title: context.v2L10n.unsupportedLink),
          ),
        ],
      ),
    ],
  );
}

Page<void> _noTransition(GoRouterState state, Widget child) =>
    NoTransitionPage<void>(
      key: state.pageKey,
      name: state.name ?? state.path,
      arguments: <String, String>{
        ...state.pathParameters,
        ...state.uri.queryParameters,
      },
      restorationId: state.pageKey.value,
      child: child,
    );

Widget _sessions(BuildContext context, GoRouterState state) =>
    const WorkspaceHome();

class _Placeholder extends StatelessWidget {
  const _Placeholder({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(title, style: Theme.of(context).textTheme.headlineSmall),
        ],
      ),
    ),
  );
}
