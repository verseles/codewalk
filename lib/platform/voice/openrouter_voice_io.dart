import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import '../../shared/voice/api_stt.dart';
import '../../shared/voice/read_aloud.dart';
import '../../shared/voice/speakable_text.dart' show fitSpeech;
import 'api_speech_dictation_io.dart' show wavHeader;
import 'cloud_speech_io.dart';

/// What OpenRouter says one of its speech models takes.
typedef _Model = ({
  String id,
  String name,
  List<String> voices,
  bool instructions,
  SpeechSpeeds? speed,
  List<String> formats,
  int? longest,
});

/// OpenRouter's speech models (#708). Its catalog is public and says what each
/// model takes, so a request carries only that; the key goes with the text
/// alone.
final class OpenRouterVoice {
  OpenRouterVoice({HttpClient Function()? http})
    : _http = http ?? HttpClient.new;

  final HttpClient Function() _http;
  Future<List<_Model>>? _catalog;

  static final _base = speechDefaultBase[SpeechProvider.openRouter]!;
  static const _total = Duration(seconds: 90);

  // Minutes of bare samples from the models with no compressed format.
  static const _maxAudio = 32 * 1024 * 1024;

  Future<SpeechAudio> synthesize(
    SpeechRequest request,
    SpeechCancel cancel,
  ) async {
    final settings = request.settings;
    // One deadline for the catalog and the reading.
    final spent = Stopwatch()..start();
    final model = await _unlessCancelled(_model(settings), cancel);
    if (model == null) {
      throw const SpeechException(SpeechFailure.rejected, 'model');
    }
    var text = request.text;
    if (model.longest case final longest? when text.runes.length > longest) {
      final tail = request.tail;
      if (tail == null || tail.runes.length > longest) {
        throw const SpeechException(SpeechFailure.tooLong);
      }
      text = fitSpeech(text, longest, tail);
    }
    final format = [
      'mp3',
      'wav',
      'pcm',
    ].firstWhere(model.formats.contains, orElse: () => 'mp3');
    String? type;
    final bytes = await CloudSpeech.send(
      _http(),
      'POST',
      CloudSpeech.endpoint(_base, '/audio/speech'),
      headers: {
        'authorization': 'Bearer ${request.apiKey}',
        'content-type': 'application/json',
      },
      body: utf8.encode(
        jsonEncode({
          'model': model.id,
          'input': text,
          // Most models with named voices have no default one.
          if (model.voices.isNotEmpty)
            'voice': model.voices.contains(settings.voice)
                ? settings.voice
                : _voiceFor(request.locale, model.voices),
          if (model.instructions) 'instructions': ?settings.instructions,
          'response_format': format,
          // Left out at the normal speed.
          if (model.speed case (
            :final min,
            :final max,
          ) when settings.rate != 0.5)
            'speed': (0.5 * pow(4, settings.rate)).clamp(min, max),
        }),
      ),
      cancel: cancel,
      total: _total - spent.elapsed,
      maxBytes: _maxAudio,
      onType: (value) => type = value,
    );
    if (format != 'pcm') {
      return SpeechAudio(bytes, format == 'wav' ? 'audio/wav' : 'audio/mpeg');
    }
    // Only HeyGen's voices, 44.1 kHz unless the answer says otherwise.
    final rate = RegExp(r'rate=(\d+)').firstMatch(type ?? '')?[1];
    return SpeechAudio(
      (BytesBuilder(copy: false)
            ..add(
              wavHeader(
                bytes.length,
                sampleRate: int.tryParse('$rate') ?? 44100,
              ),
            )
            ..add(bytes))
          .takeBytes(),
      'audio/wav',
    );
  }

  /// [answer], or a failure at once when the reading is stopped. The catalog
  /// goes on: others wait for it, and it carries no text nor key.
  static Future<T> _unlessCancelled<T>(Future<T> answer, SpeechCancel cancel) {
    final stopped = Completer<T>();
    final forget = cancel.onCancel(() {
      if (!stopped.isCompleted) {
        stopped.completeError(
          const SpeechException(SpeechFailure.unavailable, 'cancelled'),
        );
      }
    });
    return Future.any([answer, stopped.future]).whenComplete(forget);
  }

  /// The voice of [voices] named after [locale], its language or English, as
  /// in `pt-BR-Francisca`; else the first.
  static String _voiceFor(String locale, List<String> voices) {
    final wanted = locale.toLowerCase();
    for (final prefix in [wanted, '${wanted.split('-').first}-', 'en-']) {
      for (final voice in voices) {
        if (voice.toLowerCase().startsWith(prefix)) return voice;
      }
    }
    return voices.first;
  }

