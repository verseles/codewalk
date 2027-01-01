import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

import '../../platform/storage/metadata_store.dart';
import '../../platform/storage/storage_support.dart';
import '../../shared/media/audio_playback.dart';
import '../../shared/voice/read_aloud.dart';
import '../../shared/voice/speakable_text.dart';
import '../../shared/voice/speech_focus.dart';

/// Where a message's reading stands.
enum ReadAloudPhase { idle, preparing, playing, paused }

/// Reads messages aloud, one at a time across the app (#541).
///
/// Generated audio (Edge and the cloud providers) plays through the shared
/// audio player, so it and an audio attachment stop each other, and is kept
/// in memory for a replay (16 entries, 32 MiB). The device's engine speaks
/// by itself and resumes from the sentence it stopped at. A failure is
/// reported and never read by another provider instead.
class ReadAloudController extends ChangeNotifier {
  ReadAloudController({
    required V2MetadataStore? metadata,
    required this.keys,
    required this.synthesizer,
    required this.locale,
    this.native,
    this.player,
    this.focus,
  }) : _metadata = metadata {
    _subscription = player?.updates.listen(_playerChanged);
  }

  static const settingsKey = 'cw2.settings.readAloud';

  /// The key the settings' voice test reads under.
  static const testKey = 'read-aloud-test';

  /// How long an audio that reports it plays may stay at its start.
  static const _startWait = Duration(seconds: 10);
  static const _cacheEntries = 16;
  static const _cacheBytes = 32 * 1024 * 1024;

  final V2MetadataStore? _metadata;
  final SpeechKeyStore keys;

  /// Edge's or a cloud provider's synthesizer; null where it cannot run.
  final SpeechSynthesizer? Function(SpeechProvider provider) synthesizer;
  final NativeSpeechEngine? native;
  final AudioPlaybackPort? player;

  /// The device's sound, held by each reading that starts while this gives
  /// one: in the car and voice mode (#667).
  final SpeechFocus? Function()? focus;

  /// Waits until what sounds outside the audio player is quiet, before a
  /// reading sounds.
  Future<void>? Function()? quieten;

  /// Whether Android's foreground service keeps a preparing reading alive
  /// while the app is out of sight (#756).
  bool Function()? keptAlive;

  /// Set when Android refuses the foreground service while hidden so `_begins`
  /// fails fast instead of waiting 10 seconds (#756).
  bool _backgroundFailed = false;
  VoidCallback? _abortBegins;
  int _resumeSeq = 0;
  bool _resumingLoaded = false;

  void backgroundStartFailed() {
    _backgroundFailed = true;
    _abortBegins?.call();
  }

  /// Whether the current reading yielded to a transient audio-focus loss.
  bool get yielded => _yielded;

  /// Whether a preparing reading may stay alive when the app hides (#756).
  bool get survivesBackground => keptAlive?.call() ?? false;

  /// The app's language, as a BCP 47 tag, for default voices.
  final String Function() locale;

  StreamSubscription<AudioPlaybackState>? _subscription;
  StreamSubscription<SpeechFocusChange>? _focusChanges;

  /// The sound the reading in progress holds.
  SpeechFocus? _held;

  /// Paused by another app's sound, not by the user: it goes on after it.
  bool _yielded = false;

  /// A reading waits for the device's answer about its sound.
  bool _asking = false;

  /// Paused before there was any audio (#667): nothing plays until it ends.
  Completer<void>? _hold;
  ReadAloudSettings _settings = const ReadAloudSettings();
  bool _loaded = false;
  String? _active;
  String? _activeText;
  // Whether the reading in progress is the device engine's, whatever the
  // settings say by now.
  bool _activeNative = false;

  // The player id of the reading in progress: its own for every reading, so
  // a late step of an older one never touches a newer one's audio.
  String? _playing;

  // An audio already playing when the reading started; it keeps playing
  // until the reading's audio takes the player.
  String? _foreign;
  int _revision = 0;
  ReadAloudPhase _phase = ReadAloudPhase.idle;
  int _generation = 0;
  SpeechCancel? _cancel;
  bool _disposed = false;
  final _cache = <String, SpeechAudio>{};
  int _cachedBytes = 0;

  ReadAloudSettings get settings => _settings;
  bool get loaded => _loaded;

  /// The message being read, if any.
  String? get active => _active;
  ReadAloudPhase get phase => _phase;

