import 'dart:convert';
import 'dart:typed_data';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:crypto/crypto.dart';

import 'attachment_encoding.dart';
import 'media_client.dart';

/// The pictures a tool returned (#695): their bytes leave the row before it is
/// projected, and a reference to them stays.
const openCodeToolImageTypes = {
  'image/png',
  'image/jpeg',
  'image/gif',
  'image/webp',
};

/// The most pictures of one call, and the most bytes of each.
const openCodeToolImageLimit = 8;
const openCodeToolImageBytes = 8 * 1024 * 1024;

/// Where the reference of an extracted picture stands: a [_Stub], which no
/// server can send.
const _stubKey = '_cwToolImage';

String? _imageType(Object? part) {
  if (part is! Map<String, Object?> || part['type'] != 'file') return null;
  final mime = part['mime'];
  if (mime is! String) return null;
  final type = mime.split(';').first.trim().toLowerCase();
  return openCodeToolImageTypes.contains(type) ? type : null;
}

/// Takes the inline pictures out of a tool's [content] and gives them to
/// [onMedia]; one that is broken, too large or past the limits loses its bytes
/// all the same. [charge] says whether the page still bears that many bytes.
/// Null when nothing changed.
List<Object?>? extractOpenCodeToolImages(
  Object? content, {
  void Function(String contentId, Uint8List bytes, String mimeType)? onMedia,
  required bool Function(int bytes) charge,
}) {
  if (content is! List<Object?>) return null;
  List<Object?>? next;
  var kept = 0;
  for (final (index, part) in content.indexed) {
    if (_imageType(part) == null) continue;
    final file = part! as Map<String, Object?>;
    final uri = file['uri'];
    if (uri is! String || !uri.startsWith('data:')) continue;
    final stub = Map<String, Object?>.of(file)..remove('uri');
    final comma = uri.indexOf(',');
    final size = comma < 0 ? 0 : ((uri.length - comma) * 3) ~/ 4;
    if (size > 0 &&
        size <= openCodeToolImageBytes &&
        uri.substring(0, comma).endsWith(';base64') &&
        kept < openCodeToolImageLimit &&
        charge(size)) {
      try {
        final bytes = base64Decode(uri.substring(comma + 1));
        final type = sniffOpenCodeMime(bytes);
        if (openCodeToolImageTypes.contains(type)) {
          final id = 'inline:${sha256.convert(bytes)}';
          onMedia?.call(id, bytes, type);
          stub[_stubKey] = _Stub(id, type, bytes.length);
          kept++;
        }
      } on FormatException {
        // The row still names the type it came as.
      }
    }
    (next ??= List.of(content))[index] = stub;
  }
  return next;
}

final class _Stub {
  const _Stub(this.id, this.mimeType, this.size);

  final String id;
  final String mimeType;
  final int size;
}

/// References to the pictures of a tool's [content], extracted before or kept
/// by the server; an address it only names is never one.
List<AttachmentRef> openCodeToolMedia(Object? content, String callId) {
  if (content is! List<Object?>) return const [];
  final media = <AttachmentRef>[];
  for (final part in content) {
    if (media.length >= openCodeToolImageLimit) break;
    final type = _imageType(part);
    if (type == null) continue;
    final file = part! as Map<String, Object?>;
    final OutputRef reference;
    if (file[_stubKey] case final _Stub stub) {
      reference = OutputRef(
        id: stub.id,
        mimeType: stub.mimeType,
        sizeBytes: stub.size,
      );
    } else if (file['uri'] case final String uri
        when openCodeMediaHashFromUri(uri) != null) {
      reference = OutputRef(id: uri, mimeType: type);
    } else {
      continue;
    }
    media.add(
      AttachmentRef(
        id: '$callId:image:${media.length}',
        mimeType: reference.mimeType!,
        kind: const OpenValue.known(AttachmentKind.image),
        availability: OpenValue.known(
          reference.id.startsWith('media:')
              ? AttachmentAvailability.remote
              : AttachmentAvailability.ready,
        ),
        content: reference,
      ),
    );
  }
  return List.unmodifiable(media);
}
