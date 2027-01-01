import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:codewalk_ssh/codewalk_ssh.dart';

/// Why the WebSocket over a [ByteChannel] ended.
enum WebSocketFailure { refused, malformed, tooLarge, closed }

final class WebSocketMessagesException implements Exception {
  const WebSocketMessagesException(this.failure);
  final WebSocketFailure failure;
  @override
  String toString() => 'WebSocketMessagesException(${failure.name})';
}

/// The client side of RFC 6455 text messages over a [ByteChannel], without
/// extensions: `dart:io`'s own needs a socket, and a channel inside SSH is
/// none.
final class WebSocketMessages {
  WebSocketMessages(
    this._channel, {
    this.maxMessageBytes = 64 * 1024 * 1024,
    this.pulse = const Duration(seconds: 10),
    Random? random,
  }) : _random = random ?? Random.secure() {
    _input = _channel.input.listen(
      _receive,
      onError: (Object _) => _end(WebSocketFailure.closed),
      onDone: () => _end(WebSocketFailure.closed),
    );
  }

  final ByteChannel _channel;

  /// A bigger message ends the connection instead of filling the memory.
  final int maxMessageBytes;

  /// How often a [RelayedByteChannel] is written to, since only that shows
  /// that the other side is gone.
  final Duration pulse;
  Timer? _pulsing;
  final Random _random;
  late final StreamSubscription<List<int>> _input;
  final _messages = StreamController<String>();
  final _upgraded = Completer<void>();
  final _message = BytesBuilder(copy: false);
  final _pending = BytesBuilder(copy: false);

  /// Bytes to wait for before the next header or frame can be read.
  int _needed = 1;
  bool _inMessage = false;
  bool _ended = false;

  static const _maxHeaderBytes = 16 * 1024;

  /// Each text message in order. It ends with a [WebSocketMessagesException],
  /// since an app-server never ends a connection on purpose.
  Stream<String> get messages => _messages.stream;

  Future<void> open() {
    final key = base64.encode(List.generate(16, (_) => _random.nextInt(256)));
    _channel.add(
      latin1.encode(
        'GET / HTTP/1.1\r\nHost: localhost\r\nUpgrade: websocket\r\n'
        'Connection: Upgrade\r\nSec-WebSocket-Version: 13\r\n'
        'Sec-WebSocket-Key: $key\r\n\r\n',
      ),
    );
    return _upgraded.future;
  }

  void send(String text) {
    if (_ended) throw const WebSocketMessagesException(WebSocketFailure.closed);
    _frame(1, utf8.encode(text));
  }

  Future<void> close() async {
    if (!_ended) {
      if (_upgraded.isCompleted) _frame(8, const [3, 232]);
      _end(WebSocketFailure.closed);
    }
  }

  void _receive(List<int> bytes) {
    if (_ended) return;
    _pending.add(bytes);
    if (_pending.length < _needed) return;
    final data = _pending.takeBytes();
    var offset = 0;
    if (!_upgraded.isCompleted) {
      final end = _headerEnd(data);
      if (end < 0) {
        if (data.length > _maxHeaderBytes) {
          return _end(WebSocketFailure.refused);
        }
        _pending.add(data);
        return;
      }
      if (!latin1
          .decode(Uint8List.sublistView(data, 0, end))
          .startsWith('HTTP/1.1 101')) {
        return _end(WebSocketFailure.refused);
      }
      offset = end + 4;
      _upgraded.complete();
      if (_channel is RelayedByteChannel) {
        // A pong nobody asked for, which gets no answer.
        _pulsing = Timer.periodic(pulse, (_) => _frame(10, const []));
      }
    }
    _needed = 1;
    while (!_ended) {
      final left = data.length - offset;
      if (left < 2) break;
      final view = ByteData.sublistView(data, offset);
      final first = view.getUint8(0);
      final second = view.getUint8(1);
      var length = second & 127;
      var header = 2;
      if (length == 126) {
        if (left < 4) break;
        length = view.getUint16(2);
        header = 4;
      } else if (length == 127) {
        if (left < 10) break;
        // Two halves: a browser build has no 64-bit integers.
        if (view.getUint32(2) != 0) return _end(WebSocketFailure.tooLarge);
        length = view.getUint32(6);
        header = 10;
      }
      // A server never masks, and no extension was asked for.
      if (second & 128 != 0 || first & 0x70 != 0) {
        return _end(WebSocketFailure.malformed);
      }
      if (_message.length + length > maxMessageBytes) {
        return _end(WebSocketFailure.tooLarge);
      }
      if (left < header + length) {
        _needed = header + length;
        break;
      }
      final payload = Uint8List.sublistView(
        data,
        offset + header,
        offset + header + length,
      );
      offset += header + length;
      _frameRead(first & 15, first & 128 != 0, payload);
    }
    if (!_ended && offset < data.length) {
      _pending.add(Uint8List.sublistView(data, offset));
    }
  }

  void _frameRead(int opcode, bool last, Uint8List payload) {
    switch (opcode) {
      case 0 || 1:
        if ((opcode == 0) != _inMessage) {
          return _end(WebSocketFailure.malformed);
        }
        _message.add(payload);
        _inMessage = !last;
        if (!last) return;
        final String text;
        try {
          text = utf8.decode(_message.takeBytes());
        } on FormatException {
          return _end(WebSocketFailure.malformed);
        }
        _messages.add(text);
      case 9:
        _frame(10, payload);
      case 10:
        break;
      case 8:
        _end(WebSocketFailure.closed);
      default:
        _end(WebSocketFailure.malformed);
    }
  }

  static int _headerEnd(Uint8List data) {
    for (var i = 0; i + 3 < data.length; i++) {
      if (data[i] == 13 &&
          data[i + 1] == 10 &&
          data[i + 2] == 13 &&
          data[i + 3] == 10) {
        return i;
      }
    }
    return -1;
  }

  void _frame(int opcode, List<int> payload) {
    final length = payload.length;
    final header = length < 126
        ? 2
        : length < 65536
        ? 4
        : 10;
    final frame = Uint8List(header + 4 + length);
    final view = ByteData.sublistView(frame)..setUint8(0, 128 | opcode);
    switch (header) {
      case 2:
        view.setUint8(1, 128 | length);
      case 4:
        view
          ..setUint8(1, 128 | 126)
          ..setUint16(2, length);
      default:
        view
          ..setUint8(1, 128 | 127)
          ..setUint32(6, length);
    }
    for (var i = 0; i < 4; i++) {
      frame[header + i] = _random.nextInt(256);
    }
    for (var i = 0; i < length; i++) {
      frame[header + 4 + i] = payload[i] ^ frame[header + (i & 3)];
    }
    _channel.add(frame);
  }

  void _end(WebSocketFailure failure) {
    if (_ended) return;
    _ended = true;
    _pulsing?.cancel();
    final error = WebSocketMessagesException(failure);
    if (!_upgraded.isCompleted) _upgraded.completeError(error);
    _messages
      ..addError(error)
      ..close();
    unawaited(_input.cancel());
    unawaited(_channel.close());
  }
}