  ReadAloudPhase phaseOf(String key) =>
      key == _active ? _phase : ReadAloudPhase.idle;

  /// Whether the device's engine can speak here.
  bool get nativeAvailable => native?.available ?? false;

  /// The native bridge finished starting: [providers] may now list it.
  void nativeChanged() {
    if (!_disposed) notifyListeners();
  }

  /// Whether the chosen provider can run on this device at all.
  bool get providerAvailable => _settings.provider == SpeechProvider.system
      ? nativeAvailable
      : synthesizer(_settings.provider) != null;

  /// Whether messages offer Read aloud.
  bool get offered => _settings.enabled && providerAvailable;

  /// The providers this device can use, in their order.
  List<SpeechProvider> get providers => [
    for (final provider in SpeechProvider.values)
      if (provider == SpeechProvider.system
          ? nativeAvailable
          : synthesizer(provider) != null)
        provider,
  ];

  /// Opens native speech settings when the device engine offers a destination.
  Future<bool> openNativeSettings() async =>
      await native?.openSettings() ?? false;

  /// The chosen provider's voices; empty where it lists none.
  Future<List<SpeechVoice>> voices() async {
    final settings = _settings;
    if (settings.provider == SpeechProvider.system) {
      return await native?.voices() ?? const [];
    }
    final synth = synthesizer(settings.provider);
    if (synth == null) return const [];
    return synth.voices(await _question(settings));
  }

  /// The chosen provider's models; empty where it lists none.
  Future<List<({String id, String label})>> models() async {
    final settings = _settings;
    final synth = synthesizer(settings.provider);
    return synth is SpeechModelLister
        ? await (synth as SpeechModelLister).models(await _question(settings))
        : const [];
  }

  /// What the chosen provider's model takes; null when it does not say.
  Future<SpeechModelTraits?> modelTraits() async {
    final settings = _settings;
    final synth = synthesizer(settings.provider);
    return synth is SpeechModelLister
        ? (synth as SpeechModelLister).traits(
            SpeechRequest(text: '', settings: settings, locale: locale()),
          )
        : null;
  }

  /// A request that reads nothing, for what a service lists.
  Future<SpeechRequest> _question(ReadAloudSettings settings) async =>
      SpeechRequest(
        text: '',
        settings: settings,
        locale: locale(),
        apiKey: await _key(settings),
      );

  Future<void> load() async {
    if (_disposed) return;
    Object? raw;
    try {
      raw = await _metadata?.read(settingsKey);
    } on Object {
      // Unreadable choices leave the defaults; the app still opens.
      raw = null;
    }
    final stored = ReadAloudSettings.decode(raw is String ? raw : null);
    if (_disposed) return;
    if (stored != null) _settings = _saved = stored;
    _loaded = true;
    notifyListeners();
  }

  Future<void> update(ReadAloudSettings next) async {
    if (_disposed || next == _settings) return;
    final previous = _settings;
    _settings = next;
    final revision = ++_revision;
    // What reads now no longer matches the choice.
    if (previous.provider != next.provider ||
        previous.voice != next.voice ||
        previous.model != next.model ||
        previous.instructions != next.instructions ||
        previous.baseUrl != next.baseUrl ||
        !next.enabled) {
      await stop();
    }
    if (_disposed) return;
    notifyListeners();
    // A later choice made while this one stopped the reading is stored
    // instead: an older one never overwrites it.
    if (revision != _revision) return;
    await _queue.exclusive(settingsKey, _save);
  }

  final _queue = KeySerialExecutor();

  /// What this tab last read or stored: a save takes only what changed since
  /// to what is stored by then, which another tab may have written (#788).
  ReadAloudSettings _saved = const ReadAloudSettings();

