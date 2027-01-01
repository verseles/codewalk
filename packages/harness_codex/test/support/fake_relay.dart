import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Stands in for `codex app-server proxy` with a Codex for Windows behind it:
/// its stdin and stdout are the WebSocket. It tells its number as Codex's home,
/// and ends with its input.
Future<void> main(List<String> arguments) async {
  if (arguments.join(' ') != 'app-server proxy') exit(64);
  final pending = BytesBuilder();
  var upgraded = false;
  await for (final bytes in stdin) {
    pending.add(bytes);
    final data = pending.takeBytes();
    var at = 0;
    if (!upgraded) {
      final end = latin1.decode(data).indexOf('\r\n\r\n');
      if (end < 0) {
        pending.add(data);
        continue;
      }
      upgraded = true;
      at = end + 4;
      stdout.add(latin1.encode('HTTP/1.1 101 Switching Protocols\r\n\r\n'));
    }
    while (data.length - at >= 2) {
      var length = data[at + 1] & 127;
      var header = 2;
      if (length == 126) {
        if (data.length - at < 4) break;
        length = data[at + 2] << 8 | data[at + 3];
        header = 4;
      }
      final start = at + header + 4;
      if (data.length < start + length) break;
      final opcode = data[at] & 15;
      final text = [
        for (var i = 0; i < length; i++)
          data[start + i] ^ data[start - 4 + (i & 3)],
      ];
      at = start + length;
      if (opcode != 1) continue;
      final call = jsonDecode(utf8.decode(text)) as Map<String, Object?>;
      if (call['id'] case final id?) {
        final answer = utf8.encode(
          jsonEncode({
            'id': id,
            'result': {
              'userAgent': 'codewalk/0.180.0 (Windows 10.0.26300; x86_64)',
              'codexHome': '$pid',
              'platformFamily': 'windows',
              'platformOs': 'windows',
            },
          }),
        );
        stdout
          ..add([0x81, 126, answer.length >> 8, answer.length & 255])
          ..add(answer);
      }
    }
    if (at < data.length) pending.add(data.sublist(at));
    await stdout.flush();
  }
}
