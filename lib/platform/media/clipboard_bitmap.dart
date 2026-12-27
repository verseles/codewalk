import 'dart:isolate';
import 'dart:typed_data';

import 'package:image/image.dart' as image;

/// The bitmaps a clipboard may hold in place of a picture file. A TIFF is
/// none: macOS makes PNG of it, and elsewhere there is a PNG beside it.
const bitmapMimes = {'image/bmp', 'image/x-dib'};

/// The most pixels a pasted bitmap may have.
const maxBitmapPixels = 64 * 1000 * 1000;

/// The most bytes one may have: its pixels, a header and a palette. Keep the
/// runners' own limits in step.
const maxBitmapBytes = maxBitmapPixels * 4 + 64 * 1024;

/// A clipboard's [bitmap] of type [mime] as PNG, made off the main isolate.
Future<Uint8List> bitmapToPng(Uint8List bitmap, String mime) =>
    Isolate.run(() => encodeBitmap(bitmap, mime));

Uint8List encodeBitmap(
  Uint8List bitmap,
  String mime, {
  int maxPixels = maxBitmapPixels,
}) {
  final dib = mime == 'image/x-dib';
  _check(bitmap, dib ? 0 : 14, maxPixels);
  final bytes = dib ? _withFileHeader(bitmap) : bitmap;
  final picture = image.BmpDecoder().decode(bytes);
  if (picture == null) throw const FormatException('Unreadable bitmap');
  return image.encodePng(picture);
}

/// Refuses a bitmap whose header, at [at], tells of more than its bytes hold,
/// or of what the decoder does not know: that one allocates what it is told.
void _check(Uint8List bytes, int at, int maxPixels) {
  Never refuse() => throw const FormatException('Not a bitmap to attach');
  if (bytes.length < at + 40) refuse();
  final data = ByteData.sublistView(bytes);
  if (at > 0 && data.getUint16(0, Endian.little) != 0x4D42) refuse();
  final header = data.getUint32(at, Endian.little);
  final width = data.getInt32(at + 4, Endian.little);
  // Negative when the top row comes first.
  final height = data.getInt32(at + 8, Endian.little).abs();
  final bits = data.getUint16(at + 14, Endian.little);
  final compression = data.getUint32(at + 16, Endian.little);
  if (!const {40, 52, 56, 108, 124}.contains(header) ||
      width <= 0 ||
      height <= 0 ||
      width * height > maxPixels ||
      !const {1, 4, 8, 16, 24, 32}.contains(bits)) {
    refuse();
  }
  // None, or color masks, which bitmaps with a palette do not have.
  final masked = compression == 3 || compression == 6;
  if (compression != 0 && !(masked && bits >= 16)) refuse();
  final pixels = at + _pixelsAt(data, at);
  final start = at > 0 ? data.getUint32(10, Endian.little) : pixels;
  final row = (width * bits + 31) ~/ 32 * 4;
  if (start < pixels || start + row * height > bytes.length) refuse();
}

/// Where the pixels begin, from the header at [at]: after it, its color masks
/// and palette.
int _pixelsAt(ByteData data, int at) {
  final header = data.getUint32(at, Endian.little);
  final bits = data.getUint16(at + 14, Endian.little);
  final compression = data.getUint32(at + 16, Endian.little);
  final colors = data.getUint32(at + 32, Endian.little);
  final masks = header != 40
      ? 0
      : switch (compression) {
          3 => 12,
          6 => 16,
          _ => 0,
        };
  final palette = colors != 0
      ? colors
      : bits <= 8
      ? 1 << bits
      : 0;
  return header + masks + palette * 4;
}

/// Windows hands over a bitmap without the 14 bytes that start its file, which
/// say where the pixels begin.
Uint8List _withFileHeader(Uint8List dib) {
  final file = Uint8List(14 + dib.length)..setAll(14, dib);
  ByteData.sublistView(file)
    ..setUint16(0, 0x4D42, Endian.little)
    ..setUint32(2, file.length, Endian.little)
    ..setUint32(
      10,
      14 + _pixelsAt(ByteData.sublistView(dib), 0),
      Endian.little,
    );
  return file;
}