  Future<void> _save() async {
    final metadata = _metadata;
    if (metadata == null) return;
    final own = _settings;
    final raw = await metadata.read(settingsKey);
    final Object? stored;
    try {
      stored = raw == null ? own.toJson() : jsonDecode(raw as String);
    } on Object {
      return;
    }
    // Nobody here can read it, or a newer version wrote it.
    if (stored is! Map<String, Object?> || (stored['v'] ?? 1) != 1) return;
    final (before, after) = (_saved.toJson(), own.toJson());
    // These belong to the service they were chosen for.
    const ofService = {'provider', 'voice', 'model', 'baseUrl', 'instructions'};
    if (stored['provider'] != after['provider'] &&
        ofService.any((field) => before[field] != after[field])) {
      for (final field in ofService) {
        before.remove(field);
        stored.remove(field);
      }
    }
    final next = jsonEncode(withChangedFields(stored, before, after));
    await metadata.write(settingsKey, next);
    _saved = own;
    final merged = ReadAloudSettings.decode(next);
    if (_disposed || merged == null || own != _settings || merged == own) {
      return;
    }
    _settings = _saved = merged;
    notifyListeners();
  }

  /// Reads [text] as message [key]; a reading of another message stops
  /// first. Resolves with the failure, if any. With [tail], a text longer
  /// than the service reads is cut at a sentence and ends with it.
  Future<SpeechFailure?> read(
    String key,
    String text, {
    bool resume = false,
    String? tail,
  }) async {
    var speech = resume ? text : speakableText(text);
    if (speech.isEmpty) return SpeechFailure.noAudio;
    if (speechLongest[_settings.provider] case final limit? when tail != null) {
      speech = fitSpeech(speech, limit, tail);
    }
    // This reading is the current one at once: a stop or another reading
    // from here on supersedes it, whatever it still awaits.
    final previous = _playing;
    final previousNative = _activeNative && _active != null;
    final generation = ++_generation;
    _cancel?.cancel();
    _endHold();
    _yielded = false;
    final cancel = _cancel = SpeechCancel();
    _backgroundFailed = false;
    _resumingLoaded = false;
    _resumeSeq++;
    final settings = _settings;
    final id = _playing = 'read-aloud:$key#$generation';
    final before = player?.current;
    _foreign =
        before?.activeId != null &&
            !before!.activeId!.startsWith('read-aloud:') &&
            (before.status == AudioPlaybackStatus.playing ||
                before.status == AudioPlaybackStatus.loading)
        ? before.activeId
        : null;
    _active = key;
    _activeText = speech;
    _activeNative = settings.provider == SpeechProvider.system;
    bool current() =>
        generation == _generation && !cancel.cancelled && !_disposed;
    // Stop any playing card audio BEFORE requesting focus for device TTS so
    // stopping the old player never abandons the newly acquired focus (#756).
    final stopForeignBeforeFocus =
        settings.provider == SpeechProvider.system && _foreign != null;
    if (stopForeignBeforeFocus) {
      final foreign = _foreign;
      _foreign = null;
      await player?.stop(id: foreign);
      if (!current()) return null;
    }
    // Asked before showing preparing or starting the foreground service:
    // a visible call-refused retry never flickers or churns the service.
    final sound = focus?.call();
    var refused = false;
    if (sound != null) {
      _asking = true;
      refused = !await _take(sound);
      if (generation == _generation) _asking = false;
    }
    if (!current()) return null;
    if (refused) {
      if (resume) {
        _set(ReadAloudPhase.paused);
      } else {
        await _silence(previous, native: previousNative);
        if (current()) _reset();
      }
      return SpeechFailure.busy;
    }
    // Announce preparing before synthesis, key reads, or TTS init so Android
    // promotes the foreground service before any slow async work (#756).
    _set(ReadAloudPhase.preparing);
    String? cacheKey;
    try {
      await _silence(previous, native: previousNative);
      if (!current()) return null;
      if (settings.provider == SpeechProvider.system) {
        final engine = native;
        if (engine == null || !engine.available) {
          throw const SpeechException(SpeechFailure.unavailable);
        }
        if (!await _released(current)) return null;
        if (_foreign != null) {
          final foreign = _foreign;
          _foreign = null;
          await player?.stop(id: foreign);
          if (!current()) return null;
        }
        _set(ReadAloudPhase.playing);
        await engine.speak(
          speech,
          voice: settings.voice,
          language: locale(),
          rate: settings.rate,
          pitch: settings.pitch,
          resume: resume,
        );
        // Ended, unless paused or replaced meanwhile.
        if (generation == _generation && _phase == ReadAloudPhase.playing) {
          _reset();
        }
        return null;
      }
      final synth = synthesizer(settings.provider);
      final output = player;
      if (synth == null || output == null || !output.supported) {
        throw const SpeechException(SpeechFailure.unavailable);
      }
      final language = locale();
      cacheKey = _cacheKey(key, speech, settings, language);
      var audio = _cache[cacheKey];
      if (audio == null) {
        final apiKey = await _key(settings);
        // Stopped meanwhile: no text leaves the device.
        if (!current()) return null;
        audio = await synth.synthesize(
          SpeechRequest(
            text: speech,
            settings: settings,
            locale: language,
            apiKey: apiKey,
            tail: tail,
          ),
          cancel,
        );
        // Only the current reading's audio is kept.
        if (!current()) return null;
      }
      _remember(cacheKey, audio);
      if (!await _released(current)) return null;
      await output.togglePlay(
        id: id,
        bytes: audio.bytes,
        mimeType: audio.mimeType,
        focusHeld: sound != null,
      );
      if (!current()) {
        // Stopped or replaced while the player started: this audio goes,
        // and only this one.
        await output.stop(id: id);
        return null;
      }
      final state = output.current;
      if (state.activeId == id && state.status == AudioPlaybackStatus.error) {
        // Audio that cannot play is made again next time.
        _forget(cacheKey);
        _reset();
        return SpeechFailure.unavailable;
      }
      if (state.activeId != id) {
        // The player never took this audio.
        _reset();
        return SpeechFailure.unavailable;
      }
      if ((sound != null || output.tracksHidden) &&
          !await _begins(output, id) &&
          current()) {
        // Android may report a player that makes no sound as playing.
        await output.stop(id: id);
        if (current()) _reset();
        return SpeechFailure.unavailable;
      }
      return null;
    } on SpeechException catch (error) {
      // A reading stopped or replaced on purpose reports nothing.
      if (!current()) return null;
      _reset();
      return error.failure;
    } on Object {
      if (!current()) return null;
      _reset();
      return SpeechFailure.unavailable;
    }
  }

