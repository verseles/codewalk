import 'dart:async';
import 'dart:math';

import 'package:flutter/services.dart';

import '../../shared/voice/read_aloud.dart';

const String kSpeechChannelName = 'com.verseles.codewalk/v2-speech';

/// The device's own speech engine over [kSpeechChannelName] (#554). The
/// bridge exists only where the app ships one (Android today); elsewhere the
/// channel has no handler and [available] stays false, so the feature never
/// asks which platform it runs on.
final class MethodChannelNativeSpeech implements NativeSpeechEngine {
  MethodChannelNativeSpeech({
    MethodChannel channel = const MethodChannel(kSpeechChannelName),
    void Function()? onAvailable,
  }) : _channel = channel,
       _onAvailable = onAvailable {
    unawaited(_init());
  }

  final MethodChannel _channel;
  final void Function()? _onAvailable;
  Future<void>? _starting;
  bool _available = false;
  bool _unsupported = false;
  DateTime? _retryAfter;
  int _generation = 0;
  int _stopEpoch = 0;

  // The last message spoken, split into sentences, and the sentence it
  // stopped at, so Resume continues there instead of from the start.
  String? _text;
  List<String> _sentences = const [];
  int _index = 0;

  @override
  bool get available {
    final retry = _retryAfter;
    if (!_available &&
        !_unsupported &&
        _starting == null &&
        (retry == null || DateTime.now().isAfter(retry))) {
      unawaited(_init());
    }
    return _available;
  }

  Future<void> _init() {
    final running = _starting;
    if (running != null) return running;
    return _starting = _start().whenComplete(() => _starting = null);
  }

  Future<void> _start() async {
    try {
      _available = await _channel.invokeMethod<bool>('init') ?? false;
      _retryAfter = _available
          ? null
          : DateTime.now().add(const Duration(seconds: 30));
    } on MissingPluginException {
      _available = false;
      _unsupported = true;
    } on PlatformException {
      _available = false;
      _retryAfter = DateTime.now().add(const Duration(seconds: 30));
    }
    if (_available) _onAvailable?.call();
  }

  Future<void> _ensureAvailable() async {
    if (!_available && !_unsupported) await _init();
  }

  @override
  Future<List<SpeechVoice>> voices() async {
    await _ensureAvailable();
    if (!_available) return const [];
    try {
      final raw = await _channel.invokeListMethod<Object?>('voices') ?? [];
      return [
        for (final item in raw)
          if (item is Map && item['id'] is String)
            SpeechVoice(
              id: item['id'] as String,
              label: (item['label'] as String?) ?? item['id'] as String,
              locale: item['locale'] as String?,
            ),
      ];
    } on PlatformException {
      _available = false;
      return const [];
    }
  }

  @override
  Future<bool> openSettings() async {
    try {
      return await _channel.invokeMethod<bool>('openSettings') ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  @override
  Future<void> speak(
    String text, {
    String? voice,
    String? language,
    required double rate,
    required double pitch,
    bool resume = false,
  }) async {
    final stopEpoch = _stopEpoch;
    await _ensureAvailable();
    if (stopEpoch != _stopEpoch) return;
    if (!_available) throw const SpeechException(SpeechFailure.unavailable);
    final generation = ++_generation;
    if (!resume || text != _text) {
      _text = text;
      _sentences = splitSentences(text);
      _index = 0;
    }
    try {
      final result = await _channel.invokeMapMethod<String, Object?>('speak', {
        'sentences': _sentences,
        'from': _index,
        'voice': voice,
        'language': language,
        'rate': engineRate(rate),
        'pitch': pitch.clamp(0.5, 2.0),
      });
      if (generation != _generation) return;
      final ended = result?['ended'] == true;
      final index = result?['index'];
      // A finished message starts over next time; a stopped one resumes at
      // the sentence that was being spoken. An older call never moves it.
      _index = ended ? 0 : (index is int ? index : _index);
    } on PlatformException catch (error) {
      if (generation != _generation) return;
      _available = error.code != 'unavailable';
      if (error.details is int) _index = error.details as int;
      throw SpeechException(switch (error.code) {
        'network' => SpeechFailure.offline,
        'noVoice' => SpeechFailure.notConfigured,
        _ => SpeechFailure.unavailable,
      }, error.code);
    } on MissingPluginException {
      if (generation != _generation) return;
      _available = false;
      throw const SpeechException(SpeechFailure.unavailable);
    }
  }

  @override
  Future<void> stop() async {
    _stopEpoch++;
    // Only a newer speak supersedes a result. Pause keeps the active call's
    // stopped index so Resume continues at that sentence.
    try {
      await _channel.invokeMethod<void>('stop');
    } on PlatformException {
      // Already silent.
    } on MissingPluginException {
      // No engine: nothing to stop.
    }
  }
}

/// Read-aloud speed (0..1, 0.5 normal) as the engine's speech rate
/// (0.5..2.0, 1.0 normal), on the curve readAloudSpeed labels.
double engineRate(double rate) => 0.5 * pow(4, rate.clamp(0.0, 1.0));

final _sentenceEnd = RegExp(r'(?<=[.!?])\s+|(?<=[…。！？])|\n+');
const _maxSpeechPartUnits = 3500;

/// [text] in sentences, each spoken as its own utterance. CJK terminators
/// need no following space, and no part exceeds Android's speech input limit.
List<String> splitSentences(String text) => [
  for (final part in text.split(_sentenceEnd))
    if (part.trim().isNotEmpty) ..._speechParts(part.trim()),
];

List<String> _speechParts(String text) {
  final parts = <String>[];
  var current = <int>[];
  var units = 0;
  for (final rune in text.runes) {
    final size = rune > 0xFFFF ? 2 : 1;
    if (units + size > _maxSpeechPartUnits) {
      parts.add(String.fromCharCodes(current));
      current = <int>[];
      units = 0;
    }
    current.add(rune);
    units += size;
  }
  if (current.isNotEmpty) parts.add(String.fromCharCodes(current));
  return parts;
}
