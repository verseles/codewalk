import 'dart:convert';
import 'dart:typed_data';

import '../../shared/voice/nvidia_tts_models.dart';
import '../../shared/voice/read_aloud.dart';
import 'nvidia_grpc_io.dart';
import 'wav_header.dart';

/// Chatterbox Multilingual as NVIDIA hosts it (#733): Riva's
/// `RivaSpeechSynthesis` over gRPC, the only way its page documents.
final class NvidiaTts {
  NvidiaTts({NvidiaConnect? connect})
    : _grpc = connect == null ? const NvidiaGrpc() : NvidiaGrpc(connect);

  final NvidiaGrpc _grpc;

  static final _address = Uri.parse('https://grpc.nvcf.nvidia.com');
  static const _service = '/nvidia.riva.tts.RivaSpeechSynthesis';
  static const _total = Duration(seconds: 90);
  static const _listing = Duration(seconds: 30);
  static const _maxAnswer = 16 * 1024 * 1024;

  static final _spoken = RegExp(r'[\p{L}\p{N}]', unicode: true);

  /// The rate its page's example asks for.
  static const _rate = 44100;

  /// Reads the text a piece at a time, joined in one audio.
  Future<SpeechAudio> synthesize(
    SpeechRequest request,
    SpeechCancel cancel,
  ) async {
    final voice = switch (request.settings.voice) {
      // One its list names is sent as it is, whatever its name.
      final chosen? when !nvidiaMagpie.owns(chosen) => chosen,
      _ => _voiceFor(request.locale),
    };
    final language =
        nvidiaVoiceLocale(voice) ??
        nvidiaVoiceLocale(_voiceFor(request.locale))!;
    // One deadline for all the pieces.
    final spent = Stopwatch()..start();
    final audio = BytesBuilder(copy: false);
    for (final piece in speechPieces(request.text)) {
      final left = _total - spent.elapsed;
      if (left <= Duration.zero) {
        throw const SpeechException(SpeechFailure.offline, 'timeout');
      }
      final samples = await _ask(
        'Synthesize',
        [
          ...protoField(1, utf8.encode(piece)),
          ...protoField(2, utf8.encode(language)),
          0x18, 1, // encoding: LINEAR_PCM
          0x20, ...protoVarint(_rate), // sample_rate_hz
          ...protoField(5, utf8.encode(voice)),
        ],
        request.apiKey!,
        cancel,
        left,
        (answer) =>
            protoFields(grpcMessage(answer), 1).firstOrNull ?? Uint8List(0),
      );
      // Words are never skipped in silence; a lone mark may have no sound.
      if (samples.isEmpty && _spoken.hasMatch(piece)) {
        throw const SpeechException(SpeechFailure.noAudio);
      }
      audio.add(samples);
    }
    final samples = audio.takeBytes();
    if (samples.isEmpty) throw const SpeechException(SpeechFailure.noAudio);
    return SpeechAudio(
      (BytesBuilder(copy: false)
            ..add(wavHeader(samples.length, sampleRate: _rate))
            ..add(samples))
          .takeBytes(),
      'audio/wav',
    );
  }

  /// The voices the service lists, named as NVIDIA's own client does.
  Future<List<SpeechVoice>> voices(String key) => _ask(
    'GetRivaSynthesisConfig',
    const [],
    key,
    SpeechCancel(),
    _listing,
    (answer) => [
      for (final model in protoFields(grpcMessage(answer), 1))
        ..._named({
          for (final entry in protoFields(model, 2))
            _text(entry, 1): _text(entry, 2),
        }),
    ],
  );

  static Iterable<SpeechVoice> _named(Map<String, String> parameters) sync* {
    final name = parameters['voice_name'] ?? '';
    if (name.isEmpty) return;
    final subs = [
      for (final part in (parameters['subvoices'] ?? '').split(','))
        if (part.split(':').first.trim() case final sub when sub.isNotEmpty)
          '$name.$sub',
    ];
    for (final id in subs.isEmpty ? [name] : subs) {
      yield SpeechVoice(id: id, label: id, locale: nvidiaVoiceLocale(id));
    }
  }

