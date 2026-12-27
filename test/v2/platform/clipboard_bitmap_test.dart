import 'dart:typed_data';

import 'package:codewalk/platform/media/clipboard_bitmap.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;

/// A bitmap of 2 by 2 as Windows keeps it, bottom row first.
Uint8List _dib({
  required int bits,
  required List<int> pixels,
  int header = 40,
  int compression = 0,
  List<int> masks = const [],
  List<int> palette = const [],
  int width = 2,
  int height = 2,
}) {
  final bytes = BytesBuilder();
  final head = ByteData(header)
    ..setUint32(0, header, Endian.little)
    ..setInt32(4, width, Endian.little)
    ..setInt32(8, height, Endian.little)
    ..setUint16(12, 1, Endian.little)
    ..setUint16(14, bits, Endian.little)
    ..setUint32(16, compression, Endian.little)
    ..setUint32(32, palette.length, Endian.little);
  void words(List<int> values) {
    for (final value in values) {
      bytes.add(
        (ByteData(4)..setUint32(0, value, Endian.little)).buffer.asUint8List(),
      );
    }
  }

  if (header > 40) {
    for (final (index, mask) in masks.indexed) {
      head.setUint32(40 + index * 4, mask, Endian.little);
    }
  }
  bytes.add(head.buffer.asUint8List());
  if (header == 40) words(masks);
  words(palette);
  bytes.add(pixels);
  return bytes.toBytes();
}

void main() {
  // Top row red and green, bottom row blue and white.
  void expectColors(Uint8List png) {
    final picture = image.decodePng(png)!;
    expect((picture.width, picture.height), (2, 2));
    final seen = [
      for (final (x, y) in [(0, 0), (1, 0), (0, 1), (1, 1)])
        [
          for (final channel in [
            picture.getPixel(x, y).r,
            picture.getPixel(x, y).g,
            picture.getPixel(x, y).b,
          ])
            channel > 200,
        ],
    ];
    expect(seen, [
      [true, false, false],
      [false, true, false],
      [false, false, true],
      [true, true, true],
    ]);
    // A bitmap whose fourth byte says nothing is not see-through.
    expect(picture.getPixel(0, 0).a, picture.getPixel(0, 0).maxChannelValue);
  }

  const bgr32 = [
    255, 0, 0, 0, 255, 255, 255, 0, //
    0, 0, 255, 0, 0, 255, 0, 0,
  ];
  final bitmaps = {
    '24 bits': _dib(
      bits: 24,
      pixels: [
        255, 0, 0, 255, 255, 255, 0, 0, //
        0, 0, 255, 0, 255, 0, 0, 0,
      ],
    ),
    '32 bits': _dib(bits: 32, pixels: bgr32),
    '32 bits with masks': _dib(
      bits: 32,
      compression: 3,
      masks: [0xff0000, 0xff00, 0xff],
      pixels: bgr32,
    ),
    '16 bits with masks': _dib(
      bits: 16,
      compression: 3,
      masks: [0xf800, 0x07e0, 0x001f],
      pixels: [0x1f, 0x00, 0xff, 0xff, 0x00, 0xf8, 0xe0, 0x07],
    ),
    'a version 5 header': _dib(
      bits: 32,
      header: 124,
      compression: 3,
      masks: [0xff0000, 0xff00, 0xff, 0],
      pixels: bgr32,
    ),
    'a palette': _dib(
      bits: 8,
      palette: [0xff0000, 0x00ff00, 0x0000ff, 0xffffff],
      pixels: [2, 3, 0, 0, 0, 1, 0, 0],
    ),
  };
  bitmaps.forEach((what, dib) {
    test('$what becomes PNG', () async {
      expectColors(await bitmapToPng(dib, 'image/x-dib'));
    });
  });

  test('files of the kind become PNG too', () async {
    final picture = image.Image(width: 2, height: 2)
      ..setPixelRgb(0, 0, 255, 0, 0)
      ..setPixelRgb(1, 0, 0, 255, 0)
      ..setPixelRgb(0, 1, 0, 0, 255)
      ..setPixelRgb(1, 1, 255, 255, 255);
    expectColors(await bitmapToPng(image.encodeBmp(picture), 'image/bmp'));
  });

  test('its pixels are counted before any is read', () {
    expect(
      () => encodeBitmap(bitmaps['32 bits']!, 'image/x-dib', maxPixels: 3),
      throwsFormatException,
    );
    // The pixels it announces are not even there.
    expect(
      () => encodeBitmap(
        _dib(bits: 32, pixels: const [], width: 60000, height: 60000),
        'image/x-dib',
      ),
      throwsFormatException,
    );
  });

  test('a header that tells of more than is there never reaches the '
      'decoder', () {
    void refuses(Uint8List bytes, [String mime = 'image/x-dib']) => expect(
      () => encodeBitmap(bytes, mime),
      throwsA(
        isA<FormatException>().having(
          (error) => error.message,
          'message',
          'Not a bitmap to attach',
        ),
      ),
    );
    Uint8List broken(String what, int at, int value) {
      final bytes = Uint8List.fromList(bitmaps[what]!);
      ByteData.sublistView(bytes).setUint32(at, value, Endian.little);
      return bytes;
    }

    refuses(broken('a palette', 32, 0x7fffffff));
    refuses(broken('a palette', 32, 257));
    refuses(broken('24 bits', 32, 0x7fffffff));
    refuses(broken('24 bits', 0, 0x7fffffff));
    refuses(broken('24 bits', 0, 12));
    refuses(broken('24 bits', 4, 0x80000000));
    refuses(broken('24 bits', 8, 0));
    refuses(broken('24 bits', 14, 7));
    refuses(broken('24 bits', 16, 1));
    refuses(broken('24 bits', 16, 3));
    refuses(broken('a palette', 16, 4));
    // One row short, and no more than a header.
    final whole = bitmaps['32 bits']!;
    refuses(Uint8List.sublistView(whole, 0, whole.length - 1));
    refuses(Uint8List.sublistView(whole, 0, 39));
    // A file whose pixels would start inside its header, or after its end.
    final file = image.encodeBmp(image.Image(width: 2, height: 2));
    for (final start in [20, file.length]) {
      final bytes = Uint8List.fromList(file);
      ByteData.sublistView(bytes).setUint32(10, start, Endian.little);
      refuses(bytes, 'image/bmp');
    }
  });

  test('what is no bitmap is refused', () async {
    for (final mime in bitmapMimes) {
      await expectLater(
        bitmapToPng(Uint8List.fromList(List.filled(64, 7)), mime),
        throwsA(anything),
        reason: mime,
      );
    }
  });
}
