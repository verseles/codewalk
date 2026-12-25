import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:http2/http2.dart';

import '../../shared/voice/api_stt.dart';
import '../../shared/voice/read_aloud.dart';

/// NVIDIA's hosted models: one unary gRPC call to Riva's
/// `RivaSpeechRecognition/Recognize` (#639, ADR-071). The call needs three
/// messages, so they are written here rather than through a gRPC client.
final class NvidiaAsr {
  NvidiaAsr({
    @visibleForTesting
    Future<Socket> Function(String host, int port) connect = _secure,
  }) : _connect = connect;

  final Future<Socket> Function(String host, int port) _connect;

  static const _path = '/nvidia.riva.asr.RivaSpeechRecognition/Recognize';
  static const _total = Duration(seconds: 60);
  static const _maxAnswer = 1024 * 1024;

  static Future<Socket> _secure(String host, int port) async {
    final socket = await SecureSocket.connect(
      host,
      port,
      supportedProtocols: const ['h2'],
      timeout: const Duration(seconds: 10),
    );
    if (socket.selectedProtocol == 'h2') return socket;
    socket.destroy();
    throw const SpeechException(SpeechFailure.unavailable, 'h2');
  }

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
    Socket? socket;
    ClientTransportConnection? connection;
    // A cancel drops the connection at once, also one still opening.
    final stopped = Completer<Never>()..future.ignore();
    final forget = cancel.onCancel(() {
      socket?.destroy();
      if (!stopped.isCompleted) {
        stopped.completeError(
          const SpeechException(SpeechFailure.unavailable, 'cancelled'),
        );
      }
    });
    Future<String> exchange() async {
      final opened = await _connect(address.host, address.port);
      socket = opened;
      if (cancel.cancelled) {
        opened.destroy();
        throw const SpeechException(SpeechFailure.unavailable, 'cancelled');
      }
      final open = connection = ClientTransportConnection.viaSocket(opened);
      final stream = open.makeRequest([
        Header.ascii(':method', 'POST'),
        Header.ascii(':scheme', 'https'),
        Header.ascii(':path', _path),
        Header.ascii(':authority', address.host),
        Header.ascii('content-type', 'application/grpc'),
        Header.ascii('te', 'trailers'),
        Header.ascii('function-id', chosen.function),
        // Never kept in the header table, where it could be probed for.
        Header(
          ascii.encode('authorization'),
          utf8.encode('Bearer $key'),
          neverIndexed: true,
        ),
      ]);
      stream.sendData(
        grpcFrame(recognizeRequest(pcm, language: chosen.language)),
        endStream: true,
      );
      final answer = BytesBuilder(copy: false);
      int? http;
      int? grpc;
      await for (final message in stream.incomingMessages) {
        switch (message) {
          case HeadersStreamMessage(:final headers):
            for (final header in headers) {
              final value = utf8.decode(header.value, allowMalformed: true);
              switch (utf8.decode(header.name, allowMalformed: true)) {
                case ':status':
                  http = int.tryParse(value);
                // Its message names the account, so it is never read.
                case 'grpc-status':
                  grpc = int.tryParse(value);
              }
            }
          case DataStreamMessage(:final bytes):
            answer.add(bytes);
            if (answer.length > _maxAnswer) {
              throw const SpeechException(SpeechFailure.rejected, 'answer');
            }
          default:
        }
      }
      if (http != 200) {
        throw SpeechException(_httpFailure(http), 'HTTP $http', http);
      }
      if (grpc != 0) throw SpeechException(_failure(grpc), 'gRPC $grpc');
      return recognizedText(answer.takeBytes());
    }

    try {
      return await Future.any([exchange(), stopped.future]).timeout(_total);
    } on SpeechException {
      rethrow;
    } on TimeoutException {
      throw const SpeechException(SpeechFailure.offline, 'timeout');
    } on FormatException {
      throw const SpeechException(SpeechFailure.rejected, 'answer');
    } on Object {
      // Closing the connection to cancel may end the exchange first.
      if (cancel.cancelled) {
        throw const SpeechException(SpeechFailure.unavailable, 'cancelled');
      }
      // A socket, TLS or HTTP/2 error; its text can carry addresses.
      throw const SpeechException(SpeechFailure.offline);
    } finally {
      forget();
      unawaited(connection?.terminate().catchError((Object _) {}));
      socket?.destroy();
    }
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

/// One uncompressed gRPC message.
@visibleForTesting
Uint8List grpcFrame(Uint8List message) {
  final out = Uint8List(5 + message.length);
  ByteData.sublistView(out).setUint32(1, message.length);
  return out..setAll(5, message);
}

/// `RecognizeRequest{config, audio}` for mono 16 kHz LINEAR_PCM.
@visibleForTesting
Uint8List recognizeRequest(Uint8List pcm, {required String language}) {
  final tag = utf8.encode(language);
  final config = BytesBuilder()
    ..add([0x08, 1]) // encoding: LINEAR_PCM
    ..add([0x10, ..._varint(16000)]) // sample_rate_hertz
    ..add([0x1a, ..._varint(tag.length), ...tag]) // language_code
    ..add([0x20, 1]) // max_alternatives
    ..add([0x38, 1]) // audio_channel_count
    ..add([0x58, 1]); // enable_automatic_punctuation
  final head = config.takeBytes();
  return (BytesBuilder(copy: false)
        ..add([0x0a, ..._varint(head.length), ...head])
        ..add([0x12, ..._varint(pcm.length)])
        ..add(pcm))
      .takeBytes();
}

List<int> _varint(int value) {
  final out = <int>[];
  var rest = value;
  while (rest > 0x7f) {
    out.add(rest & 0x7f | 0x80);
    rest >>= 7;
  }
  return out..add(rest);
}

/// The first alternative of each result in a framed `RecognizeResponse`;
/// throws [FormatException] for anything else.
@visibleForTesting
String recognizedText(Uint8List answer) {
  if (answer.length < 5 || answer[0] != 0) throw const FormatException('frame');
  final length = ByteData.sublistView(answer).getUint32(1);
  if (length != answer.length - 5) throw const FormatException('frame');
  return [
    for (final result in _fields(Uint8List.sublistView(answer, 5), 1))
      for (final best in _fields(result, 1).take(1))
        for (final text in _fields(best, 1).take(1)) utf8.decode(text).trim(),
  ].where((text) => text.isNotEmpty).join(' ');
}

/// The length-delimited values of field [number] in a protobuf [message].
Iterable<Uint8List> _fields(Uint8List message, int number) sync* {
  var at = 0;
  int varint() {
    var value = 0;
    for (var shift = 0; shift < 63; shift += 7) {
      if (at >= message.length) throw const FormatException('varint');
      final byte = message[at++];
      value |= (byte & 0x7f) << shift;
      if (byte < 0x80) return value;
    }
    throw const FormatException('varint');
  }

  while (at < message.length) {
    final key = varint();
    final size = switch (key & 7) {
      0 => 0,
      1 => 8,
      2 => varint(),
      5 => 4,
      _ => throw const FormatException('wire type'),
    };
    if (key & 7 == 0) varint();
    if (size < 0 || size > message.length - at) {
      throw const FormatException('length');
    }
    if (key == number << 3 | 2) {
      yield Uint8List.sublistView(message, at, at + size);
    }
    at += size;
  }
}