  static String _text(Uint8List message, int field) =>
      utf8.decode(protoFields(message, field).firstOrNull ?? const []);

  static String _voiceFor(String locale) {
    final language = '${locale.split('-').first.toLowerCase()}-';
    final spoken = nvidiaChatterboxLocales.firstWhere(
      (l) => l.startsWith(language),
      orElse: () => 'en-US',
    );
    return '${nvidiaChatterbox.prefix}$spoken.Male';
  }

  Future<T> _ask<T>(
    String method,
    List<int> message,
    String key,
    SpeechCancel cancel,
    Duration total,
    T Function(Uint8List answer) read,
  ) => _grpc.call(
    Uint8List.fromList(message),
    address: _address,
    path: '$_service/$method',
    function: nvidiaChatterbox.function,
    key: key,
    cancel: cancel,
    total: total,
    maxAnswer: _maxAnswer,
    httpFailure: nvidiaHttpFailure,
    failure: _failure,
    read: read,
  );

  static SpeechFailure _failure(int? status) => switch (status) {
    // UNAUTHENTICATED.
    16 => SpeechFailure.unauthorized,
    // NOT_FOUND and PERMISSION_DENIED, the latter for a wrong key too.
    5 || 7 => SpeechFailure.noAccess,
    // RESOURCE_EXHAUSTED.
    8 => SpeechFailure.rateLimited,
    // UNKNOWN, DEADLINE_EXCEEDED, INTERNAL, UNAVAILABLE, DATA_LOSS or an
    // answer cut before its status: the service's trouble, not a refusal.
    null || 2 || 4 || 13 || 14 || 15 => SpeechFailure.offline,
    _ => SpeechFailure.rejected,
  };
}

/// What an HTTP refusal of a function NVIDIA hosts means. It answers 403 to
/// an account without the function and, as seen on 2026-12-26, to a key it
/// does not know; 401 only to none at all.
SpeechFailure nvidiaHttpFailure(int? status) => switch (status) {
  401 => SpeechFailure.unauthorized,
  403 || 404 => SpeechFailure.noAccess,
  413 => SpeechFailure.tooLong,
  429 => SpeechFailure.rateLimited,
  // The service's trouble, not a refusal.
  null || >= 500 => SpeechFailure.offline,
  _ => SpeechFailure.rejected,
};

final _pause = RegExp(r'[.!?;:,](?=\s)|[…。！？；，、]|\n');

/// [text] in the pieces Chatterbox reads whole: it refuses over 500
/// characters, and its page recommends some 15 seconds of audio at a time,
/// about 240 letters, or 60 characters of Chinese, Japanese or Korean. Each
/// ends at a sentence, else at a pause or a word.
List<String> speechPieces(String text) {
  final pieces = <String>[];
  var rest = text.trim();
  while (rest.isNotEmpty) {
    var weight = 0;
    var end = 0;
    for (final rune in rest.runes) {
      weight += rune >= 0x1100 && rune <= 0x11ff || rune >= 0x2e80 ? 4 : 1;
      if (weight > 240) break;
      end += rune > 0xffff ? 2 : 1;
    }
    if (end < rest.length) {
      final head = rest.substring(0, end);
      final pauses = _pause.allMatches(head);
      final sentence = pauses
          .where((m) => !';:,；，、'.contains(m[0]!))
          .lastOrNull;
      final cut =
          (sentence ?? pauses.lastOrNull)?.end ??
          head.lastIndexOf(RegExp(r'\s'));
      if (cut > 0) end = cut;
    }
    final piece = rest.substring(0, end).trim();
    if (piece.isNotEmpty) pieces.add(piece);
    rest = rest.substring(end).trim();
  }
  return pieces;
}
