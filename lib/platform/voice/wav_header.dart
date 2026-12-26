import 'dart:typed_data';

/// The header of a mono 16-bit WAV file with [bytes] of audio.
Uint8List wavHeader(int bytes, {int sampleRate = 16000}) {
  final out = ByteData(44);
  void tag(int at, String value) {
    for (var i = 0; i < 4; i++) {
      out.setUint8(at + i, value.codeUnitAt(i));
    }
  }

  tag(0, 'RIFF');
  out.setUint32(4, 36 + bytes, Endian.little);
  tag(8, 'WAVE');
  tag(12, 'fmt ');
  out
    ..setUint32(16, 16, Endian.little)
    ..setUint16(20, 1, Endian.little)
    ..setUint16(22, 1, Endian.little)
    ..setUint32(24, sampleRate, Endian.little)
    ..setUint32(28, sampleRate * 2, Endian.little)
    ..setUint16(32, 2, Endian.little)
    ..setUint16(34, 16, Endian.little);
  tag(36, 'data');
  out.setUint32(40, bytes, Endian.little);
  return out.buffer.asUint8List();
}
