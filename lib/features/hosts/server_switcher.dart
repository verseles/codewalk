import 'dart:math';

import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:provider/provider.dart';

import '../../app/workspace_controller.dart';
import '../../shared/l10n/generated/v2_localizations.dart';
import '../../shared/l10n/l10n_context.dart';
import '../../shared/theme/app_surface_tokens.dart';
import '../../shared/widgets/app_snack_bar.dart';
import '../sessions/sessions_controller.dart';
import 'endpoint_address.dart';
import 'endpoint_health_controller.dart';
import 'endpoint_health_view.dart';
import 'endpoint_status_view.dart';
import 'hosts_controller.dart';

List<EndpointProfile> filterSavedServers(
  V2Localizations l,
  List<EndpointProfile> profiles,
  String query,
) {
  final needle = query.trim().toLowerCase();
  return profiles
      .where(
        (profile) =>
            needle.isEmpty ||
            profile.label.toLowerCase().contains(needle) ||
            endpointAddress(l, profile).toLowerCase().contains(needle) ||
            profile.id.toLowerCase().contains(needle),
      )
      .toList();
}

Future<bool> selectWorkspaceServer(
  BuildContext context,
  EndpointProfile profile,
) async {
  final catalog = context.read<SessionsController?>();
  if (catalog == null) return false;
  final workspace = context.read<WorkspaceController?>();
  final health = context.read<EndpointHealthController?>();
  final hosts = context.read<HostsController?>();
  final l = context.v2L10n;
  final messenger = ScaffoldMessenger.maybeOf(context);
  final already = catalog.selectedProfile?.id == profile.id;
  final healthStatus = health?.view(profile).status;
  final offline = healthStatus == EndpointHealthStatus.offline;
  final stoppedLocal =
      profile.isLocal && healthStatus == EndpointHealthStatus.stopped;
  var failedOpen = false;
  if (workspace == null &&
      (!already || stoppedLocal) &&
      !offline &&
      !catalog.loading &&
      profile.isLocal &&
      hosts != null) {
    final found = await hosts.prepareOpen(profile);
    if (!context.mounted) return false;
    failedOpen = found != null && !found.canUse;
    if (already && !failedOpen) {
      final stillThere = hosts.profiles.any(
        (saved) => saved.id == profile.id && saved.sameBinding(profile),
      );
      if (stillThere && catalog.selectedProfile?.id == profile.id) {
        await catalog.refresh();
        return true;
      }
      return false;
    }
  }
  final result = workspace != null
      ? await workspace.selectServer(profile.id)
      : already && !failedOpen
      ? ServerSwitchResult.unchanged
      : offline || failedOpen
      ? ServerSwitchResult.unhealthy
      : catalog.loading
      ? ServerSwitchResult.busy
      : await _select(catalog, profile);
  if (result == ServerSwitchResult.selected ||
      result == ServerSwitchResult.unchanged) {
    return true;
  }
  if (result != ServerSwitchResult.busy) {
    final assessment = hosts?.assessments[profile.id];
    final harnessName =
        hosts?.harnessDisplayNameOf(profile) ?? unknownHarnessName;
    final failedLocal =
        profile.isLocal && assessment != null && !assessment.canUse;
    final statusReason = failedLocal
        ? endpointStatusText(
            l,
            assessment.status,
            detail: assessment.detail,
            harnessName: harnessName,
            local: true,
          )
        : health == null
        ? null
        : endpointHealthReason(
            l,
            health.view(profile),
            harnessName: harnessName,
            local: profile.isLocal,
          );
    final reason = result == ServerSwitchResult.unhealthy
        ? [
            statusReason,
            if (failedLocal) assessment.message,
          ].nonNulls.join('\n')
        : l.hostsProfileStorageError;
    showAppSnackBar(messenger, reason.isEmpty ? l.hostsTransportHelp : reason);
  }
  return false;
}

Future<ServerSwitchResult> _select(
  SessionsController catalog,
  EndpointProfile profile,
) async {
  await catalog.selectProfile(profile.id);
  return catalog.selectedProfile?.id == profile.id
      ? ServerSwitchResult.selected
      : ServerSwitchResult.unavailable;
}