  /// Asks for [sound], and follows what other apps do to it.
  Future<bool> _take(SpeechFocus sound) async {
    if (!identical(_held, sound)) {
      unawaited(_focusChanges?.cancel());
      _focusChanges = sound.changes.listen(_soundChanged);
      _held = sound;
    }
    return sound.take();
  }

  void _soundChanged(SpeechFocusChange change) {
    switch (change) {
      case SpeechFocusChange.lost:
        if (_phase != ReadAloudPhase.playing &&
            _phase != ReadAloudPhase.preparing) {
          return;
        }
        unawaited(_pause());
        _yielded = true;
      case SpeechFocusChange.lostPermanent:
        if (_phase != ReadAloudPhase.playing &&
            _phase != ReadAloudPhase.preparing) {
          return;
        }
        unawaited(_pause());
        _yielded = false;
      case SpeechFocusChange.regained:
        if (_yielded && _phase == ReadAloudPhase.paused) unawaited(resume());
    }
  }

  /// Waits for quiet, and while the reading is paused before it had any audio,
  /// also by a pause that came during the first wait; false when
  /// it was stopped or replaced meanwhile.
  Future<bool> _released(bool Function() current) async {
    await quieten?.call();
    while (_hold != null && current()) {
      await _hold!.future;
    }
    return current();
  }

  void _endHold() {
    final hold = _hold;
    _hold = null;
    hold?.complete();
  }

  /// Whether audio [id] moves on from its start; true too once it is no
  /// longer the reading's to judge: paused, ended or replaced.
  Future<bool> _begins(AudioPlaybackPort output, String id) async {
    bool begun(AudioPlaybackState state) =>
        state.activeId != id ||
        state.position > Duration.zero ||
        (state.status != AudioPlaybackStatus.playing &&
            state.status != AudioPlaybackStatus.loading);
    if (begun(output.current)) return true;
    if (_backgroundFailed) return false;
    final done = Completer<bool>();
    void abort() {
      if (!done.isCompleted) done.complete(false);
    }

    _abortBegins = abort;
    final updates = output.updates.listen((state) {
      if (begun(state) && !done.isCompleted) done.complete(true);
    });
    final timer = Timer(_startWait, () {
      if (_backgroundFailed) {
        abort();
        return;
      }
      // On frame-bound updaters an app out of sight draws no frame, so the
      // position stops updating; Android uses TimerPositionUpdater instead.
      final seen = SchedulerBinding.instance.framesEnabled;
      final fallback = output.tracksHidden ? false : !seen;
      if (!done.isCompleted) done.complete(fallback);
    });
    final result = await done.future;
    if (identical(_abortBegins, abort)) _abortBegins = null;
    timer.cancel();
    unawaited(updates.cancel());
    return result;
  }

