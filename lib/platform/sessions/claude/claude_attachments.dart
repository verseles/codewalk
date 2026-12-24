import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_claude/harness_claude.dart';

import '../../../shared/media/attachment_sniff.dart';
import '../../../shared/sessions/command_ids.dart';
import '../../../shared/sessions/session_attachments.dart';
import 'claude_files.dart';
import 'claude_servers.dart';
import 'claude_workspace_sftp.dart';

final class ClaudePromptRefused implements Exception {
  const ClaudePromptRefused(this.reason);
  final String reason;
}

typedef ClaudeUploadTarget = ({String stateHome, ClaudeWorkspaceSftp files});
typedef ClaudeUploadOpener = Future<ClaudeUploadTarget> Function();
typedef ClaudePreparedPrompt = ({String text, List<ClaudeImage> images});

/// Turns staged attachments into the text and image inputs to `userLine`.
final class ClaudeAttachments
    implements AttachmentFacet, SessionAttachmentSource {
  ClaudeAttachments({
    required this.blobs,
    required bool Function() usable,
    ClaudeUploadOpener? openUploads,
  }) : _usable = usable,
       _openUploads = openUploads;

  ClaudeAttachments.forServer(
    ClaudeServer server, {
    required AttachmentBlobRepository? blobs,
    required bool Function() usable,
  }) : this(
         blobs: blobs,
         usable: usable,
         openUploads: () => _uploadTarget(server),
       );

  final AttachmentBlobRepository? blobs;
  final bool Function() _usable;
  final ClaudeUploadOpener? _openUploads;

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
      r'''printf '%s' "${XDG_STATE_HOME:-${HOME:?}/.local/state}"''';
  static const _tooLarge = ClaudePromptRefused('attachmentTooLarge');
  static const _missing = ClaudePromptRefused('attachmentMissing');
  static const _uploadFailed = ClaudePromptRefused('uploadFailed');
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

  static Future<ClaudeUploadTarget> _uploadTarget(ClaudeServer server) async {
    final connection = await server.ready();
    final result = await connection.run(
      claudeShellCommand(stateHomeScript, const []),
      timeout: const Duration(seconds: 20),
    );
    if (result.exitCode != 0) throw _uploadFailed;
    final stateHome = utf8.decode(result.stdout);
    if (_control.hasMatch(stateHome) ||
        claudeCleanAbsolute(stateHome) == null) {
      throw _uploadFailed;
    }
    return (
      stateHome: stateHome,
      files: SftpClaudeWorkspace(await connection.sftp()),
    );
  }

  Future<ClaudePreparedPrompt> encode(
    PromptDraft draft, {
    required String sessionId,
    bool acceptsImages = true,
  }) async {
    if (!_usable()) throw _uploadFailed;
    if (draft.attachments.length > maxComposerAttachments) throw _tooLarge;
    final images = <ClaudeImage>[];
    final notes = <String>[if (draft.text.isNotEmpty) draft.text];
    final pending = <({int index, String name, Uint8List bytes})>[];
    var total = 0;
    for (final file in draft.attachments) {
      if (file.location case final point?) {
        final accuracy = point.accuracyMeters;
        final rawLabel = point.label;
        final label = rawLabel == null
            ? null
            : claudeForkNormalizeTitle(rawLabel.replaceAll('"', "'"));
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
        images.add(
          ClaudeImage(mediaType: mime, base64Data: base64.encode(bytes)),
        );
      } else {
        pending.add((index: notes.length, name: name, bytes: bytes));
        notes.add('');
      }
    }
    if (!_usable()) throw _uploadFailed;
    if (pending.isNotEmpty) {
      final open = _openUploads;
      if (open == null || !isClaudeUuid(sessionId)) throw _uploadFailed;
      var expired = false;
      ClaudeWorkspaceSftp? channel;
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
                if (stat?.kind != ClaudeWorkspaceFileKind.file ||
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
      images: List<ClaudeImage>.unmodifiable(images),
    );
  }

  static Future<String> _uploadDirectory(
    ClaudeWorkspaceSftp files,
    String stateHome,
    String sessionId,
  ) async {
    final clean = claudeCleanAbsolute(stateHome);
    if (clean == null || _control.hasMatch(clean)) throw _uploadFailed;

    // XDG_STATE_HOME may itself be a symlink or live under one. Once its
    // location is resolved, all CodeWalk-owned segments must be private
    // directories and may never be symlinks.
    var directory = await _ensureStateHome(files, clean);
    for (final segment in ['codewalk', 'claude', sessionId, 'uploads']) {
      directory = claudeWorkspaceChild(directory, segment);
      await _mkdirIfMissing(files, directory);
      final stat = await files.lstat(directory);
      if (stat?.kind != ClaudeWorkspaceFileKind.directory ||
          stat?.permissions != 0x1C0 ||
          await files.canonical(directory) != directory) {
        throw _uploadFailed;
      }
    }
    return directory;
  }

  static Future<String> _ensureStateHome(
    ClaudeWorkspaceSftp files,
    String path,
  ) async {
    if (await files.lstat(path) != null) {
      final at = await files.canonical(path);
      if (at == null ||
          claudeCleanAbsolute(at) != at ||
          _control.hasMatch(at) ||
          (await files.lstat(at))?.kind != ClaudeWorkspaceFileKind.directory) {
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
    final at = claudeWorkspaceChild(parent, path.substring(slash + 1));
    await _mkdirIfMissing(files, at);
    return _ensureStateHome(files, at);
  }

  static Future<void> _mkdirIfMissing(
    ClaudeWorkspaceSftp files,
    String path,
  ) async {
    if (await files.lstat(path) != null) return;
    try {
      await files.mkdirPrivate(path);
    } on ClaudeWorkspaceSftpException {
      // Another prompt may have created the same directory.
      if (await files.lstat(path) == null) rethrow;
    }
  }

  static String? _localDigest(String id) {
    if (!id.startsWith('local:')) return null;
    final digest = id.substring('local:'.length);
    return _digest.hasMatch(digest) ? digest : null;
  }

  // The transcript projector can keep returned base64 image blocks here and
  // put only the returned opaque ref in the timeline.
  final _transcriptImages = _ImageShelf();

  /// What tools returned, apart: their pictures never push out those the
  /// person sent.
  final _toolImages = _ImageShelf();

  AttachmentRef? rememberTranscriptImage(String id, ClaudeImage image) {
    if (!_usable() ||
        !_imageTypes.contains(image.mediaType) ||
        image.base64Data.isEmpty ||
        image.base64Data.length > maxImageBase64Bytes) {
      return null;
    }
    try {
      final key = requireAttachmentContentId('claude-image:$id');
      final bytes = base64.decode(image.base64Data);
      (isClaudeToolImage(id) ? _toolImages : _transcriptImages).keep(
        key,
        AttachmentMedia(bytes: bytes, mimeType: image.mediaType),
      );
      return AttachmentRef(
        id: id,
        mimeType: image.mediaType,
        kind: const OpenValue.known(AttachmentKind.image),
        availability: const OpenValue.known(AttachmentAvailability.ready),
        content: OutputRef(
          id: key,
          mimeType: image.mediaType,
          sizeBytes: bytes.length,
        ),
      );
    } on FormatException {
      return null;
    } on ArgumentError {
      return null;
    }
  }

  @override
  Future<AttachmentMedia?> read(AttachmentRef ref) async {
    if (!_usable()) return null;
    final id = ref.content.id;
    if (_transcriptImages[id] ?? _toolImages[id] case final image?) {
      return image;
    }
    final digest = _localDigest(id);
    if (digest == null) return null;
    final bytes = await blobs?.readBytes(digest, maxBytes: maxBytes);
    return bytes == null || !_usable()
        ? null
        : AttachmentMedia(bytes: bytes, mimeType: ref.mimeType);
  }
}

/// The latest pictures of one origin.
final class _ImageShelf {
  final _kept = <String, AttachmentMedia>{};
  int _bytes = 0;

  AttachmentMedia? operator [](String id) => _kept[id];

  void keep(String id, AttachmentMedia media) {
    _drop(id);
    _kept[id] = media;
    _bytes += media.bytes.length;
    while (_bytes > ClaudeAttachments.maxBytes || _kept.length > 200) {
      _drop(_kept.keys.first);
    }
  }

  void _drop(String id) => _bytes -= _kept.remove(id)?.bytes.length ?? 0;
}