/// The header and its menu share the same observed endpoint status.
class ServerSwitcher extends StatelessWidget {
  const ServerSwitcher({
    super.key,
    this.controlKey = const ValueKey('sessions-profile'),
    this.compact = false,
  });
  final Key controlKey;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final catalog = context.watch<SessionsController?>();
    final health = context.watch<EndpointHealthController?>();
    final workspace = context.watch<WorkspaceController?>();
    final profile = catalog?.selectedProfile;
    final status = profile != null
        ? health?.view(profile).status ?? EndpointHealthStatus.checking
        : EndpointHealthStatus.checking;
    final tokens = Theme.of(context).surfaceTokens;
    // v1: chat_page_status_presenter.dart:644-718 (cloud, status dot, name,
    // state, arrow) on the muted control surface.
    final open =
        catalog == null ||
            catalog.hosts.loading ||
            catalog.hosts.storageError ||
            workspace?.switchingServer == true
        ? null
        : () => showDialog<void>(
            context: context,
            builder: (_) => _ServerPicker(
              catalog: catalog,
              health: health,
              workspace: workspace,
            ),
          );
    // A button for assistive technology, and a tap target at least 48 dp
    // tall; the pill keeps its own size inside it.
    return Semantics(
      button: true,
      enabled: open != null,
      child: InkWell(
        key: controlKey,
        borderRadius: tokens.controlRadius,
        onTap: open,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            // Dimmed while no server can be switched, as the disabled button was.
            // Ink paints the surface under the focus and splash effects of the
            // InkWell, so a keyboard focus stays visible at any text scale.
            child: Ink(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
              decoration: BoxDecoration(
                color: open == null
                    ? tokens.mutedControlSurface.withValues(alpha: 0.38)
                    : tokens.mutedControlSurface,
                borderRadius: tokens.controlRadius,
              ),
              child: Opacity(
                opacity: open == null ? 0.38 : 1,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Symbols.cloud,
                      size: 16,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        profile?.label ?? context.v2L10n.sessionsSelectProfile,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (profile != null) ...[
                      const SizedBox(width: 4),
                      if (compact)
                        Tooltip(
                          message: healthStatusText(context.v2L10n, status),
                          child: Semantics(
                            label: healthStatusText(context.v2L10n, status),
                            child: Icon(
                              Symbols.circle,
                              size: 8,
                              color: healthStatusColor(context, status),
                            ),
                          ),
                        )
                      else
                        Flexible(
                          child: EndpointHealthIndicator(
                            view:
                                health?.view(profile) ??
                                const EndpointHealthView(),
                          ),
                        ),
                    ],
                    const Icon(Symbols.arrow_drop_down, size: 18),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ServerPicker extends StatefulWidget {
  const _ServerPicker({
    required this.catalog,
    required this.health,
    required this.workspace,
  });
  final SessionsController catalog;
  final EndpointHealthController? health;
  final WorkspaceController? workspace;
  @override
  State<_ServerPicker> createState() => _ServerPickerState();
}

class _ServerPickerState extends State<_ServerPicker> {
  final _search = TextEditingController();
  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      widget.catalog,
      widget.health,
      widget.workspace,
      _search,
    ]),
    builder: (context, _) {
      final l = context.v2L10n;
      final profiles = filterSavedServers(
        l,
        widget.catalog.hosts.profiles,
        _search.text,
      );
      final media = MediaQuery.of(context);
      return Dialog(
        child: SizedBox(
          width: 440,
          height: min(
            520,
            max(120, media.size.height - media.viewInsets.bottom - 80),
          ),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  key: const ValueKey('server-switcher-search'),
                  controller: _search,
                  decoration: InputDecoration(
                    labelText: l.serversSearchActiveHint,
                    prefixIcon: const Icon(Symbols.search),
                  ),
                ),
                Expanded(
                  child: profiles.isEmpty
                      ? Center(child: Text(l.settingsNavigationNoResults))
                      : ListView(
                          children: [
                            for (final profile in profiles)
                              ListTile(
                                key: ValueKey('server-switch-${profile.id}'),
                                selected:
                                    widget.catalog.selectedProfile?.id ==
                                    profile.id,
                                enabled:
                                    widget.workspace?.switchingServer != true,
                                title: Wrap(
                                  spacing: 6,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    Text(profile.label),
                                    EndpointHealthIndicator(
                                      view:
                                          widget.health?.view(profile) ??
                                          const EndpointHealthView(),
                                    ),
                                  ],
                                ),
                                subtitle: Text(
                                  endpointAddress(l, profile),
                                  textDirection: profile.isLocal
                                      ? null
                                      : TextDirection.ltr,
                                ),
                                onTap: () async {
                                  if (await selectWorkspaceServer(
                                        context,
                                        profile,
                                      ) &&
                                      context.mounted) {
                                    Navigator.of(context).pop();
                                  }
                                },
                              ),
                          ],
                        ),
                ),
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: Text(l.commonCancel),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}
