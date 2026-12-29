import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

/// Writes the only file of the `.tar.gz` [archive], which must be a regular
/// one called [name], to the new file [target]. An archive with anything else
/// (another entry, a link, a path, more than [maxBytes]) is a
/// [FormatException].
Future<void> extractSingleFile(
  String archive,
  String target, {
  required String name,
  required int maxBytes,
}) async {
  await File(target).create(exclusive: true);
  final output = await File(target).open(mode: FileMode.writeOnly);
  try {
    final header = BytesBuilder();
    int? size;
    var written = 0;
    var total = 0;
    await for (final data in File(archive).openRead().transform(gzip.decoder)) {
      total += data.length;
      // The padding and the end marks of tar take little more than the file.
      if (total > maxBytes + 1024 * 1024) {
        throw const FormatException('Archive too large');
      }
      var at = 0;
      if (size == null) {
        at = min(_block - header.length, data.length);
        header.add(Uint8List.sublistView(_bytes(data), 0, at));
        if (header.length < _block) continue;
        size = _sizeOf(header.takeBytes(), name);
        if (size > maxBytes) throw const FormatException('File too large');
      }
      final end = min(at + size - written, data.length);
      if (end > at) {
        await output.writeFrom(data, at, end);
        written += end - at;
        at = end;
      }
      for (; at < data.length; at++) {
        if (data[at] != 0) throw const FormatException('Unexpected entry');
      }
    }
    if (size == null || written != size) {
      throw const FormatException('Incomplete archive');
    }
    await output.flush();
  } finally {
    await output.close();
  }
}

const _block = 512;

Uint8List _bytes(List<int> data) =>
    data is Uint8List ? data : Uint8List.fromList(data);

int _sizeOf(Uint8List header, String name) {
  String text(int start, int length) {
    final field = header.sublist(start, start + length);
    final end = field.indexOf(0);
    return String.fromCharCodes(end < 0 ? field : field.sublist(0, end));
  }

  int octal(int start, int length) {
    final value = int.tryParse(text(start, length).trim(), radix: 8);
    if (value == null || value < 0) throw const FormatException('Bad header');
    return value;
  }

  var sum = 0;
  for (var i = 0; i < _block; i++) {
    // The checksum counts its own field as spaces.
    sum += i >= 148 && i < 156 ? 0x20 : header[i];
  }
  final type = header[156];
  if (octal(148, 8) != sum ||
      text(0, 100) != name ||
      text(345, 155).isNotEmpty ||
      (type != 0 && type != 0x30)) {
    throw const FormatException('Unexpected entry');
  }
  final size = octal(124, 12);
  if (size == 0) throw const FormatException('Empty file');
  return size;
}
