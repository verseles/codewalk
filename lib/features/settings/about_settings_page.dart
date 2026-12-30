import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../shared/agent/agent_instructions.dart';
import '../../shared/l10n/l10n_context.dart';
import '../../shared/releases/apk_update.dart';
import '../../shared/releases/desktop_update.dart';
import '../../shared/widgets/app_snack_bar.dart';
import '../agent_rules/agent_rules_controller.dart';
import '../sessions/sessions_controller.dart';
import '../sessions/workspace_draft_page.dart';
import 'apk_update_controller.dart';
import 'desktop_update_controller.dart';
import 'release_news_card.dart';
import 'update_check_controller.dart';
import 'updates_settings_page.dart';

Future<bool> _openExternally(Uri uri) =>
    launchUrl(uri, mode: LaunchMode.externalApplication);

/// Where to get help: the project on GitHub and its Telegram group.
class AboutSettingsPage extends StatelessWidget {
  const AboutSettingsPage({
    super.key,
    this.open = _openExternally,
    this.onHistory,
  });

  static final githubUri = Uri.parse('https://github.com/verseles/codewalk');
  static final telegramUri = Uri.parse('https://t.me/codewalkapp');

  final Future<bool> Function(Uri) open;
  final VoidCallback? onHistory;

  Future<void> _launch(BuildContext context, Uri uri) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final failed = context.v2L10n.chatMessageUnableToOpenLink;
    var opened = false;
    try {
      opened = await open(uri);
    } on Object {
      opened = false;
    }
    if (!opened) showAppSnackBar(messenger, failed);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.v2L10n;
    final checks = context.watch<UpdateCheckController?>();
    final install = context.watch<ApkUpdateController?>();
    final linux = context.watch<DesktopUpdateController?>();
    final busy =
        (linux?.busy ?? false) ||
        linux?.status == DesktopUpdateStatus.ready ||
        (install != null &&
            install.status != ApkUpdateStatus.idle &&
            (install.status != ApkUpdateStatus.failed ||
                install.hasVerifiedPackage));
    final candidate =
        checks?.visibleCandidate ??
        (install != null && install.hasPendingCachedUpdate
            ? install.candidate
            : null);
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760),
        child: ListView(
          key: const ValueKey('about_settings_list'),
          padding: const EdgeInsets.all(16),
          children: [
            if (checks != null && checks.supported) ...[
              ListTile(
                title: Text(
                  checks.status == UpdateCheckStatus.checking
                      ? l.settingsAboutChecking
                      : l.settingsAboutCheckForUpdates,
                ),
                leading: const Icon(Symbols.system_update_alt),
                onTap: busy || checks.status == UpdateCheckStatus.checking
                    ? null
                    : () => unawaited(checks.check()),
              ),
              if (candidate != null)
                UpdateCandidateCard(
                  target: checks.target!,
                  candidate: candidate,
                  install: install,
                  showInstalled: true,
                  onDismiss: checks.visibleCandidate != null
                      ? () async {
                          final messenger = ScaffoldMessenger.maybeOf(context);
                          if (!await checks.dismissCandidate()) {
                            showAppSnackBar(messenger, l.settingsStorageError);
                          }
                        }
                      : null,
                ),
              if (candidate == null && onHistory != null)
                ReleaseNewsCard(onHistory: onHistory!),
            ],
            if (onHistory != null)
              ListTile(
                title: Text(l.releaseHistoryTitle),
                leading: const Icon(Symbols.history),
                onTap: onHistory,
              ),
            const SizedBox(height: 12),
            const _AgentInstructionsCard(),
            Padding(
              padding: const EdgeInsets.only(top: 20, bottom: 8),
              child: Text(
                l.settingsGroupHelp,
                style: Theme.of(context).textTheme.titleSmall,
              ),
            ),
            ListTile(
              key: const ValueKey('about_github'),
              leading: const Icon(Symbols.code),
              title: Text(l.aboutGitHub),
              subtitle: Text(githubUri.host + githubUri.path),
              trailing: const Icon(Symbols.open_in_new),
              onTap: () => unawaited(_launch(context, githubUri)),
            ),
            ListTile(
              key: const ValueKey('about_telegram'),
              leading: const Icon(Symbols.forum),
              title: Text(l.aboutTelegram),
              subtitle: Text(l.settingsAboutOurGroup),
              trailing: const Icon(Symbols.open_in_new),
              onTap: () => unawaited(_launch(context, telegramUri)),
            ),
          ],
        ),
      ),
    );
  }
}

/// Asks the user's agent to write down what CodeWalk shows (#702). The request
/// is only written, in a new conversation, for the user to read and send; the
/// invite of #744 is what sends it by itself.
class _AgentInstructionsCard extends StatefulWidget {
  const _AgentInstructionsCard();

  @override
  State<_AgentInstructionsCard> createState() => _AgentInstructionsCardState();
}

class _AgentInstructionsCardState extends State<_AgentInstructionsCard> {
  AgentRulesController? get _rules => context.read<AgentRulesController?>();

  @override
  void initState() {
    super.initState();
    unawaited(_rules?.load());
  }

  Future<void> _write(BuildContext context) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final copied = context.v2L10n.commonCopiedToClipboard;
    final request = agentInstructionsRequest(context.v2L10n);
    unawaited(_rules?.asked());
    if (await openWorkspaceDraftWith(context, request)) return;
    // The draft is on its way out, say: the request is not lost.
    await Clipboard.setData(ClipboardData(text: request));
    showAppSnackBar(messenger, copied);
  }

  Future<void> _copy(BuildContext context) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final copied = context.v2L10n.commonCopiedToClipboard;
    unawaited(_rules?.asked());
    await Clipboard.setData(
      ClipboardData(text: agentInstructionsRequest(context.v2L10n)),
    );
    showAppSnackBar(messenger, copied);
  }

  Future<void> _setAlways(bool value) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final failed = context.v2L10n.settingsStorageError;
    if (!(await _rules?.setAlways(value) ?? false)) {
      showAppSnackBar(messenger, failed);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.v2L10n;
    final theme = Theme.of(context);
    final always = context.watch<AgentRulesController?>()?.always;
    final catalog = context.watch<SessionsController?>();
    return Card(
      key: const ValueKey('about_agent_instructions'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(l.agentInstructionsTitle, style: theme.textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(
              l.agentInstructionsDescription,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (catalog != null && canOpenWorkspaceDraft(catalog))
                  FilledButton.tonalIcon(
                    key: const ValueKey('about_agent_instructions_write'),
                    onPressed: () => unawaited(_write(context)),
                    icon: const Icon(Symbols.edit_square),
                    label: Text(l.agentInstructionsWrite),
                  ),
                OutlinedButton.icon(
                  key: const ValueKey('about_agent_instructions_copy'),
                  onPressed: () => unawaited(_copy(context)),
                  icon: const Icon(Symbols.content_copy),
                  label: Text(l.agentInstructionsCopy),
                ),
              ],
            ),
            if (always != null)
              SwitchListTile(
                key: const ValueKey('about_agent_rules_always'),
                contentPadding: EdgeInsets.zero,
                value: always,
                onChanged: (value) => unawaited(_setAlways(value)),
                title: Text(l.agentRulesAlwaysTitle),
                subtitle: Text(
                  l.agentRulesAlwaysDescription(
                    catalog?.selectedProfile?.label ?? '',
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
