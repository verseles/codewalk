import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import '../../shared/voice/api_stt.dart';
import '../../shared/voice/read_aloud.dart';
import 'nvidia_grpc_io.dart';

export 'nvidia_grpc_io.dart' show grpcFrame;

/// NVIDIA's hosted models: one unary gRPC call to Riva's
/// `RivaSpeechRecognition/Recognize` (#639, ADR-071).
final class NvidiaAsr {
  NvidiaAsr({@visibleForTesting NvidiaConnect? connect})
    : _grpc = connect == null ? const NvidiaGrpc() : NvidiaGrpc(connect);

  final NvidiaGrpc _grpc;

  static const _path = '/nvidia.riva.asr.RivaSpeechRecognition/Recognize';
  static const _total = Duration(seconds: 60);
  static const _maxAnswer = 1024 * 1024;

  /// The words of mono 16 kHz s16le [pcm].
  Future<String> transcribe(
    Uint8List pcm, {
    required Uri address,
    required String key,
    required String model,
    required SpeechCancel cancel,
  }) async {
    final chosen = nvidiaSttModels.where((m) => m.id == model).firstOrNull;
    if (chosen == null) {
      throw const SpeechException(SpeechFailure.notConfigured, 'model');
    }
    return _grpc.call(
      recognizeRequest(pcm, language: chosen.language),
      address: address,
      path: _path,
      function: chosen.function,
      key: key,
      cancel: cancel,
      total: _total,
      maxAnswer: _maxAnswer,
      httpFailure: _httpFailure,
      failure: _failure,
      read: recognizedText,
    );
  }

  static SpeechFailure _httpFailure(int? status) => switch (status) {
    401 || 403 => SpeechFailure.unauthorized,
    429 => SpeechFailure.rateLimited,
    null || >= 500 => SpeechFailure.unavailable,
    _ => SpeechFailure.rejected,
  };

  static SpeechFailure _failure(int? status) => switch (status) {
    // PERMISSION_DENIED and UNAUTHENTICATED.
    7 || 16 => SpeechFailure.unauthorized,
    // RESOURCE_EXHAUSTED.
    8 => SpeechFailure.rateLimited,
    // INVALID_ARGUMENT, NOT_FOUND and UNIMPLEMENTED.
    3 || 5 || 12 => SpeechFailure.rejected,
    _ => SpeechFailure.unavailable,
  };
}

/// `RecognizeRequest{config, audio}` for mono 16 kHz LINEAR_PCM.
@visibleForTesting
Uint8List recognizeRequest(Uint8List pcm, {required String language}) {
  final tag = utf8.encode(language);
  final config = BytesBuilder()
    ..add([0x08, 1]) // encoding: LINEAR_PCM
    ..add([0x10, ...protoVarint(16000)]) // sample_rate_hertz
    ..add([0x1a, ...protoVarint(tag.length), ...tag]) // language_code
    ..add([0x20, 1]) // max_alternatives
    ..add([0x38, 1]) // audio_channel_count
    ..add([0x58, 1]); // enable_automatic_punctuation
  final head = config.takeBytes();
  return (BytesBuilder(copy: false)
        ..add([0x0a, ...protoVarint(head.length), ...head])
        ..add([0x12, ...protoVarint(pcm.length)])
        ..add(pcm))
      .takeBytes();
}

/// The first alternative of each result in a framed `RecognizeResponse`;
/// throws [FormatException] for anything else.
@visibleForTesting
String recognizedText(Uint8List answer) => [
  for (final result in protoFields(grpcMessage(answer), 1))
    for (final best in protoFields(result, 1).take(1))
      for (final text in protoFields(best, 1).take(1)) utf8.decode(text).trim(),
].where((text) => text.isNotEmpty).join(' ');
