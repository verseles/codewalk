// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:provider/provider.dart';

import '../../app/app_preferences_controller.dart';
import '../../app/desktop_window_controller.dart';
import '../../shared/l10n/l10n_bridge.dart';
import '../../shared/l10n/l10n_context.dart';
import '../../shared/theme/chat_appearance.dart';
import '../../shared/widgets/searchable_picker.dart';
import '../sessions/session_timeline_width.dart';
import '../voice/voice_mode_button.dart';
import '../voice/voice_mode_controller.dart';

/// How the chat behaves, like the retained reference's Behavior section:
/// whether assistant responses render live or each block once finished, and
/// whether the composer spell checks. On a desktop window it also holds the
/// integrated title bar and what closing the window does.
class BehaviorSettingsPage extends StatelessWidget {
  const BehaviorSettingsPage({super.key, this.onVoiceMode});

  /// Opens the car and voice mode's own page (#667).
  final VoidCallback? onVoiceMode;

  @override
  Widget build(BuildContext context) {
    final p = context.watch<AppPreferencesController>();
    final l = context.v2L10n;
    final mode = p.chatRenderMode;
    final theme = Theme.of(context);
    final window = context.watch<DesktopWindowController?>() != null;
    final timelineWidthLabel = p.timelineWidth == 0
        ? l.settingsBehaviorTimelineWidthDefault
        : '${(p.timelineWidth * 100).round()}%';
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760),
        child: ListView(
          key: const ValueKey('behavior_settings_list'),
          padding: const EdgeInsets.all(16),
          children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      l.settingsBehaviorChatRenderMode,
                      style: theme.textTheme.titleMedium,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      l.settingsBehaviorChatRenderModeDescription,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 12),
                    SegmentedButton<ChatRenderMode>(
                      key: const ValueKey('settings_chat_render_mode'),
                      segments: [
                        ButtonSegment(
                          value: ChatRenderMode.live,
                          label: Text(l.settingsBehaviorChatRenderModeLive),
                        ),
                        ButtonSegment(
                          value: ChatRenderMode.block,
                          label: Text(l.settingsBehaviorChatRenderModeBlock),
                        ),
                      ],
                      selected: {mode},
                      onSelectionChanged: (selection) =>
                          p.setChatRenderMode(selection.single),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      switch (mode) {
                        ChatRenderMode.live =>
                          l.settingsBehaviorChatRenderModeLiveDescription,
                        ChatRenderMode.block =>
                          l.settingsBehaviorChatRenderModeBlockDescription,
                      },
                      key: const ValueKey('settings_chat_render_mode_detail'),
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      l.settingsBehaviorLanguage,
                      style: theme.textTheme.titleMedium,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      l.settingsBehaviorLanguageDescription,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 12),
                    SearchablePickerField<String>(
                      key: const ValueKey('settings_language_picker'),
                      label: l.settingsBehaviorLanguage,
                      value: p.locale?.languageCode ?? '',
                      options: {
                        '': l.settingsLanguageSystemDefault,
                        for (final entry in v2LanguageNames.entries)
                          entry.key: entry.value,
                      },
                      onChanged: (code) =>
                          p.setLocale(localeForLanguageCode(code)),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            Card(
              child: SwitchListTile.adaptive(
                key: const ValueKey('settings_toggle_composer_spell_check'),
                title: Text(l.settingsBehaviorComposerSpellCheck),
                subtitle: Text(l.settingsBehaviorComposerSpellCheckDescription),
                value: p.composerSpellCheck,
                onChanged: p.setComposerSpellCheck,
              ),
            ),
            if (context.watch<VoiceModeController?>()?.available ?? false) ...[
              const SizedBox(height: 12),
              Card(
                clipBehavior: Clip.antiAlias,
                child: ListTile(
                  key: const ValueKey('settings_voice_mode'),
                  leading: Icon(voiceModeIcon),
                  title: Text(voiceModeName(l)),
                  subtitle: Text(l.voiceModeDescription),
                  trailing: const Icon(Symbols.chevron_right),
                  onTap: onVoiceMode,
                ),
              ),
            ],
            if (isDesktopTimelinePlatform()) ...[
              const SizedBox(height: 12),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        '${l.settingsBehaviorTimelineWidth}: $timelineWidthLabel',
                        style: theme.textTheme.titleMedium,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        l.settingsBehaviorTimelineWidthDescription,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      Slider(
                        key: const ValueKey('settings_timeline_width'),
                        min: 0,
                        max: 1,
                        divisions: 4,
                        value: p.timelineWidth,
                        label: timelineWidthLabel,
                        onChanged: p.setTimelineWidth,
                      ),
                    ],
                  ),
                ),
              ),
            ],
            if (window) ...[
              const SizedBox(height: 12),
              Card(
                child: SwitchListTile.adaptive(
                  key: const ValueKey(
                    'settings_toggle_integrated_window_chrome',
                  ),
                  title: Text(l.settingsBehaviorWindowChrome),
                  subtitle: Text(l.settingsBehaviorWindowChromeDescription),
                  value: p.integratedWindowChrome,
                  onChanged: p.setIntegratedWindowChrome,
                ),
              ),
              const SizedBox(height: 12),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        l.settingsBehaviorWindowClose,
                        style: theme.textTheme.titleMedium,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        l.settingsBehaviorWindowCloseDescription,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 12),
                      SegmentedButton<WindowCloseAction>(
                        key: const ValueKey('settings_window_close_action'),
                        segments: [
                          ButtonSegment(
                            value: WindowCloseAction.close,
                            label: Text(
                              MaterialLocalizations.of(
                                context,
                              ).closeButtonTooltip,
                            ),
                          ),
                          ButtonSegment(
                            value: WindowCloseAction.minimize,
                            label: Text(l.desktopWindowMinimize),
                          ),
                        ],
                        selected: {p.windowCloseAction},
                        onSelectionChanged: (selection) =>
                            p.setWindowCloseAction(selection.single),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
