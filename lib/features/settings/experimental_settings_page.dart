// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app/app_preferences_controller.dart';
import '../../shared/l10n/l10n_context.dart';
import '../push/push_settings_card.dart';

/// Opt-out experimental controls and their safety boundaries (#290, ADR-067).
class ExperimentalSettingsPage extends StatelessWidget {
  const ExperimentalSettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final preferences = context.watch<AppPreferencesController>();
    final l = context.v2L10n;
    final theme = Theme.of(context);
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760),
        child: ListView(
          key: const ValueKey('experimental_settings_list'),
          padding: const EdgeInsets.all(16),
          children: [
            Card(
              child: SwitchListTile.adaptive(
                key: const ValueKey('settings_toggle_file_writes'),
                title: Text(l.settingsExperimentalFileWrites),
                subtitle: Text(
                  l.settingsExperimentalFileWritesWarning,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                value: preferences.fileWrites,
                onChanged: preferences.setFileWrites,
              ),
            ),
            const PushSettingsCard(),
          ],
        ),
      ),
    );
  }
}
