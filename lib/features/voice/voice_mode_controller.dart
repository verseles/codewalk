import 'dart:async';
import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/foundation.dart';

import '../../platform/storage/metadata_store.dart';
import '../../shared/l10n/generated/v2_localizations.dart';
import '../../shared/media/cue_sound.dart';
import '../../shared/sessions/voice_instruction.dart';
import '../../shared/voice/voice_mode_device.dart';
import 'read_aloud_controller.dart';

/// The choices of the car and voice mode (#667).
final class VoiceModeSettings {
  const VoiceModeSettings({
    this.enabled = true,
    this.alwaysShow,
    this.textScale = 1.3,
    this.largeMic = true,
    this.readAnswers = true,
    this.sounds = true,
  });

  /// Reads [map] tolerantly: a field of the wrong type keeps its default.
  factory VoiceModeSettings.fromJson(Map<Object?, Object?> map) {
    const defaults = VoiceModeSettings();
    bool flag(String key, bool fallback) => switch (map[key]) {
      final bool value => value,
      _ => fallback,
    };
    return VoiceModeSettings(
      enabled: flag('enabled', defaults.enabled),
      alwaysShow: switch (map['alwaysShow']) {
        final bool value => value,
        _ => null,
      },
      textScale: switch (map['textScale']) {
        final num value when value.isFinite => value.toDouble().clamp(
          textScaleMin,
          textScaleMax,
        ),
        _ => defaults.textScale,
      },
      largeMic: flag('largeMic', defaults.largeMic),
      readAnswers: flag('readAnswers', defaults.readAnswers),
      sounds: flag('sounds', defaults.sounds),
    );
  }

  static const textScaleMin = 1.0;
  static const textScaleMax = 1.6;

  /// Whether the mode exists at all for the user.
  final bool enabled;

  /// Whether its button always shows; null until the user chooses.
  final bool? alwaysShow;

  /// Multiplies the conversation's own text size while the mode is on.
  final double textScale;

  /// Merges the mic and Send in one large button, in an open composer.
  final bool largeMic;
  final bool readAnswers;
  final bool sounds;

  VoiceModeSettings copyWith({
    bool? enabled,
    bool? alwaysShow,
    double? textScale,
    bool? largeMic,
    bool? readAnswers,
    bool? sounds,
  }) => VoiceModeSettings(
    enabled: enabled ?? this.enabled,
    alwaysShow: alwaysShow ?? this.alwaysShow,
    textScale: textScale ?? this.textScale,
    largeMic: largeMic ?? this.largeMic,
    readAnswers: readAnswers ?? this.readAnswers,
    sounds: sounds ?? this.sounds,
  );

  Map<String, Object?> toJson() => {
    'enabled': enabled,
    'alwaysShow': ?alwaysShow,
    'textScale': textScale,
    'largeMic': largeMic,
    'readAnswers': readAnswers,
    'sounds': sounds,
  };

  @override
  bool operator ==(Object other) =>
      other is VoiceModeSettings &&
      other.enabled == enabled &&
      other.alwaysShow == alwaysShow &&
      other.textScale == textScale &&
      other.largeMic == largeMic &&
      other.readAnswers == readAnswers &&
      other.sounds == sounds;

  @override
  int get hashCode => Object.hash(
    enabled,
    alwaysShow,
    textScale,
    largeMic,
    readAnswers,
    sounds,
  );
}

/// What the mode has to tell the user beside its button.
enum VoiceModeNotice {
  /// Read aloud is off, so the mode is silent.
  silent,

  /// No word sends a dictated message yet.
  sendWords,
}

/// The car and voice mode (#667): one switch for the whole app, kept on this
/// device until the user turns it off, and the conversations told about it.
class VoiceModeController extends ChangeNotifier {
  VoiceModeController({
    required V2MetadataStore? metadata,
    required this.reader,
    required this.l10n,
    this.device,
    this.cues,
  }) : _metadata = metadata;

  static const key = 'cw2.settings.voiceMode';
  static const maxTold = 200;

  final V2MetadataStore? _metadata;
  final ReadAloudController reader;
  final V2Localizations Function() l10n;
  final VoiceModeDevice? device;
  final CuePlayer? cues;

  VoiceModeSettings _settings = const VoiceModeSettings();
  bool _on = false;
  bool _hinted = false;
  bool _disposed = false;

