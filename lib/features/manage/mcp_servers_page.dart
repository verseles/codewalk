import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../shared/l10n/generated/v2_localizations.dart';
import '../../shared/l10n/l10n_context.dart';
import '../../shared/manage/server_manage.dart';
import '../../shared/rendering/markdown_link_opener.dart';
import '../../shared/sessions/session_catalog_changes.dart';
import '../../shared/widgets/app_indeterminate_progress.dart';
import '../hosts/hosts_controller.dart';
import 'manage_list_controller.dart';
import 'manage_screen.dart';
import 'mcp_sign_in_controller.dart';
import 'mcp_sign_in_dialog.dart';

/// The MCP servers of a project: their state, and signing in and out (#698).
class McpServersPage extends StatefulWidget {
  const McpServersPage({
    super.key,
    required this.hosts,
    required this.manage,
    required this.profile,
    required this.version,
    required this.directory,
    this.events,
    this.launcher,
  });

  final HostsController hosts;
  final ServerManage manage;
  final EndpointProfile profile;
  final String version;
  final String directory;

  /// The event stream the app has open for the server, which tells when an
  /// MCP server changed.
  final SessionCatalogChangesFactory? events;
  final MarkdownExternalUrlLauncher? launcher;

  @override
  State<McpServersPage> createState() => _McpServersPageState();
}

class _McpServersPageState extends State<McpServersPage> {
  late final _controller = ManageListController<McpServer>(
    hosts: widget.hosts,
    profile: widget.profile,
    manage: widget.manage,
    version: widget.version,
    read: (source) => source.mcpServers!.read(widget.directory),
    idOf: (server) => server.name,
    nameOf: _name,
    moving: (server) => server.status.known == McpServerStatus.starting,
    events: widget.events,
  )..addListener(_sourceChanged);

  /// The sign-in on its way, and the connection it uses.
  McpSignInController? _signIn;
  ServerManageSource? _signInSource;

  late final _kept =
      widget.manage
          .capabilities(
            widget.profile,
            version: widget.version,
          )[ManageCapabilities.mcpKept]
          ?.isAvailable ??
      false;

  static String _name(McpServer server) =>
      manageName(server.title ?? server.name);

  void _sourceChanged() {
    if (_signIn != null && !identical(_controller.source, _signInSource)) {
      _signIn!.lose();
    }
  }

  @override
  void dispose() {
    // It cancels what is on its way before the connection closes.
    _signIn?.dispose();
    _controller.dispose();
    super.dispose();
  }

  Future<void> _connect(McpServer server, {required bool connected}) =>
      _controller.act(
        server,
        (source) => source.mcpServers!.setConnected(
          server,
          directory: widget.directory,
          connected: connected,
        ),
        settled: (now) => switch (now?.status.known) {
          McpServerStatus.connected || McpServerStatus.starting => connected,
          McpServerStatus.disabled => !connected,
          _ => false,
        },
      );

