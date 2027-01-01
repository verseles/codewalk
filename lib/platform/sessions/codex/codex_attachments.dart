import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_codex/harness_codex.dart';

import '../../../shared/media/attachment_sniff.dart';
import '../../../shared/sessions/server_path.dart';
import '../../../shared/sessions/session_attachments.dart';
import 'codex_files.dart';
import 'codex_servers.dart';

/// Why a prompt could not be put in Codex's terms; the reason is the one the
/// message box knows how to explain.
final class CodexPromptRefused implements Exception {
  const CodexPromptRefused(this.reason);
  final String reason;
}

/// The files of one server's messages, both ways: images travel inside the
/// message, anything else as a file put on the machine and named in it.
final class CodexAttachments implements AttachmentFacet {
  CodexAttachments(this._server, {this.blobs});
  final CodexServer _server;
  final AttachmentBlobRepository? blobs;

  /// All of one message; it goes whole inside a single request.
  static const maxBytes = 20 * 1024 * 1024;
  static const _images = {'image/png', 'image/jpeg', 'image/gif', 'image/webp'};

  Future<List<Json>> encode(
    PromptDraft draft, {
    bool acceptsImages = true,
  }) async {
    final input = <Json>[
      if (draft.text.isNotEmpty) {'type': 'text', 'text': draft.text},
      for (final mention in draft.mentions)
        if (mention.kind.known == MentionKind.skill)
          {'type': 'skill', 'name': mention.label, 'path': mention.target},
    ];
    var total = 0;
    for (final file in draft.attachments) {
      if (file.location case final place?) {
        input.add({'type': 'text', 'text': codexPlaceNote(place)});
        continue;
      }
      final id = file.content.id;
      final store = blobs;
      if (store == null || !id.startsWith('local:')) {
        throw const CodexPromptRefused('attachmentMissing');
      }
      final digest = id.substring('local:'.length);
      final size = await store.byteSizeOf(digest);
      if (size == null || size <= 0) {
        throw const CodexPromptRefused('attachmentMissing');
      }
      if ((total += size) > maxBytes) {
        throw const CodexPromptRefused('attachmentTooLarge');
      }
      final bytes = await store.readBytes(digest, maxBytes: maxBytes);
      if (bytes == null) throw const CodexPromptRefused('attachmentMissing');
      final name = sanitizeAttachmentFilename(file.name ?? 'attachment');
      final mime = sniffAttachmentMime(
        bytes,
        byteSize: bytes.length,
        filename: name,
      );
      if (acceptsImages && _images.contains(mime)) {
        input.add({
          'type': 'image',
          'url': 'data:$mime;base64,${base64.encode(bytes)}',
        });
        continue;
      }
      final own = 'codewalk-${digest.substring(0, 16)}';
      final String folder, path;
      try {
        final client = await _server.link.ready();
        if (client.onWindows) {
          // It has no `/tmp`, and tells no folder but Codex's own.
          final home = client.codexHome;
          if (home == null) throw const CodexPromptRefused('uploadFailed');
          folder = resolveServerPath(home, 'tmp/$own');
          path = resolveServerPath(folder, name);
        } else {
          folder = '/tmp/$own';
          path = '$folder/$name';
        }
        await _server.link.call('fs/createDirectory', {
          'path': folder,
          'recursive': true,
        });
        await _server.link.call('fs/writeFile', {
          'path': path,
          'dataBase64': base64.encode(bytes),
        }, timeout: const Duration(minutes: 5));
      } on CodexCallException {
        throw const CodexPromptRefused('uploadFailed');
      }
      input.add({'type': 'text', 'text': codexFileNote(path)});
    }
    return input;
  }

  @override
  Future<AttachmentMedia?> read(AttachmentRef ref) async {
    final id = ref.content.id;
    final media = _server.sessions.media;
    if (media.dataUrlOf(id) case final url?) {
      try {
        final data = UriData.parse(url);
        return AttachmentMedia(
          bytes: data.contentAsBytes(),
          mimeType: ref.mimeType,
        );
      } on FormatException {
        return null;
      }
    }
    final path = media.pathOf(id);
    if (path == null) return null;
    try {
      final info = await codexFileInfo(_server, path);
      if (info == null || (info.size ?? 0) > maxBytes) return null;
      return AttachmentMedia(
        bytes: await codexReadFile(_server, path),
        mimeType: ref.mimeType,
      );
    } on CodexCallException {
      return null;
    } on FormatException {
      return null;
    }
  }
}