  /// The storage keys of the conversations whose last word from the mode was
  /// "on", newest last.
  final _told = <String>{};

  VoiceModeSettings get settings => _settings;

  /// Shown until the user answers it, or it no longer holds.
  VoiceModeNotice? get notice => switch (_notice) {
    VoiceModeNotice.silent when reader.offered => null,
    final notice when active => notice,
    _ => null,
  };
  VoiceModeNotice? _notice;

  void dismissNotice() {
    if (_notice == null) return;
    _notice = null;
    notifyListeners();
  }

  /// Whether the mode can exist here: it needs a voice that reads.
  bool get available => reader.providers.isNotEmpty;

  bool get active => _on && _settings.enabled && available;

  /// Whether the phone names it after the car; elsewhere it is the voice's.
  static bool get inCar => const {
    TargetPlatform.android,
    TargetPlatform.iOS,
  }.contains(defaultTargetPlatform);

  /// A phone has no other sign to offer the button by; a desktop shows it
  /// once asked.
  bool get alwaysShown => _settings.alwaysShow ?? inCar;

  /// Whether conversations show the mode's button.
  bool get shown => _settings.enabled && available && (active || alwaysShown);

  /// What the conversation's text size is multiplied by now.
  double get scale => active ? _settings.textScale : 1;

  /// Whether the composer shows its one large button now.
  bool get largeMic => active && _settings.largeMic;

  Future<void> load() async {
    if (_disposed) return;
    Object? json;
    try {
      final raw = await _metadata?.read(key);
      json = raw is String ? jsonDecode(raw) : null;
    } on Object {
      // Unreadable choices leave the defaults; the app still opens.
      json = null;
    }
    if (_disposed || json is! Map) return;
    _settings = VoiceModeSettings.fromJson(json);
    _on = json['on'] == true;
    _hinted = json['hinted'] == true;
    if (json['told'] case final List<Object?> told) {
      _told
        ..clear()
        ..addAll(told.whereType<String>());
    }
    _changed();
  }

  /// Turns the mode on or off. With [wordless] the user could dictate and has
  /// chosen no send word, which is said the first time.
  void setActive(bool on, {bool wordless = false}) {
    if (_disposed || on == _on || (on && !(_settings.enabled && available))) {
      return;
    }
    _on = on;
    _notice = null;
    if (on && _settings.readAnswers && !reader.offered) {
      _notice = VoiceModeNotice.silent;
    } else if (on && wordless && !_hinted) {
      _hinted = true;
      _notice = VoiceModeNotice.sendWords;
    }
    _changed();
    unawaited(_save());
  }

  void update(VoiceModeSettings next) {
    if (_disposed || next == _settings) return;
    _settings = next;
    if (!next.enabled) _on = false;
    _changed();
    unawaited(_save());
  }

  /// What [session] must still be told: that the mode is on, or, once told,
  /// that it is over.
  VoiceInstruction? pendingFor(SessionRef session) {
    final told = _told.contains(session.storageKey);
    if (active == told) return null;
    return active ? VoiceInstruction.on : VoiceInstruction.off;
  }

  /// Records that a prompt of [session] carries [instruction]; with
  /// [delivered] false, that it never reached the agent, or left the
  /// conversation.
  void note(
    SessionRef session,
    VoiceInstruction instruction, {
    required bool delivered,
  }) {
    if (_disposed) return;
    final told = (instruction == VoiceInstruction.on) == delivered;
    final id = session.storageKey;
    if (told == _told.contains(id)) return;
    if (told) {
      _told.add(id);
      while (_told.length > maxTold) {
        _told.remove(_told.first);
      }
    } else {
      _told.remove(id);
    }
    unawaited(_save());
  }

  void cue(CueSound sound) {
    if (active && _settings.sounds) unawaited(cues?.play(sound));
  }

  void _changed() {
    unawaited(device?.keepAwake(active));
    notifyListeners();
  }

  Future<void> _save() async {
    try {
      await _metadata?.write(
        key,
        jsonEncode({
          'v': 1,
          ..._settings.toJson(),
          'on': _on,
          'hinted': _hinted,
          'told': [..._told],
        }),
      );
    } on Object {
      // The mode works until the app closes.
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    if (_on) unawaited(device?.keepAwake(false));
    super.dispose();
  }
}