  Future<void> _signOut(McpServer server) async {
    final l10n = context.v2L10n;
    final shared = {
      for (final account in server.accounts)
        for (final name in account.sharedWith) manageName(name),
    };
    final confirmed = await confirmManage(
      context,
      title: l10n.manageMcpSignOutTitle(_name(server)),
      action: l10n.manageMcpSignOut,
      body: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(l10n.manageMcpSignOutBody),
          if (shared.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(l10n.manageMcpSharedWith(shared.join(', '))),
          ],
          if (server.signIn != McpSignInSupport.browser) ...[
            const SizedBox(height: 8),
            Text(l10n.manageMcpBackElsewhere),
          ],
        ],
      ),
    );
    if (!confirmed || !mounted) return;
    final ids = {for (final account in server.accounts) account.id};
    await _controller.act(
      server,
      (source) => source.mcpServers!.signOut(server),
      settled: (now) =>
          now != null &&
          !now.accounts.any((account) => ids.contains(account.id)),
    );
    if (mounted) _controller.follow();
  }

  Future<void> _begin(McpServer server) async {
    final source = _controller.source;
    if (_signIn != null || source == null) return;
    final signIn = McpSignInController(
      port: source.mcpServers!,
      server: server,
      directory: widget.directory,
      signedIn: () async {
        await _controller.reload();
        if (!mounted || !_controller.current) return null;
        final now = _controller.rows!
            .where((row) => row.name == server.name)
            .firstOrNull;
        return now != null && now.status.known != McpServerStatus.needsSignIn;
      },
    );
    _signIn = signIn;
    _signInSource = source;
    await showManageDialog<void>(
      context,
      // An outside tap would end a sign-in under way in the browser.
      barrierDismissible: false,
      builder: (_) => McpSignInDialog(
        controller: signIn,
        name: _name(server),
        launcher: widget.launcher,
      ),
    );
    signIn.dispose();
    _signIn = null;
    _signInSource = null;
    if (!mounted) return;
    _controller.follow();
    await _controller.reload();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.v2L10n;
    return ManageScreen<McpServer>(
      controller: _controller,
      title: l10n.manageMcpTitle,
      directory: widget.directory,
      note: _kept ? l10n.manageMcpKeptNote : l10n.manageMcpNote,
      empty: l10n.manageMcpEmpty,
      rows: (context, servers) => [
        for (final server in servers) _row(context, l10n, server),
      ],
    );
  }

  Widget _row(BuildContext context, V2Localizations l10n, McpServer server) {
    final theme = Theme.of(context);
    final can = _controller.canAct(server);
    final busy = _controller.isBusy(server);
    final name = _name(server);
    final status = server.status.known;
    Widget action(
      String key,
      String label,
      VoidCallback run, {
      bool destructive = false,
    }) => ManageAction(
      key: ValueKey('manage-mcp-$key-${server.name}'),
      label: label,
      name: name,
      destructive: destructive,
      onPressed: can ? run : null,
    );
    return Padding(
      key: ValueKey('manage-mcp-${server.name}'),
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(name, style: theme.textTheme.titleSmall),
          // The title is the server's word; the name is the configuration's.
          if (server.title != null && server.title != server.name)
            Text(
              manageName(server.name),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          Text(switch (status) {
            McpServerStatus.connected => l10n.manageMcpConnected,
            McpServerStatus.starting => l10n.manageMcpStarting,
            McpServerStatus.disabled => l10n.manageMcpOff,
            McpServerStatus.failed => l10n.manageMcpFailed,
            McpServerStatus.needsSignIn => l10n.manageMcpNeedsSignIn,
            null => manageName(server.status.value),
          }, style: theme.textTheme.bodyMedium),
          if (server.problem case final problem?)
            Text(
              manageProse(problem),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          if (status == McpServerStatus.needsSignIn &&
              server.signIn != McpSignInSupport.browser)
            Text(
              l10n.manageMcpElsewhere,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (status == McpServerStatus.needsSignIn &&
                  server.signIn == McpSignInSupport.browser)
                action('sign-in', l10n.manageMcpSignIn, () => _begin(server)),
              if (status == McpServerStatus.disabled ||
                  status == McpServerStatus.failed)
                action(
                  'connect',
                  l10n.manageMcpConnect,
                  () => _connect(server, connected: true),
                ),
              if (status == McpServerStatus.connected ||
                  status == McpServerStatus.starting)
                action(
                  'disconnect',
                  l10n.manageMcpDisconnect,
                  () => _connect(server, connected: false),
                ),
              if (server.accounts.isNotEmpty)
                action(
                  'sign-out',
                  l10n.manageMcpSignOut,
                  () => _signOut(server),
                  destructive: true,
                ),
            ],
          ),
          if (busy)
            const Align(
              alignment: AlignmentDirectional.centerStart,
              child: AppIndeterminateRing(size: 16),
            ),
        ],
      ),
    );
  }
}
