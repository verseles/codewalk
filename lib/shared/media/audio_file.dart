import 'dart:typed_data';

import '../rendering/markdown_image_loader.dart';
import '../rendering/markdown_image_source.dart';
import '../sessions/session_project_files.dart';
import 'attachment_sniff.dart';

/// The most bytes of an audio read to play it, from a project or a link.
const maxAudioFileBytes = 20 * 1024 * 1024;

/// The audios the app plays, by extension.
const audioFileExtensions = {'mp3', 'm4a', 'wav', 'ogg', 'opus', 'flac', 'aac'};

String fileExtension(String name) =>
    name.substring(name.lastIndexOf('.') + 1).toLowerCase();

/// Whether [name] says it is an audio; its bytes confirm it later.
bool isAudioFileName(String name) =>
    name.contains('.') && audioFileExtensions.contains(fileExtension(name));

/// The type of the audio in [bytes]; null when they are none, whatever the
/// [name] says.
String? audioFileMime(String name, Uint8List bytes) {
  // UTF-16 text starts like an MPEG frame.
  if (bytes.length >= 2 && bytes[0] == 0xFF && bytes[1] == 0xFE) return null;
  final head = bytes.length > 64 ? Uint8List.sublistView(bytes, 0, 64) : bytes;
  // Asked without the name, which the sniffer would believe.
  final mime = sniffAttachmentMime(head, byteSize: bytes.length);
  final extension = fileExtension(name);
  // An MPEG-4 file of any brand: its name alone says it holds only sound.
  if (extension == 'm4a' &&
      head.length >= 8 &&
      String.fromCharCodes(head, 4, 8) == 'ftyp') {
    return 'audio/mp4';
  }
  if (!mime.startsWith('audio/')) return null;
  return mime == 'audio/mpeg' && extension == 'aac' ? 'audio/aac' : mime;
}

/// Reads a project's audio whole, up to [maxAudioFileBytes].
final class ProjectAudioRead {
  ProjectAudioRead(this._files, this._path);

  final ProjectFiles _files;
  final String _path;
  ProjectFileRead<ProjectFileBytes>? _read;
  bool _cancelled = false;

  late final Future<Uint8List> result = _run();

  void cancel() {
    _cancelled = true;
    _read?.cancel();
  }

  Future<Uint8List> _bytes(int maxBytes) async =>
      (await (_read = _files.read(_path, maxBytes: maxBytes)).result).bytes;

  /// A server that tells no file sizes refuses the audio's own cap; what it
  /// gives a picture it gives an audio too.
  Future<Uint8List> _run() async {
    try {
      return await _bytes(maxAudioFileBytes);
    } on ProjectFileException catch (refused) {
      if (refused.failure != ProjectFileFailure.unknownSize || _cancelled) {
        rethrow;
      }
      try {
        return await _bytes(maxMarkdownImageBytes);
      } on ProjectFileException catch (error) {
        throw error.failure == ProjectFileFailure.tooLarge ? refused : error;
      }
    }
  }
}

/// Fetches the audio of an `http`/`https` link (#732) with no credentials,
/// cookies or referrer. An [ExternalImageFetcher] that also is one lets
/// linked audio play; it fails with [MarkdownImageException].
abstract interface class ExternalAudioFetcher {
  MarkdownImageRead<Uint8List> fetchAudio(Uri uri, {required int maxBytes});
}
