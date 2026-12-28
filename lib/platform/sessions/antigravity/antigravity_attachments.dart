import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_ssh/codewalk_ssh.dart' show shellCommand;
import 'package:harness_antigravity/harness_antigravity.dart';

import '../../../shared/media/attachment_sniff.dart';
import '../../../shared/sessions/command_ids.dart';
import '../../../shared/sessions/session_attachments.dart';
import 'antigravity_files.dart';
import 'antigravity_servers.dart';
import 'antigravity_workspace_sftp.dart';

final class AntigravityPromptRefused implements Exception {
  const AntigravityPromptRefused(this.reason);
  final String reason;
}

typedef AntigravityUploadTarget = ({
  String stateHome,
  AntigravityWorkspaceSftp files,
});
typedef AntigravityUploadOpener = Future<AntigravityUploadTarget> Function();
typedef AntigravityPreparedPrompt = ({
  String text,
  List<AntigravityImage> images,
});

/// Turns staged attachments into the text and image inputs to `userLine`.
final class AntigravityAttachments
    implements AttachmentFacet, SessionAttachmentSource {
  AntigravityAttachments({
    required this.blobs,
    required bool Function() usable,
    AntigravityUploadOpener? openUploads,
  }) : _usable = usable,
       _openUploads = openUploads;

  AntigravityAttachments.forServer(
    AntigravityServer server, {
    required AttachmentBlobRepository? blobs,
    required bool Function() usable,
  }) : this(
         blobs: blobs,
         usable: usable,
         openUploads: () => _uploadTarget(server),
       );

  final AttachmentBlobRepository? blobs;
  final bool Function() _usable;
  final AntigravityUploadOpener? _openUploads;

  static const maxBytes = maxInlineAttachmentBytes;
  static const maxImageBase64Bytes = 5000000;
  static const _imageTypes = {
    'image/png',
    'image/jpeg',
    'image/gif',
    'image/webp',
  };
  static final _digest = RegExp(r'^[0-9a-f]{64}$');
  static final _control = RegExp(r'[\x00-\x1f\x7f]');
  static const stateHomeScript =
      r'''printf '%s' "${CODEWALK_STATE_HOME:-${XDG_STATE_HOME:-${HOME:?}/.local/state}}"''';
  static const _tooLarge = AntigravityPromptRefused('attachmentTooLarge');
  static const _missing = AntigravityPromptRefused('attachmentMissing');
  static const _uploadFailed = AntigravityPromptRefused('uploadFailed');
  static const _uploadDeadline = Duration(minutes: 5);

  bool get acceptsImages => _usable() && blobs != null;
  bool get acceptsFiles => _usable() && blobs != null && _openUploads != null;
  bool get acceptsAudio => acceptsFiles;
  bool get acceptsLocation => _usable();

  @override
  AttachmentFacet? get attachments => _usable() ? this : null;
  @override
  bool get supportsStageUpload => acceptsFiles;
  @override
  bool get supportsMediaRead => _usable();

  static Future<AntigravityUploadTarget> _uploadTarget(
    AntigravityServer server,
  ) async {
    final connection = await server.ready();
    final result = await connection.run(
      shellCommand(stateHomeScript, const []),
      timeout: const Duration(seconds: 20),
    );
    if (result.exitCode != 0) throw _uploadFailed;
    final stateHome = utf8.decode(result.stdout);
    if (_control.hasMatch(stateHome) ||
        antigravityCleanAbsolute(stateHome) == null) {
      throw _uploadFailed;
    }
    return (
      stateHome: stateHome,
      files: await antigravityWorkspaceOver(connection),
    );
  }

  Future<AntigravityPreparedPrompt> encode(
    PromptDraft draft, {
    required String sessionId,
    bool acceptsImages = true,
  }) async {
    if (!_usable()) throw _uploadFailed;
    if (draft.attachments.length > maxComposerAttachments) throw _tooLarge;
    final images = <AntigravityImage>[];
    final notes = <String>[if (draft.text.isNotEmpty) draft.text];
    final pending = <({int index, String name, Uint8List bytes})>[];
    var total = 0;
    for (final file in draft.attachments) {
      if (file.location case final point?) {
        final accuracy = point.accuracyMeters;
        final rawLabel = point.label;
        final label = rawLabel == null
            ? null
            : antigravityLocationLabel(rawLabel);
        notes.add(
          '[Location: ${point.latitude}, ${point.longitude}'
          '${accuracy == null ? '' : ' (±$accuracy m)'}'
          '${label == null ? '' : ' "$label"'}]',
        );
        continue;
      }
      final store = blobs;
      final id = _localDigest(file.content.id);
      if (store == null || id == null) throw _missing;
      final size = await store.byteSizeOf(id);
      if (size == null || size <= 0) throw _missing;
      if ((total += size) > maxBytes) throw _tooLarge;
      final bytes = await store.readBytes(id, maxBytes: size);
      if (bytes == null || bytes.length != size) throw _missing;
      final name = sanitizeAttachmentFilename(file.name ?? 'attachment');
      final mime = sniffAttachmentMime(bytes, byteSize: size, filename: name);
      if (acceptsImages && _imageTypes.contains(mime)) {
        if (((size + 2) ~/ 3) * 4 > maxImageBase64Bytes) throw _tooLarge;
        images.add((mimeType: mime, bytes: bytes));
      } else {
        pending.add((index: notes.length, name: name, bytes: bytes));
        notes.add('');
      }
    }
    if (!_usable()) throw _uploadFailed;
    if (pending.isNotEmpty) {
      final open = _openUploads;
      if (open == null || !isAntigravityId(sessionId)) throw _uploadFailed;
      var expired = false;
      AntigravityWorkspaceSftp? channel;
      await (() async {
            final target = await open();
            final files = channel = target.files;
            final created = <String>[];
            try {
              if (expired || !_usable()) throw _uploadFailed;
              final folder = await _uploadDirectory(
                files,
                target.stateHome,
                sessionId,
              );
              for (final item in pending) {
                if (expired || !_usable()) throw _uploadFailed;
                final path = '$folder/${mintCommandId().value}-${item.name}';
                await files.createFile(path, item.bytes, mode: 0x180);
                created.add(path);
                final stat = await files.lstat(path);
                if (stat?.kind != AntigravityWorkspaceFileKind.file ||
                    stat?.permissions != 0x180 ||
                    stat?.size != item.bytes.length) {
                  throw _uploadFailed;
                }
                notes[item.index] = '[Attached file: $path]';
              }
              if (expired || !_usable()) throw _uploadFailed;
            } on Object {
              if (!expired) {
                for (final path in created) {
                  await files.removeFile(path).onError((_, _) {});
                }
              }
              throw _uploadFailed;
            } finally {
              await files.close();
            }
          })()
          .timeout(
            _uploadDeadline,
            onTimeout: () {
              expired = true;
              channel?.close().ignore();
              throw _uploadFailed;
            },
          )
          .onError((_, _) => throw _uploadFailed);
    }
    return (
      text: notes.join('\n'),
      images: List<AntigravityImage>.unmodifiable(images),
    );
  }

  static Future<String> _uploadDirectory(
    AntigravityWorkspaceSftp files,
    String stateHome,
    String sessionId,
  ) async {
    final clean = antigravityCleanAbsolute(stateHome);
    if (clean == null || _control.hasMatch(clean)) throw _uploadFailed;

    // XDG_STATE_HOME may itself be a symlink or live under one. Once its
    // location is resolved, all CodeWalk-owned segments must be private
    // directories and may never be symlinks.
    var directory = await _ensureStateHome(files, clean);
    for (final segment in ['codewalk', 'antigravity', sessionId, 'uploads']) {
      directory = antigravityWorkspaceChild(directory, segment);
      await _mkdirIfMissing(files, directory);
      final stat = await files.lstat(directory);
      if (stat?.kind != AntigravityWorkspaceFileKind.directory ||
          stat?.permissions != 0x1C0 ||
          await files.canonical(directory) != directory) {
        throw _uploadFailed;
      }
    }
    return directory;
  }

  static Future<String> _ensureStateHome(
    AntigravityWorkspaceSftp files,
    String path,
  ) async {
    if (await files.lstat(path) != null) {
      final at = await files.canonical(path);
      if (at == null ||
          antigravityCleanAbsolute(at) != at ||
          _control.hasMatch(at) ||
          (await files.lstat(at))?.kind !=
              AntigravityWorkspaceFileKind.directory) {
        throw _uploadFailed;
      }
      return at;
    }
    if (path == '/') throw _uploadFailed;
    final slash = path.lastIndexOf('/');
    final parent = await _ensureStateHome(
      files,
      slash == 0 ? '/' : path.substring(0, slash),
    );
    final at = antigravityWorkspaceChild(parent, path.substring(slash + 1));
    await _mkdirIfMissing(files, at);
    return _ensureStateHome(files, at);
  }

  static Future<void> _mkdirIfMissing(
    AntigravityWorkspaceSftp files,
    String path,
  ) async {
    if (await files.lstat(path) != null) return;
    try {
      await files.mkdirPrivate(path);
    } on AntigravityWorkspaceSftpException {
      // Another prompt may have created the same directory.
      if (await files.lstat(path) == null) rethrow;
    }
  }

  static String? _localDigest(String id) {
    if (!id.startsWith('local:')) return null;
    final digest = id.substring('local:'.length);
    return _digest.hasMatch(digest) ? digest : null;
  }

  @override
  Future<AttachmentMedia?> read(AttachmentRef ref) async {
    if (!_usable()) return null;
    final id = ref.content.id;
    final digest = _localDigest(id);
    if (digest == null) return null;
    final bytes = await blobs?.readBytes(digest, maxBytes: maxBytes);
    return bytes == null || !_usable()
        ? null
        : AttachmentMedia(bytes: bytes, mimeType: ref.mimeType);
  }
}

String? antigravityLocationLabel(String raw) {
  final cleaned = raw
      .replaceAll('"', "'")
      .replaceAll(RegExp(r'[\x00-\x1f\x7f]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  if (cleaned.isEmpty) return null;
  final runes = cleaned.runes.toList();
  return String.fromCharCodes(runes.take(200));
}
