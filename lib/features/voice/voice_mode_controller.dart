import 'dart:async';
import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/foundation.dart';

import '../../platform/storage/metadata_store.dart';
import '../../platform/storage/storage_support.dart';
import '../../shared/l10n/generated/v2_localizations.dart';
import '../../shared/media/cue_sound.dart';
import '../../shared/sessions/voice_instruction.dart';
import '../../shared/voice/driving_sensors.dart';
import '../../shared/voice/voice_mode_device.dart';
import 'driving_detector.dart';
import 'read_aloud_controller.dart';

/// How a phone notices a trip besides the car's own signals (#667).
enum DrivingMethod {
  /// Physical activity: little battery and no location.
  activity,

  /// The speed from GPS.
  gps,
}

/// The choices of the car and voice mode (#667).
final class VoiceModeSettings {
  const VoiceModeSettings({
    this.enabled = true,
    this.alwaysShow,
    this.textScale = 1.3,
    this.largeMic = true,
    this.readAnswers = true,
    this.sounds = true,
    this.detect = true,
    this.method = DrivingMethod.activity,
    this.car,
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
      detect: flag('detect', defaults.detect),
      method:
          DrivingMethod.values.asNameMap()[map['method']] ?? defaults.method,
      car: switch (map['car']) {
        final String value when value.isNotEmpty => value,
        _ => null,
      },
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

  /// Whether a phone shows the button by itself while its user drives.
  final bool detect;
  final DrivingMethod method;

  /// The name of the Bluetooth audio device that is the user's car.
  final String? car;

  VoiceModeSettings copyWith({
    bool? enabled,
    bool? alwaysShow,
    double? textScale,
    bool? largeMic,
    bool? readAnswers,
    bool? sounds,
    bool? detect,
    DrivingMethod? method,
    String? Function()? car,
  }) => VoiceModeSettings(
    enabled: enabled ?? this.enabled,
    alwaysShow: alwaysShow ?? this.alwaysShow,
    textScale: textScale ?? this.textScale,
    largeMic: largeMic ?? this.largeMic,
    readAnswers: readAnswers ?? this.readAnswers,
    sounds: sounds ?? this.sounds,
    detect: detect ?? this.detect,
    method: method ?? this.method,
    car: car == null ? this.car : car(),
  );

  Map<String, Object?> toJson() => {
    'enabled': enabled,
    'alwaysShow': ?alwaysShow,
    'textScale': textScale,
    'largeMic': largeMic,
    'readAnswers': readAnswers,
    'sounds': sounds,
    'detect': detect,
    'method': method.name,
    'car': ?car,
  };

  @override
  bool operator ==(Object other) =>
      other is VoiceModeSettings &&
      other.enabled == enabled &&
      other.alwaysShow == alwaysShow &&
      other.textScale == textScale &&
      other.largeMic == largeMic &&
      other.readAnswers == readAnswers &&
      other.sounds == sounds &&
      other.detect == detect &&
      other.method == method &&
      other.car == car;

  @override
  int get hashCode => Object.hash(
    enabled,
    alwaysShow,
    textScale,
    largeMic,
    readAnswers,
    sounds,
    detect,
    method,
    car,
  );
}

/// What the mode has to tell the user beside its button.
enum VoiceModeNotice {
  /// Read aloud is off, so the mode is silent.
  silent,

  /// No word sends a dictated message yet.
  sendWords,

  /// The app could notice a trip, if the user lets it.
  detection,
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
    DrivingSensors? sensors,
  }) : _metadata = metadata {
    _saved = _json;
    if (sensors != null) _driving = DrivingDetector(sensors, _noticed);
  }

  static const key = 'cw2.settings.voiceMode';
  static const maxTold = 200;

  final V2MetadataStore? _metadata;
  final ReadAloudController reader;
  final V2Localizations Function() l10n;
  final VoiceModeDevice? device;
  final CuePlayer? cues;

  /// Null where nothing notices a car.
  DrivingDetector? _driving;

  VoiceModeSettings _settings = const VoiceModeSettings();
  bool _on = false;
  bool _hinted = false;

  /// The detection was offered and answered, and whether it is offered now.
  bool _offered = false;
  bool _offering = false;
  bool _disposed = false;

  /// The storage keys of the conversations whose last word from the mode was
  /// "on", newest last.
  final _told = <String>{};

  VoiceModeSettings get settings => _settings;

  /// Shown until the user answers it, or it no longer holds.
  VoiceModeNotice? get notice => switch (_notice) {
    VoiceModeNotice.silent when reader.offered => null,
    final notice when active => notice,
    _ => _offering && _offerable ? VoiceModeNotice.detection : null,
  };
  VoiceModeNotice? _notice;

  void dismissNotice() {
    if (notice == VoiceModeNotice.detection) {
      _offered = true;
      _offering = false;
      unawaited(_save());
    } else if (_notice == null) {
      return;
    }
    _notice = null;
    notifyListeners();
  }

  /// Offers the detection to whoever talks to the app, until answered once.
  void dictationSent() {
    if (_disposed || _offered || _offering || !_offerable) return;
    _offering = true;
    notifyListeners();
  }

  bool get _offerable =>
      _detects &&
      _settings.method == DrivingMethod.activity &&
      _driving?.access == DrivingAccess.ask;

  /// Whether the mode can exist here: it needs a voice that reads.
  bool get available => reader.providers.isNotEmpty;

