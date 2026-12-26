import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http2/http2.dart';

import '../../shared/voice/read_aloud.dart';

/// Opens the connection to a host's port, given up once [ended] is.
typedef NvidiaConnect =
    Future<RawSocket> Function(String host, int port, SpeechCancel ended);

/// One unary gRPC call to a function NVIDIA hosts (#639, #733). The calls the
/// app makes need a few messages, so they are written here rather than through
/// a gRPC client.
final class NvidiaGrpc {
  const NvidiaGrpc([this._connect = _secure]);

  final NvidiaConnect _connect;

  /// Over raw sockets: a [Socket] whose TLS is being negotiated cannot be
  /// closed, and a stalled one would stay open.
  static Future<RawSocket> _secure(
    String host,
    int port,
    SpeechCancel ended,
  ) async {
    final dialing = await RawSocket.startConnect(host, port);
    ended.onCancel(dialing.cancel);
    final plain = await dialing.socket.timeout(
      const Duration(seconds: 10),
      onTimeout: () {
        dialing.cancel();
        throw TimeoutException(null);
      },
    );
    ended.onCancel(plain.close);
    final socket = await RawSecureSocket.secure(
      plain,
      host: host,
      supportedProtocols: const ['h2'],
    );
    if (socket.selectedProtocol == 'h2') return socket;
    throw const SpeechException(SpeechFailure.unavailable, 'h2');
  }

  /// What [read] makes of the framed answer of [function] to [message]. The
  /// key goes only in its header; a refusal is told by its HTTP or gRPC status
  /// alone, as [httpFailure] and [failure] name it.
  Future<T> call<T>(
    Uint8List message, {
    required Uri address,
    required String path,
    required String function,
    required String key,
    required SpeechCancel cancel,
    required Duration total,
    required int maxAnswer,
    required SpeechFailure Function(int? status) httpFailure,
    required SpeechFailure Function(int? status) failure,
    required T Function(Uint8List answer) read,
  }) async {
    const cancelled = SpeechException(SpeechFailure.unavailable, 'cancelled');
    if (cancel.cancelled) throw cancelled;
    ClientTransportConnection? connection;
    // Stopped, out of time or done: the connection closes, at any stage of
    // its opening, and one that opens later sends nothing.
    final ended = SpeechCancel();
    // A cancel drops the connection at once, also one still opening.
    final stopped = Completer<Never>()..future.ignore();
    final forget = cancel.onCancel(() {
      ended.cancel();
      if (!stopped.isCompleted) stopped.completeError(cancelled);
    });
    Future<T> exchange() async {
      final socket = await _connect(address.host, address.port, ended);
      ended.onCancel(socket.close);
      if (ended.cancelled) throw cancelled;
      final (incoming, outgoing) = _streams(socket, ended);
      final open = connection = ClientTransportConnection.viaStreams(
        incoming,
        outgoing,
      );
      final stream = open.makeRequest([
        Header.ascii(':method', 'POST'),
        Header.ascii(':scheme', 'https'),
        Header.ascii(':path', path),
        Header.ascii(':authority', address.host),
        Header.ascii('content-type', 'application/grpc'),
        Header.ascii('te', 'trailers'),
        Header.ascii('function-id', function),
        // Never kept in the header table, where it could be probed for.
        Header(
          ascii.encode('authorization'),
          utf8.encode('Bearer $key'),
          neverIndexed: true,
        ),
      ]);
      stream.sendData(grpcFrame(message), endStream: true);
      final answer = BytesBuilder(copy: false);
      int? http;
      int? grpc;
      await for (final part in stream.incomingMessages) {
        switch (part) {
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
            if (answer.length > maxAnswer) {
              throw const SpeechException(SpeechFailure.rejected, 'answer');
            }
          default:
        }
      }
      if (http != 200) {
        throw SpeechException(httpFailure(http), 'HTTP $http', http);
      }
      if (grpc != 0) throw SpeechException(failure(grpc), 'gRPC $grpc');
      return read(answer.takeBytes());
    }

    try {
      return await Future.any([exchange(), stopped.future]).timeout(total);
    } on SpeechException {
      rethrow;
    } on TimeoutException {
      throw const SpeechException(SpeechFailure.offline, 'timeout');
    } on FormatException {
      throw const SpeechException(SpeechFailure.rejected, 'answer');
    } on Object {
      // Closing the connection to cancel may end the exchange first.
      if (cancel.cancelled) throw cancelled;
      // A socket, TLS or HTTP/2 error; its text can carry addresses.
      throw const SpeechException(SpeechFailure.offline);
    } finally {
      forget();
      unawaited(connection?.terminate().catchError((Object _) {}));
      ended.cancel();
    }
  }

  /// The bytes of [socket] both ways, as HTTP/2 takes them, until [ended].
  static (Stream<List<int>>, StreamSink<List<int>>) _streams(
    RawSocket socket,
    SpeechCancel ended,
  ) {
    socket.setOption(SocketOption.tcpNoDelay, true);
    var room = Completer<void>();
    void wake() {
      if (!room.isCompleted) room.complete();
    }

    final incoming = StreamController<List<int>>(
      onPause: () => socket.readEventsEnabled = false,
      onResume: () => socket.readEventsEnabled = true,
    );
    // Events that come before it is heard are kept.
    final events = socket.listen(
      (event) {
        if (event == RawSocketEvent.read) {
          if (socket.read() case final bytes?) incoming.add(bytes);
        } else if (event == RawSocketEvent.write) {
          wake();
        } else {
          unawaited(incoming.close());
        }
      },
      onError: incoming.addError,
      onDone: () => unawaited(incoming.close()),
    );
    ended.onCancel(() {
      wake();
      unawaited(events.cancel());
      unawaited(incoming.close());
    });

    // HTTP/2 closes it.
    // ignore: close_sinks
    final outgoing = StreamController<List<int>>();
    Future<void> send() async {
      await for (final bytes in outgoing.stream) {
        var sent = 0;
        while (!ended.cancelled) {
          room = Completer();
          sent += socket.write(bytes, sent);
          if (sent == bytes.length) break;
          // The rest once the socket has room for it.
          socket.writeEventsEnabled = true;
          await room.future;
        }
      }
    }

    unawaited(
      send().catchError((Object error) {
        if (!incoming.isClosed) incoming.addError(error);
      }),
    );
    return (incoming.stream, outgoing);
  }
}

/// One uncompressed gRPC message.
Uint8List grpcFrame(Uint8List message) {
  final out = Uint8List(5 + message.length);
  ByteData.sublistView(out).setUint32(1, message.length);
  return out..setAll(5, message);
}

/// The one message of a framed [answer]; throws [FormatException] for
/// anything else.
Uint8List grpcMessage(Uint8List answer) {
  if (answer.length < 5 || answer[0] != 0) throw const FormatException('frame');
  final length = ByteData.sublistView(answer).getUint32(1);
  if (length != answer.length - 5) throw const FormatException('frame');
  return Uint8List.sublistView(answer, 5);
}

List<int> protoVarint(int value) {
  final out = <int>[];
  var rest = value;
  while (rest > 0x7f) {
    out.add(rest & 0x7f | 0x80);
    rest >>= 7;
  }
  return out..add(rest);
}

/// A length-delimited protobuf field.
List<int> protoField(int number, List<int> value) => [
  ...protoVarint(number << 3 | 2),
  ...protoVarint(value.length),
  ...value,
];

/// The length-delimited values of field [number] in a protobuf [message].
Iterable<Uint8List> protoFields(Uint8List message, int number) sync* {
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
