import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:provider/provider.dart';

import '../../shared/l10n/l10n_context.dart';
import '../../shared/voice/driving_sensors.dart';
import '../../shared/widgets/app_snack_bar.dart';
import '../voice/voice_mode_controller.dart';

/// How a phone notices a trip and shows the mode's button by itself (#667).
/// Each system request follows what the app says it is for.
class VoiceModeDetectionSettings extends StatelessWidget {
  const VoiceModeDetectionSettings({super.key});

  @override
  Widget build(BuildContext context) {
    final voice = context.watch<VoiceModeController>();
    final l10n = context.v2L10n;
    final settings = voice.settings;
    // A button that always shows needs nobody to bring it.
    final free = settings.enabled && !voice.alwaysShown;
    final on = free && settings.detect;
    final access = voice.activityAccess;
    final missing = access == DrivingAccess.unavailable;
    final blocked = access == DrivingAccess.blocked;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SwitchListTile.adaptive(
          key: const ValueKey('voice-mode-detect'),
          title: Text(l10n.voiceModeDetect),
          subtitle: Text(l10n.voiceModeDetectDescription),
          value: settings.detect && !voice.alwaysShown,
          onChanged: free
              ? (value) => voice.update(voice.settings.copyWith(detect: value))
              : null,
        ),
        if (on) ...[
          RadioGroup<DrivingMethod>(
            groupValue: settings.method,
            onChanged: (method) {
              if (method == DrivingMethod.gps) {
                unawaited(_chooseGps(context, voice));
              } else if (method != null) {
                voice.update(voice.settings.copyWith(method: method));
              }
            },
            child: Column(
              children: [
                RadioListTile(
                  key: const ValueKey('voice-mode-detect-activity'),
                  value: DrivingMethod.activity,
                  enabled: !missing,
                  title: Text(l10n.voiceModeDetectActivity),
                  subtitle: Text(
                    missing
                        ? l10n.voiceModeDetectActivityMissing
                        : l10n.voiceModeDetectActivityDescription,
                  ),
                ),
                if (settings.method == DrivingMethod.activity &&
                    (access == DrivingAccess.ask || blocked))
                  Padding(
                    padding: const EdgeInsetsDirectional.only(
                      start: 72,
                      end: 16,
                      bottom: 8,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 8,
                      children: [
                        Text(
                          blocked
                              ? l10n.voiceModeDetectBlocked
                              : l10n.voiceModeDetectWhy,
                        ),
                        FilledButton.tonal(
                          key: const ValueKey('voice-mode-detect-allow'),
                          onPressed: () => unawaited(
                            blocked
                                ? voice.openSystemSettings()
                                : voice.allowActivity(),
                          ),
                          child: Text(
                            blocked
                                ? l10n.shortcutOpenSettings
                                : l10n.voiceModeDetectAllow,
                          ),
                        ),
                      ],
                    ),
                  ),
                RadioListTile(
                  key: const ValueKey('voice-mode-detect-gps'),
                  value: DrivingMethod.gps,
                  title: Text(l10n.voiceModeDetectGps),
                  subtitle: Text(l10n.voiceModeDetectGpsDescription),
                ),
              ],
            ),
          ),
          ListTile(
            key: const ValueKey('voice-mode-my-car'),
            title: Text(l10n.voiceModeMyCar),
            subtitle: Text(
              '${settings.car ?? l10n.voiceModeMyCarNone}\n'
              '${l10n.voiceModeMyCarDescription}',
            ),
            isThreeLine: true,
            trailing: const Icon(Symbols.chevron_right),
            onTap: () => unawaited(_chooseCar(context, voice)),
          ),
        ],
      ],
    );
  }

  Future<void> _chooseGps(
    BuildContext context,
    VoiceModeController voice,
  ) async {
    final l10n = context.v2L10n;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final agreed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.voiceModeDetectGps),
        content: SingleChildScrollView(child: Text(l10n.voiceModeDetectGpsWhy)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(l10n.commonCancel),
          ),
          FilledButton(
            key: const ValueKey('voice-mode-gps-continue'),
            onPressed: () => Navigator.pop(context, true),
            child: Text(l10n.filesExportContinue),
          ),
        ],
      ),
    );
    if (agreed != true || await voice.chooseGps()) return;
    showAppSnackBar(messenger, l10n.voiceModeDetectGpsRefused);
  }

  Future<void> _chooseCar(
    BuildContext context,
    VoiceModeController voice,
  ) async {
    final connected = await voice.carAudio();
    if (!context.mounted) return;
    final l10n = context.v2L10n;
    final mine = voice.settings.car;
    final names = {?mine, ...connected};
    final picked = await showDialog<(String?,)>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(l10n.voiceModeMyCar),
        children: [
          if (connected.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
              child: Text(l10n.voiceModeMyCarConnect),
            ),
          for (final name in [null, ...names])
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 24),
              title: Text(name ?? l10n.voiceModeMyCarNone),
              selected: name == mine,
              trailing: name == mine ? const Icon(Symbols.check) : null,
              onTap: () => Navigator.pop(context, (name,)),
            ),
        ],
      ),
    );
    if (picked case (final name,)) {
      voice.update(voice.settings.copyWith(car: () => name));
    }
  }
}