  /// Silences the reading whose player id is [id], once another took its
  /// place.
  Future<void> _silence(String? id, {required bool native}) async {
    if (native) {
      await this.native?.stop();
    } else if (id != null) {
      await player?.stop(id: id);
    }
  }

  /// The saved key of [settings]' service at its address; none for a
  /// service that takes no key, whose reading never waits on storage.
  Future<String?> _key(ReadAloudSettings settings) async {
    if (!settings.provider.keyed) return null;
    try {
      return await keys.read(
        speechKeyScope(settings.provider, settings.baseUrl),
      );
    } on Object {
      // Unreadable storage fails closed so text never leaves without auth.
      throw const SpeechException(SpeechFailure.unavailable);
    }
  }

  /// Pauses the reading; one still being prepared then waits for [resume]
  /// with its audio ready (#667).
  Future<void> pause() async {
    await _pause();
    // The user's pause has no end in sight: other audio comes back to its
    // level, and [resume] asks for the sound again.
    if (_phase == ReadAloudPhase.paused && !_yielded) await _held?.release();
  }

  Future<void> _pause() async {
    _yielded = false;
    _resumeSeq++;
    final key = _active;
    if (_resumingLoaded) {
      // Pausing a pending resume of already-loaded cloud audio must not
      // create a synthesis _hold, or the next resume would clear it and stall.
      _resumingLoaded = false;
      _set(ReadAloudPhase.paused);
      return;
    }
    if (key != null && _phase == ReadAloudPhase.preparing) {
      _hold ??= Completer<void>();
      _set(ReadAloudPhase.paused);
      return;
    }
    if (key == null || _phase != ReadAloudPhase.playing) return;
    if (_activeNative) {
      _set(ReadAloudPhase.paused);
      await native?.stop();
      return;
    }
    await _toggle(AudioPlaybackStatus.playing);
  }

  /// Pauses or resumes the reading's own audio, when it is in [from].
  Future<void> _toggle(AudioPlaybackStatus from) async {
    final output = player;
    final id = _playing;
    final state = output?.current;
    if (output == null ||
        id == null ||
        state?.activeId != id ||
        state?.status != from) {
      return;
    }
    await output.togglePlay(
      id: id,
      bytes: Uint8List(0),
      mimeType: 'audio/mpeg',
      focusHeld: _held != null,
    );
  }

  Future<SpeechFailure?> resume() async {
    final key = _active;
    if (key == null || _phase != ReadAloudPhase.paused) return null;
    _yielded = false;
    final generation = _generation;
    final seq = ++_resumeSeq;
    final hadHold = _hold != null;
    if (_held case final sound? when hadHold || !_activeNative) {
      // Promote Android's foreground service before asking for audio focus.
      _resumingLoaded = !hadHold && !_activeNative;
      _set(ReadAloudPhase.preparing);
      final taken = await _take(sound);
      if (seq == _resumeSeq) _resumingLoaded = false;
      if (generation != _generation || seq != _resumeSeq) return null;
      if (!taken) {
        _set(ReadAloudPhase.paused);
        return SpeechFailure.busy;
      }
    }
    if (_hold != null) {
      _set(ReadAloudPhase.preparing);
      _endHold();
      return null;
    }
    if (_activeNative) {
      // The engine continues from the sentence it stopped at.
      return read(key, _activeText ?? '', resume: true);
    }
    final id = _playing;
    await _toggle(AudioPlaybackStatus.paused);
    // A player that cannot take it back says so, as when it cannot start.
    final now = player?.current;
    if (id != null &&
        now?.activeId == id &&
        now?.status == AudioPlaybackStatus.error) {
      return SpeechFailure.unavailable;
    }
    return null;
  }

  Future<void> stop() async {
    if (_disposed) return;
    final key = _active;
    _generation++;
    _cancel?.cancel();
    _cancel = null;
    if (key == null) return;
    final wasNative = _activeNative;
    final id = _playing;
    _reset();
    await _silence(id, native: wasNative);
  }

  /// Stops the reading of a message whose key [test] matches, as when its
  /// session closes or a prompt is sent there.
  Future<void> stopWhere(bool Function(String key) test) async {
    final key = _active;
    if (key != null && test(key)) await stop();
  }

