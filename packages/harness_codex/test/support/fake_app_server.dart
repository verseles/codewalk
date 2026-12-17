import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:harness_codex/harness_codex.dart';

/// The server end of a [ByteChannel] in memory: it reads what the client
/// sends and says what a test tells it to.
final class FakeAppServer implements ByteChannel {
  FakeAppServer({this.status = '101 Switching Protocols', this.chunk = 0});

  final String status;

  /// Splits what it sends in pieces of this size; 0 sends it whole.
  final int chunk;

  final _toClient = StreamController<List<int>>();
  final _received = BytesBuilder();
  final frames = <Map<String, Object?>>[];
  final pongs = <List<int>>[];
  bool upgraded = false;
  bool closed = false;

  /// Every frame the client sent, including replies without a method.
  void Function(Map<String, Object?> frame)? onFrame;

  /// Answers a call; null leaves it without an answer.
  Map<String, Object?>? Function(Map<String, Object?> call) answer = (call) => {
    'id': call['id'],
    'result': {'userAgent': 'codewalk/0.173.0 (Linux; arm64)'},
  };

  @override
  Stream<List<int>> get input => _toClient.stream;

  @override
  void add(List<int> bytes) {
    _received.add(bytes);
    final data = _received.takeBytes();
    var offset = 0;
    if (!upgraded) {
      final end = latin1.decode(data).indexOf('\r\n\r\n');
      if (end < 0) {
        _received.add(data);
        return;
      }
      upgraded = true;
      offset = end + 4;
      raw(latin1.encode('HTTP/1.1 $status\r\nupgrade: websocket\r\n\r\n'));
    }
    while (data.length - offset >= 2) {
      final view = ByteData.sublistView(data, offset);
      var length = view.getUint8(1) & 127;
      var header = 2;
      if (length == 126) {
        length = view.getUint16(2);
        header = 4;
      } else if (length == 127) {
        length = view.getUint32(6);
        header = 10;
      }
      if (data.length - offset < header + 4 + length) break;
      final mask = data.sublist(offset + header, offset + header + 4);
      final payload = [
        for (var i = 0; i < length; i++)
          data[offset + header + 4 + i] ^ mask[i & 3],
      ];
      final opcode = view.getUint8(0) & 15;
      offset += header + 4 + length;
      if (opcode == 10) pongs.add(payload);
      if (opcode != 1) continue;
      final frame = jsonDecode(utf8.decode(payload)) as Map<String, Object?>;
      frames.add(frame);
      onFrame?.call(frame);
      if (frame.containsKey('method') && frame.containsKey('id')) {
        final reply = answer(frame);
        if (reply != null) say(reply);
      }
    }
    if (offset < data.length) _received.add(data.sublist(offset));
  }

  void say(Map<String, Object?> frame) =>
      wire(1, utf8.encode(jsonEncode(frame)));

  void wire(int opcode, List<int> payload, {bool last = true}) {
    final length = payload.length;
    final bytes = BytesBuilder()..addByte((last ? 128 : 0) | opcode);
    if (length < 126) {
      bytes.addByte(length);
    } else if (length < 65536) {
      bytes
        ..addByte(126)
        ..add([length >> 8, length & 255]);
    } else {
      bytes
        ..addByte(127)
        ..add([0, 0, 0, 0])
        ..add((ByteData(4)..setUint32(0, length)).buffer.asUint8List());
    }
    raw((bytes..add(payload)).takeBytes());
  }

  void raw(List<int> bytes) {
    if (closed) return;
    if (chunk == 0) return _toClient.add(bytes);
    for (var i = 0; i < bytes.length; i += chunk) {
      _toClient.add(
        bytes.sublist(i, i + chunk < bytes.length ? i + chunk : bytes.length),
      );
    }
  }

  /// The connection drops.
  Future<void> drop() => _toClient.close();

  @override
  Future<void> close() async {
    closed = true;
    if (!_toClient.isClosed) unawaited(_toClient.close());
  }
}