  bool get active => _on && _settings.enabled && available;

  /// Whether the phone names it after the car; elsewhere it is the voice's.
  static bool get inCar => const {
    TargetPlatform.android,
    TargetPlatform.iOS,
  }.contains(defaultTargetPlatform);

  /// Whether this device can notice a car.
  bool get canDetect => _driving != null;

  /// Whether physical activity may be used; null while unknown.
  DrivingAccess? get activityAccess => _driving?.access;

  /// Where a phone cannot tell a trip, nothing else would bring the button;
  /// a desktop shows it once asked.
  bool get alwaysShown =>
      _settings.alwaysShow ??
      (inCar &&
          (_driving == null || _driving?.access == DrivingAccess.unavailable));

  /// Whether a trip is watched for: only while it could bring the button.
  bool get _detects =>
      canDetect &&
      _settings.enabled &&
      available &&
      !active &&
      _settings.detect &&
      !alwaysShown;

  /// Whether conversations show the mode's button.
  bool get shown =>
      _settings.enabled &&
      available &&
      (active || alwaysShown || (_detects && _driving!.driving));

  /// What the conversation's text size is multiplied by now.
  double get scale => active ? _settings.textScale : 1;

  /// Whether the composer shows its one large button now.
  bool get largeMic => active && _settings.largeMic;

  Future<void> load() async {
    await _restore();
    _detect();
    // Its answer moves the button; the app does not wait for it.
    unawaited(_driving?.start());
  }

  Future<void> _restore() async {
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
    _offered = json['offered'] == true;
    if (json['told'] case final List<Object?> told) {
      _told
        ..clear()
        ..addAll(told.whereType<String>());
    }
    _saved = _json;
    _changed();
  }

  /// Turns the mode on or off. With [wordless] the user could dictate and has
  /// chosen no send word, which is said the first time.
  void setActive(bool on, {bool wordless = false}) {
    if (_disposed || on == _on || (on && !(_settings.enabled && available))) {
      return;
    }
    _on = on;
    // The button outlasts a slip that turned the mode off.
    if (!on) _driving?.hold();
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

  /// Asks for physical activity, which the user was just told about.
  Future<void> allowActivity() async => _driving?.requestActivity();

  /// Asks for the location, which the user was just told about, and reads the
  /// speed from it if it was given.
  Future<bool> chooseGps() async {
    final access = await _driving?.sensors.requestLocation();
    if (_disposed || access != DrivingAccess.granted) return false;
    update(_settings.copyWith(method: DrivingMethod.gps));
    return true;
  }

  /// The Bluetooth audio devices connected now, one of which may be the car.
  Future<List<String>> carAudio() async =>
      await _driving?.sensors.carAudio() ?? const [];

  Future<void> openSystemSettings() async => _driving?.sensors.openSettings();

  void _detect() => _driving?.want(
    _detects
        ? (
            activity: _settings.method == DrivingMethod.activity,
            speed: _settings.method == DrivingMethod.gps,
            car: _settings.car,
          )
        : null,
  );

  void _noticed() {
    if (_disposed) return;
    _detect();
    notifyListeners();
  }

  void cue(CueSound sound) {
    if (active && _settings.sounds) unawaited(cues?.play(sound));
  }

  void _changed() {
    unawaited(device?.keepAwake(active));
    _detect();
    notifyListeners();
  }

  Map<String, Object?> get _json => {
    'v': 1,
    ..._settings.toJson(),
    'on': _on,
    'hinted': _hinted,
    'offered': _offered,
    'told': [..._told],
  };

  final _queue = KeySerialExecutor();

  /// What this tab last read or stored: a save takes only what changed since
  /// to what is stored by then, which another tab may have written (#788).
  late Map<String, Object?> _saved;

  Future<void> _save() => _queue.exclusive(key, () async {
    final metadata = _metadata;
    if (metadata == null) return;
    try {
      final own = _json;
      final raw = await metadata.read(key);
      final stored = raw == null
          ? own
          : jsonDecode(raw as String) as Map<String, Object?>;
      if ((stored['v'] ?? 1) != 1) return;
      Set<String> told(Map<String, Object?> json) => {
        if (json['told'] case final List<Object?> ids) ...ids.whereType(),
      };
      final (before, after) = (told(_saved), told(own));
      final added = after.difference(before);
      final merged = told(stored)
        ..removeAll(before.difference(after))
        ..removeAll(added)
        ..addAll(added);
      while (merged.length > maxTold) {
        merged.remove(merged.first);
      }
      final next = {
        ...withChangedFields(stored, _saved, own),
        'told': [...merged],
      };
      await metadata.write(key, jsonEncode(next));
      final settled = jsonEncode(own) == jsonEncode(_json);
      _saved = own;
      if (_disposed || !settled) return;
      // Whether the mode is on is this tab's own.
      _hinted = next['hinted'] == true;
      _offered = next['offered'] == true;
      _told
        ..clear()
        ..addAll(merged);
      final settings = VoiceModeSettings.fromJson(next);
      final changed = settings != _settings;
      _settings = settings;
      _saved = _json;
      if (changed) _changed();
    } on Object {
      // The mode works until the app closes.
    }
  });

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _driving?.dispose();
    if (_on) unawaited(device?.keepAwake(false));
    super.dispose();
  }
}
