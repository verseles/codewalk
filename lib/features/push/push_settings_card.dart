// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/attention_controller.dart';
import '../../shared/attention/attention.dart';
import '../../shared/l10n/generated/v2_localizations.dart';
import '../../shared/l10n/l10n_context.dart';
import '../../shared/widgets/app_indeterminate_progress.dart';
import 'push_controller.dart';

/// The switch for the notifications while the app is closed, and where each
/// server that could send them stands (#688).
class PushSettingsCard extends StatelessWidget {
  const PushSettingsCard({super.key});

  static final _apps = Uri.parse('https://unifiedpush.org/users/distributors/');

  @override
  Widget build(BuildContext context) {
    final push = context.watch<PushController?>();
    if (push == null) return const SizedBox.shrink();
    final l = context.v2L10n;
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final attention = context.watch<AttentionController?>();
    final entries = push.entries;
    final checked = push.checked;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Card(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SwitchListTile.adaptive(
              key: const ValueKey('settings_toggle_push'),
              title: Text(l.pushTitle),
              subtitle: Text(l.pushDescription, style: muted),
              value: push.enabled,
              onChanged: push.choosing ? null : push.setEnabled,
            ),
            if (push.enabled &&
                const {
                  AttentionPermission.askable,
                  AttentionPermission.denied,
                }.contains(attention?.permission))
              ListTile(
                key: const ValueKey('settings_push_denied'),
                title: Text(l.attentionDenied),
                trailing: TextButton(
                  onPressed: attention!.openSystemSettings,
                  child: Text(l.attentionOpenSettings),
                ),
              ),
            if (push.enabled) ...[
              for (final (:profile, :status, :lastAt) in entries)
                ListTile(
                  key: ValueKey('settings_push_${profile.id}'),
                  title: Text(profile.label),
                  subtitle: Text(_said(context, l, status, lastAt)),
                  trailing: status == PushStatus.working
                      ? const AppIndeterminateRing(size: 20)
                      : null,
                ),
              if (entries.isEmpty && checked)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: Text(l.pushNone, style: muted),
                ),
            ],
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
              child: TextButton(
                key: const ValueKey('settings_push_apps'),
                onPressed: () =>
                    launchUrl(_apps, mode: LaunchMode.externalApplication),
                child: Text(l.pushApps),
              ),
            ),
          ],
        ),
      ),
    );
  }

  static String _said(
    BuildContext context,
    V2Localizations l,
    PushStatus status,
    DateTime? lastAt,
  ) => switch (status) {
    PushStatus.working => l.pushWorking,
    PushStatus.on when lastAt != null => l.pushLastAt(_time(context, lastAt)),
    PushStatus.on => l.pushOn,
    PushStatus.paused => l.pushPaused,
    PushStatus.needsSignIn => l.pushNeedsSignIn,
    PushStatus.unsupported => l.pushUnsupported,
    PushStatus.unreachable => l.pushUnreachable,
    PushStatus.noDistributor => l.pushNoDistributor,
    PushStatus.distributorUnfit => l.pushUnfit,
    PushStatus.testFailed => l.pushTestFailed,
    PushStatus.refused => l.pushRefused,
  };

  static String _time(BuildContext context, DateTime at) {
    final words = MaterialLocalizations.of(context);
    final local = at.toLocal();
    return '${words.formatShortDate(local)}, '
        '${words.formatTimeOfDay(TimeOfDay.fromDateTime(local), alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context))}';
  }
}
