import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_ssh/codewalk_ssh.dart' show shellCommand;
import 'package:codewalk_ssh/detached.dart' show isRunId;

import '../../../shared/media/attachment_sniff.dart';
import '../../../shared/sessions/command_ids.dart';
import '../../../shared/sessions/session_attachments.dart';
import 'host_files.dart';
import 'host_servers.dart';
import 'host_workspace_sftp.dart';

final class HostPromptRefused implements Exception {
  const HostPromptRefused(this.reason);
  final String reason;
}

/// An image that goes in the prompt itself.
typedef HostImage = ({String mimeType, List<int> bytes});

typedef HostUploadTarget = ({String stateHome, HostWorkspace files});
typedef HostUploadOpener = Future<HostUploadTarget> Function();
typedef HostPreparedPrompt = ({String text, List<HostImage> images});
typedef HostAttachmentRejector =
    Future<String?> Function({
      required Uint8List bytes,
      required String mimeType,
      required String filename,
    });

/// Turns staged attachments into the text and images of a prompt.
final class HostAttachments
    implements AttachmentFacet, SessionAttachmentSource {
  HostAttachments({
    required this.blobs,
    required bool Function() usable,
    HostUploadOpener? openUploads,
    required this.stateFolder,
    HostAttachmentRejector? reject,
  }) : _usable = usable,
       _openUploads = openUploads,
       _reject = reject;

  HostAttachments.forServer(
    HostServer server, {
    required AttachmentBlobRepository? blobs,
    required bool Function() usable,
    HostAttachmentRejector? reject,
  }) : this(
         blobs: blobs,
         usable: usable,
         openUploads: () => _uploadTarget(server),
         stateFolder: server.stateFolder,
         reject: reject,
       );

  final AttachmentBlobRepository? blobs;

  /// The folder of the harness inside CodeWalk's state on the machine.
  final String stateFolder;
  final bool Function() _usable;
  final HostUploadOpener? _openUploads;
  final HostAttachmentRejector? _reject;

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
  static const _tooLarge = HostPromptRefused('attachmentTooLarge');
  static const _missing = HostPromptRefused('attachmentMissing');
  static const _uploadFailed = HostPromptRefused('uploadFailed');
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

  static Future<HostUploadTarget> _uploadTarget(HostServer server) async {
    final connection = await server.ready();
    final result = await connection.run(
      shellCommand(stateHomeScript, const []),
      timeout: const Duration(seconds: 20),
    );
    if (result.exitCode != 0) throw _uploadFailed;
    final stateHome = utf8.decode(result.stdout);
    if (_control.hasMatch(stateHome) || hostCleanAbsolute(stateHome) == null) {
      throw _uploadFailed;
    }
    return (stateHome: stateHome, files: await hostWorkspaceOver(connection));
  }

  Future<HostPreparedPrompt> encode(
    PromptDraft draft, {
    required String sessionId,
    bool acceptsImages = true,
  }) async {
    if (!_usable()) throw _uploadFailed;
    if (draft.attachments.length > maxComposerAttachments) throw _tooLarge;
    final images = <HostImage>[];
    final notes = <String>[if (draft.text.isNotEmpty) draft.text];
    final pending = <({int index, String name, Uint8List bytes})>[];
    var total = 0;
    for (final file in draft.attachments) {
      if (file.location case final point?) {
        final accuracy = point.accuracyMeters;
        final rawLabel = point.label;
        final label = rawLabel == null ? null : hostLocationLabel(rawLabel);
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
      if (_reject case final reject?) {
        final refused = await reject(
          bytes: bytes,
          mimeType: mime,
          filename: name,
        );
        if (refused != null) throw HostPromptRefused(refused);
      }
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
      if (open == null || !isRunId(sessionId)) throw _uploadFailed;
      var expired = false;
      HostWorkspace? channel;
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
                if (stat?.kind != HostFileKind.file ||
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
      images: List<HostImage>.unmodifiable(images),
    );
  }

  Future<String> _uploadDirectory(
    HostWorkspace files,
    String stateHome,
    String sessionId,
  ) async {
    final clean = hostCleanAbsolute(stateHome);
    if (clean == null || _control.hasMatch(clean)) throw _uploadFailed;

    // XDG_STATE_HOME may itself be a symlink or live under one. Once its
    // location is resolved, all CodeWalk-owned segments must be private
    // directories and may never be symlinks.
    var directory = await _ensureStateHome(files, clean);
    for (final segment in ['codewalk', stateFolder, sessionId, 'uploads']) {
      directory = hostWorkspaceChild(directory, segment);
      await _mkdirIfMissing(files, directory);
      final stat = await files.lstat(directory);
      if (stat?.kind != HostFileKind.directory ||
          stat?.permissions != 0x1C0 ||
          await files.canonical(directory) != directory) {
        throw _uploadFailed;
      }
    }
    return directory;
  }

  static Future<String> _ensureStateHome(
    HostWorkspace files,
    String path,
  ) async {
    if (await files.lstat(path) != null) {
      final at = await files.canonical(path);
      if (at == null ||
          hostCleanAbsolute(at) != at ||
          _control.hasMatch(at) ||
          (await files.lstat(at))?.kind != HostFileKind.directory) {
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
    final at = hostWorkspaceChild(parent, path.substring(slash + 1));
    await _mkdirIfMissing(files, at);
    return _ensureStateHome(files, at);
  }

  static Future<void> _mkdirIfMissing(HostWorkspace files, String path) async {
    if (await files.lstat(path) != null) return;
    try {
      await files.mkdirPrivate(path);
    } on HostWorkspaceException {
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

String? hostLocationLabel(String raw) {
  final cleaned = raw
      .replaceAll('"', "'")
      .replaceAll(RegExp(r'[\x00-\x1f\x7f]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  if (cleaned.isEmpty) return null;
  final runes = cleaned.runes.toList();
  return String.fromCharCodes(runes.take(200));
}
