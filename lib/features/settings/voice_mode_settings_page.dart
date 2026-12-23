// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:provider/provider.dart';

import '../../shared/l10n/l10n_context.dart';
import '../../shared/voice/voice_send_words.dart';
import '../voice/read_aloud_controller.dart';
import '../voice/read_aloud_text.dart';
import '../voice/voice_mode_controller.dart';
import 'voice_mode_detection_settings.dart';

/// Settings > Behavior > Car mode, or Voice mode on a computer (#667).
class VoiceModeSettingsPage extends StatelessWidget {
  const VoiceModeSettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final voice = context.watch<VoiceModeController?>();
    final reader = context.watch<ReadAloudController?>();
    if (voice == null || reader == null) return const SizedBox.shrink();
    final l10n = context.v2L10n;
    final settings = voice.settings;
    final on = settings.enabled;
    final words = context.watch<VoiceSendWords?>()?.entries ?? const <String>[];
    final percent = '${(settings.textScale * 100).round()}%';
    final provider = reader.settings.provider;
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760),
        child: ListView(
          key: const ValueKey('voice-mode-settings'),
          padding: const EdgeInsets.symmetric(vertical: 8),
          children: [
            SwitchListTile.adaptive(
              key: const ValueKey('voice-mode-enabled'),
              title: Text(l10n.voiceModeEnable),
              subtitle: Text(l10n.voiceModeEnableDescription),
              value: on,
              onChanged: (value) =>
                  voice.update(voice.settings.copyWith(enabled: value)),
            ),
            SwitchListTile.adaptive(
              key: const ValueKey('voice-mode-always-show'),
              title: Text(l10n.voiceModeAlwaysShow),
              subtitle: Text(l10n.voiceModeAlwaysShowDescription),
              value: voice.alwaysShown,
              onChanged: on
                  ? (value) =>
                        voice.update(voice.settings.copyWith(alwaysShow: value))
                  : null,
            ),
            if (voice.canDetect) const VoiceModeDetectionSettings(),
            ListTile(
              enabled: on,
              title: Text('${l10n.voiceModeTextSize}: $percent'),
              subtitle: Slider(
                key: const ValueKey('voice-mode-text-size'),
                semanticFormatterCallback: (value) =>
                    '${(value * 100).round()}%',
                label: percent,
                min: VoiceModeSettings.textScaleMin,
                max: VoiceModeSettings.textScaleMax,
                divisions: 12,
                value: settings.textScale,
                onChanged: on
                    ? (value) => voice.update(
                        voice.settings.copyWith(textScale: value),
                      )
                    : null,
              ),
            ),
            SwitchListTile.adaptive(
              key: const ValueKey('voice-mode-large-mic'),
              title: Text(l10n.voiceModeLargeMic),
              subtitle: Text(l10n.voiceModeLargeMicDescription),
              value: settings.largeMic,
              onChanged: on
                  ? (value) =>
                        voice.update(voice.settings.copyWith(largeMic: value))
                  : null,
            ),
            SwitchListTile.adaptive(
              key: const ValueKey('voice-mode-read'),
              title: Text(l10n.voiceModeRead),
              subtitle: Text(
                reader.offered
                    ? l10n.voiceModeReadDescription
                    : l10n.voiceModeNothingRead,
              ),
              value: settings.readAnswers && reader.offered,
              onChanged: on && reader.offered
                  ? (value) => voice.update(
                      voice.settings.copyWith(readAnswers: value),
                    )
                  : null,
            ),
            // What it reads goes where Read aloud's own page says it does.
            ListTile(
              key: const ValueKey('voice-mode-service'),
              title: Text(readAloudProviderName(l10n, provider)),
              subtitle: Text(readAloudNotice(l10n, provider)),
              trailing: const Icon(Symbols.chevron_right),
              onTap: () => context.push('/settings?section=readAloud'),
            ),
            SwitchListTile.adaptive(
              key: const ValueKey('voice-mode-sounds'),
              title: Text(l10n.voiceModeSounds),
              subtitle: Text(l10n.voiceModeSoundsDescription),
              value: settings.sounds,
              onChanged: on
                  ? (value) =>
                        voice.update(voice.settings.copyWith(sounds: value))
                  : null,
            ),
            ListTile(
              key: const ValueKey('voice-mode-send-words'),
              title: Text(l10n.voiceSendWordsTitle),
              subtitle: Text(
                words.isEmpty ? l10n.voiceModeNoSendWords : words.join(', '),
              ),
              trailing: const Icon(Symbols.chevron_right),
              onTap: () =>
                  context.push('/settings?section=voiceInput&tab=send-words'),
            ),
          ],
        ),
      ),
    );
  }
}