  void _playerChanged(AudioPlaybackState state) {
    final id = _playing;
    if (_active == null || id == null) return;
    // Paused before its audio reached the player, it is still prepared.
    final preparing =
        _phase == ReadAloudPhase.preparing || _hold != null || _asking;
    if (_activeNative) {
      final other =
          state.activeId != null &&
          !state.activeId!.startsWith('read-aloud:') &&
          (state.status == AudioPlaybackStatus.loading ||
              state.status == AudioPlaybackStatus.playing);
      // Native speech bypasses the shared player, but it follows the same
      // interruption policy: an attachment never plays over it.
      if (other) unawaited(stop());
      return;
    }
    // An attachment that was playing as the reading started and then paused,
    // stopped or gave way loses its pass: starting it again claims the
    // player.
    if (_foreign != null &&
        (state.activeId != _foreign ||
            (state.status != AudioPlaybackStatus.playing &&
                state.status != AudioPlaybackStatus.loading))) {
      _foreign = null;
    }
    if (state.activeId != id) {
      final other =
          state.activeId != null &&
          !state.activeId!.startsWith('read-aloud:') &&
          state.activeId != _foreign &&
          (state.status == AudioPlaybackStatus.loading ||
              state.status == AudioPlaybackStatus.playing);
      if (!preparing) {
        // Another audio took the player, or ours ended.
        _reset();
      } else if (other) {
        // Another audio started while this one was prepared: it keeps the
        // player, and this reading ends unheard.
        _generation++;
        _cancel?.cancel();
        _cancel = null;
        _reset();
      }
      return;
    }
    switch (state.status) {
      case AudioPlaybackStatus.playing:
        if (_hold != null) {
          // Paused while the player started: its audio waits as any other.
          _endHold();
          unawaited(_toggle(AudioPlaybackStatus.playing));
          return;
        }
        _set(ReadAloudPhase.playing);
      case AudioPlaybackStatus.paused:
        // The player rests at the end of an audio that played through.
        final ended =
            state.completed ||
            (state.duration > Duration.zero &&
                state.position >= state.duration);
        if (ended) {
          _reset();
        } else {
          _set(ReadAloudPhase.paused);
        }
      case AudioPlaybackStatus.idle:
        if (!preparing) _reset();
      case AudioPlaybackStatus.error:
        _reset();
      case AudioPlaybackStatus.loading:
        break;
    }
  }

  String _cacheKey(
    String key,
    String text,
    ReadAloudSettings settings,
    String language,
  ) => jsonEncode([
    key,
    text,
    language,
    settings.provider.name,
    settings.voice,
    settings.rate,
    settings.model,
    settings.baseUrl,
    settings.instructions,
  ]);

  void _remember(String key, SpeechAudio audio) {
    // Most recent last; an entry replaced counts once.
    _forget(key);
    _cache[key] = audio;
    _cachedBytes += audio.bytes.length;
    while (_cache.length > _cacheEntries || _cachedBytes > _cacheBytes) {
      final oldest = _cache.keys.first;
      _cachedBytes -= _cache.remove(oldest)!.bytes.length;
    }
  }

  void _forget(String key) {
    final old = _cache.remove(key);
    if (old != null) _cachedBytes -= old.bytes.length;
  }

  void _reset() {
    _endHold();
    _asking = false;
    _yielded = false;
    _backgroundFailed = false;
    _abortBegins = null;
    _resumingLoaded = false;
    _resumeSeq++;
    if (_held case final sound?) {
      _held = null;
      unawaited(_focusChanges?.cancel());
      _focusChanges = null;
      unawaited(sound.release());
    }
    _active = null;
    _activeText = null;
    _activeNative = false;
    _playing = null;
    _foreign = null;
    _set(ReadAloudPhase.idle);
  }

  void _set(ReadAloudPhase phase) {
    if (_phase == phase || _disposed) {
      _phase = phase;
      return;
    }
    _phase = phase;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    _cancel?.cancel();
    _endHold();
    unawaited(_subscription?.cancel());
    unawaited(_focusChanges?.cancel());
    unawaited(_held?.release());
    if (_active != null && _activeNative) {
      unawaited(native?.stop());
    }
    _cache.clear();
    super.dispose();
  }
}
