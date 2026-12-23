import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:provider/provider.dart';

import '../../shared/l10n/l10n_context.dart';
import '../../shared/manage/server_manage.dart';
import '../hosts/hosts_controller.dart';
import '../sessions/project_context_list.dart';
import '../sessions/session_tab_strip.dart' show sessionTabLocation;
import 'automations_page.dart';
import 'manage_screen.dart';
import 'saved_approvals_page.dart';

/// What [profile]'s server lets the user manage, as entries of the menu of a
/// project given by its directory. There is none until its version is known.
List<ProjectRowAction> Function(String directory) manageProjectActions(
  BuildContext context,
  EndpointProfile? profile,
) {
  final manage = context.read<ServerManage?>();
  final version = profile == null
      ? null
      : context.select<HostsController?, String?>(
          (hosts) => hosts?.assessments[profile.id]?.version,
        );
  if (profile == null || manage == null || version == null) {
    return (_) => const [];
  }
  final capabilities = manage.capabilities(profile, version: version);
  bool offers(String name) => capabilities[name]?.isAvailable ?? false;
  final l10n = context.v2L10n;
  final hosts = context.read<HostsController>();
  void open(Widget page) {
    if (context.mounted) showManageScreen(context, builder: (_) => page);
  }

  return (directory) => [
    if (offers(ManageCapabilities.automations))
      (
        key: 'automations',
        icon: Symbols.schedule,
        label: l10n.manageAutomationsTitle,
        onTap: () => open(
          AutomationsPage(
            hosts: hosts,
            manage: manage,
            profile: profile,
            version: version,
            directory: directory,
            onOpenConversation: (conversation) {
              if (!context.mounted) return;
              Scaffold.maybeOf(context)?.closeDrawer();
              context.go(sessionTabLocation(conversation));
            },
          ),
        ),
      ),
    if (offers(ManageCapabilities.savedApprovals))
      (
        key: 'approvals',
        icon: Symbols.verified_user,
        label: l10n.manageApprovalsTitle,
        onTap: () => open(
          SavedApprovalsPage(
            hosts: hosts,
            manage: manage,
            profile: profile,
            version: version,
            directory: directory,
          ),
        ),
      ),
  ];
}
