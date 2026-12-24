import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';

import 'attachment_encoding.dart';

/// The background jobs that save pictures or videos on the server.
const _sources = {
  'generate_image': false,
  'experimental_image_generate': false,
  'generate_video': true,
  'experimental_video_generate': true,
};

const _imageTypes = {
  '.png': 'image/png',
  '.jpg': 'image/jpeg',
  '.jpeg': 'image/jpeg',
  '.webp': 'image/webp',
  '.gif': 'image/gif',
};

const _videoTypes = {
  '.mp4': 'video/mp4',
  '.webm': 'video/webm',
  '.mov': 'video/quicktime',
  '.mkv': 'video/x-matroska',
};

const _fileLimit = 8;
const _pathLimit = 1024;
const _scheme = 'hostfile:';

/// The files that the notice of a finished generation says were saved (#695),
/// with a handle only this package can turn back into a path.
///
/// The path comes from the job's [metadata]; for a picture it lacks the
/// extension, which follows the real format. So a file counts only when its
/// whole name is in the notice's [text], and one the job stopped at does not.
List<AttachmentRef> openCodeGeneratedMedia(
  String messageId,
  String text,
  Map<String, Object?> metadata,
) {
  final video = _sources[metadata['source']];
  final path = metadata['path'];
  if (video == null ||
      metadata['state'] != 'completed' ||
      path is! String ||
      path.length > _pathLimit ||
      !isSafeAbsoluteOpenCodePath(path)) {
    return const [];
  }
  final stopped = text.indexOf('; stopped at ');
  final saved = stopped < 0 ? text : text.substring(0, stopped);
  final name = path.substring(path.lastIndexOf(RegExp(r'[\\/]')) + 1);
  final dot = name.lastIndexOf('.');
  final extension = dot > 0 ? name.substring(dot) : '';
  final stem = video ? path.substring(0, path.length - extension.length) : path;
  final media = <AttachmentRef>[];
  for (var index = 0; index < _fileLimit; index++) {
    final base = index == 0 ? stem : '$stem-$index';
    for (final MapEntry(key: end, value: type)
        in video
            ? {
                extension: _videoTypes[extension.toLowerCase()] ?? 'video/mp4',
              }.entries
            : _imageTypes.entries) {
      final file = '$base$end';
      if (!_names(saved, file)) continue;
      media.add(
        AttachmentRef(
          id: '$messageId:generated:$index',
          mimeType: type,
          name: file.substring(file.lastIndexOf(RegExp(r'[\\/]')) + 1),
          kind: OpenValue.known(
            video ? AttachmentKind.file : AttachmentKind.image,
          ),
          availability: const OpenValue.known(AttachmentAvailability.remote),
          content: OutputRef(
            id:
                '$_scheme'
                '${base64Url.encode(utf8.encode(file)).replaceAll('=', '')}',
            mimeType: type,
          ),
        ),
      );
      break;
    }
  }
  return List.unmodifiable(media);
}

/// Whether [text] names exactly [file]: nothing of a longer path around it.
bool _names(String text, String file) {
  for (var at = text.indexOf(file); at >= 0; at = text.indexOf(file, at + 1)) {
    final before = at == 0 ? ' ' : text[at - 1];
    final end = at + file.length;
    final after = end == text.length ? ' ' : text[end];
    if (RegExp(r'\s').hasMatch(before) && RegExp(r'[\s,;]').hasMatch(after)) {
      return true;
    }
  }
  return false;
}

/// The path behind a handle [openCodeGeneratedMedia] made; null for any other.
String? openCodeGeneratedPath(AttachmentRef ref) {
  final id = ref.content.id;
  if (!id.startsWith(_scheme)) return null;
  try {
    final path = utf8.decode(
      base64Url.decode(base64Url.normalize(id.substring(_scheme.length))),
    );
    return isSafeAbsoluteOpenCodePath(path) ? path : null;
  } on FormatException {
    return null;
  }
}