  Future<List<SpeechVoice>> voices(ReadAloudSettings settings) async => [
    for (final voice in (await _model(settings))?.voices ?? const <String>[])
      SpeechVoice(id: voice, label: voice),
  ];

  /// What the model of [settings] takes; null when it is no longer offered.
  Future<SpeechModelTraits?> traits(ReadAloudSettings settings) async =>
      switch (await _model(settings)) {
        final model? => (
          voices: model.voices.isNotEmpty,
          instructions: model.instructions,
          speed: model.speed,
        ),
        null => null,
      };

  /// The models that speak, the free ones first.
  Future<List<SttApiModel>> speaking() async =>
      _freeFirst([for (final m in await _load()) (id: m.id, label: m.name)]);

  /// The models that transcribe, the free ones first.
  Future<List<SttApiModel>> hearing() async => _freeFirst([
    for (final model in await _list('/models', const {
      'output_modalities': 'transcription',
    }))
      // The batch ones answer hours later.
      if (model case {'id': final String id} when !id.endsWith(':batch'))
        (id: id, label: model['name'] is String ? '${model['name']}' : id),
  ]);

  static List<SttApiModel> _freeFirst(List<SttApiModel> models) {
    int paid(SttApiModel m) => m.id.endsWith(':free') ? 0 : 1;
    return models..sort((a, b) {
      final order = paid(a).compareTo(paid(b));
      return order != 0
          ? order
          : a.label.toLowerCase().compareTo(b.label.toLowerCase());
    });
  }

  Future<_Model?> _model(ReadAloudSettings settings) async {
    final id = settings.model ?? speechDefaultModel[SpeechProvider.openRouter]!;
    return (await _load()).where((m) => m.id == id).firstOrNull;
  }

  /// The catalog, read once; a failure is not kept.
  Future<List<_Model>> _load() {
    final loading = _catalog ??= _read();
    return loading.onError<Object>((error, stack) {
      if (identical(_catalog, loading)) _catalog = null;
      Error.throwWithStackTrace(error, stack);
    });
  }

  Future<List<_Model>> _read() async {
    List<String> names(Object? value) => switch (value) {
      {'values': final List<Object?> values} => [...values.whereType<String>()],
      _ => const [],
    };
    final found = <_Model>[];
    for (final model in await _list('/audio/speech/models')) {
      final id = model['id'];
      if (id is! String) continue;
      var takes = const <Object?, Object?>{};
      if (model['output_modalities'] case final List<Object?> kinds) {
        for (final kind in kinds) {
          if (kind case {
            'type': 'speech',
            'supported_parameters': final Map<Object?, Object?> parameters,
          }) {
            takes = parameters;
          }
        }
      }
      int? longest;
      if (model['input_modalities'] case final List<Object?> kinds) {
        for (final kind in kinds) {
          if (kind case {'type': 'text', 'max_characters': final int most}) {
            longest = most;
          }
        }
      }
      found.add((
        id: id,
        name: model['name'] is String ? '${model['name']}' : id,
        voices: names(takes['voice']),
        instructions: takes['instructions'] != null,
        speed: switch (takes['speed']) {
          {'min': final num min, 'max': final num max} when min < max => (
            min: min.toDouble(),
            max: max.toDouble(),
          ),
          _ => null,
        },
        formats: names(takes['response_format']),
        longest: longest,
      ));
    }
    // An empty catalog is a fault of the service, asked for again.
    if (found.isEmpty) {
      throw const SpeechException(SpeechFailure.rejected, 'answer');
    }
    return found;
  }

  /// A public list, asked for without the key.
  Future<List<Map<Object?, Object?>>> _list(
    String path, [
    Map<String, String>? query,
  ]) async {
    final answer = await CloudSpeech.send(
      _http(),
      'GET',
      CloudSpeech.endpoint(_base, path).replace(queryParameters: query),
      headers: const {'accept': 'application/json'},
      cancel: SpeechCancel(),
    );
    try {
      if (jsonDecode(utf8.decode(answer)) case {
        'data': final List<Object?> data,
      }) {
        return [...data.whereType<Map<Object?, Object?>>()];
      }
    } on FormatException {
      // Something that is not the API answered.
    }
    throw const SpeechException(SpeechFailure.rejected, 'answer');
  }
}
