import 'dart:async';
import 'dart:math';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:provider/provider.dart';

import '../../shared/l10n/generated/v2_localizations.dart';
import '../../shared/l10n/l10n_context.dart';
import '../../shared/theme/app_shapes.dart';
import '../../shared/voice/speech_dictation.dart';
import '../../shared/voice/voice_send_words.dart';
import 'read_aloud_controller.dart';
import 'read_aloud_text.dart';
import 'voice_mode_controller.dart';

/// The mode's name: the car's on a phone, the voice's elsewhere (#667).
String voiceModeName(V2Localizations l10n) =>
    VoiceModeController.inCar ? l10n.voiceModeCar : l10n.voiceModeVoice;

IconData get voiceModeIcon =>
    VoiceModeController.inCar ? Symbols.directions_car : Symbols.voice_chat;

/// Turns the car and voice mode on and off (#667), filled while it is on.
class VoiceModeButton extends StatelessWidget {
  const VoiceModeButton({super.key});

  static const size = 48.0;

  @override
  Widget build(BuildContext context) {
    final voice = context.watch<VoiceModeController?>();
    if (voice == null || !voice.shown) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    final on = voice.active;
    return Semantics(
      toggled: on,
      child: Material(
        elevation: 3,
        color: on ? scheme.primary : scheme.surfaceContainerHigh,
        shape: CircleBorder(
          side: on ? BorderSide.none : BorderSide(color: scheme.outlineVariant),
        ),
        child: IconButton(
          key: const ValueKey('voice-mode-button'),
          constraints: const BoxConstraints.tightFor(width: size, height: size),
          tooltip: voiceModeName(context.v2L10n),
          icon: Icon(voiceModeIcon, fill: on ? 1 : 0),
          color: on ? scheme.onPrimary : scheme.onSurfaceVariant,
          onPressed: () => toggleVoiceMode(context, voice),
        ),
      ),
    );
  }
}

/// Turns the mode on or off; the balloon beside the button says what it lacks.
void toggleVoiceMode(BuildContext context, VoiceModeController voice) {
  unawaited(HapticFeedback.selectionClick());
  final words = context.read<VoiceSendWords?>();
  voice.setActive(
    !voice.active,
    wordless:
        words != null &&
        words.entries.isEmpty &&
        (context.read<SpeechDictation?>()?.supported ?? false),
  );
}

/// What the mode has to say, by its button and off the composer, whose mic a
/// driver may be reaching for (#667).
class VoiceModeBalloon extends StatelessWidget {
  const VoiceModeBalloon({super.key});

  @override
  Widget build(BuildContext context) {
    final voice = context.watch<VoiceModeController?>();
    final reader = context.watch<ReadAloudController?>();
    final notice = voice?.notice;
    if (voice == null || reader == null || notice == null) {
      return const SizedBox.shrink();
    }
    final l10n = context.v2L10n;
    final (text, label, action) = switch (notice) {
      VoiceModeNotice.silent => (
        '${l10n.voiceModeNothingRead} '
            '${readAloudNotice(l10n, reader.settings.provider)}',
        l10n.voiceModeTurnOn,
        () => unawaited(reader.update(reader.settings.copyWith(enabled: true))),
      ),
      VoiceModeNotice.detection => (
        l10n.voiceModeDetectOffer,
        l10n.voiceModeTurnOn,
        () {
          // Answered, whatever is said to the system next.
          voice.dismissNotice();
          unawaited(voice.allowActivity());
        },
      ),
      VoiceModeNotice.sendWords => (
        l10n.voiceModeSendWordHint,
        l10n.voiceModeChoose,
        () {
          voice.dismissNotice();
          unawaited(
            GoRouter.maybeOf(
              context,
            )?.push('/settings?section=voiceInput&tab=send-words'),
          );
        },
      ),
    };
    final scheme = Theme.of(context).colorScheme;
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: min(320, MediaQuery.sizeOf(context).width - 32),
      ),
      child: Semantics(
        container: true,
        liveRegion: true,
        child: Material(
          key: const ValueKey('voice-mode-balloon'),
          elevation: 3,
          color: scheme.surfaceContainerHigh,
          borderRadius: AppShapes.borderLarge,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsetsDirectional.only(end: 8),
                  child: Text(text),
                ),
                OverflowBar(
                  alignment: MainAxisAlignment.end,
                  overflowAlignment: OverflowBarAlignment.end,
                  children: [
                    TextButton(
                      key: const ValueKey('voice-mode-balloon-dismiss'),
                      onPressed: voice.dismissNotice,
                      child: Text(l10n.voiceModeNotNow),
                    ),
                    TextButton(
                      key: const ValueKey('voice-mode-balloon-action'),
                      onPressed: action,
                      child: Text(label),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
