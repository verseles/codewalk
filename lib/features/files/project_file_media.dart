import 'dart:async';
import 'dart:typed_data';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../shared/l10n/l10n_context.dart';
import '../../shared/media/attachment_sniff.dart';
import '../../shared/media/audio_playback.dart';
import '../../shared/rendering/markdown_image_source.dart';
import '../../shared/sessions/session_project_files.dart';
import '../../shared/widgets/audio_player_card.dart';
import 'project_file_notice.dart';
import 'project_files_controller.dart';

/// What a project file shows as, going by its name; its bytes confirm it
/// before anything is drawn or played (#690).
enum ProjectFileMediaKind { image, audio }

/// The most bytes of a project's audio read to play it.
const maxProjectAudioBytes = 20 * 1024 * 1024;

const _pictures = {'png', 'jpg', 'jpeg', 'gif', 'webp'};
const _audios = {'mp3', 'm4a', 'wav', 'ogg', 'opus', 'flac', 'aac'};

/// Without a player ([audio] false) an audio is any other file.
ProjectFileMediaKind? projectFileMediaKind(String name, {required bool audio}) {
  final extension = _extension(name);
  if (_pictures.contains(extension)) return ProjectFileMediaKind.image;
  return audio && _audios.contains(extension)
      ? ProjectFileMediaKind.audio
      : null;
}

String _extension(String name) =>
    name.substring(name.lastIndexOf('.') + 1).toLowerCase();

/// The type of the audio in [bytes]; null when they are none, whatever the
/// [name] says.
String? projectAudioMime(String name, Uint8List bytes) {
  // UTF-16 text starts like an MPEG frame.
  if (bytes.length >= 2 && bytes[0] == 0xFF && bytes[1] == 0xFE) return null;
  final head = bytes.length > 64 ? Uint8List.sublistView(bytes, 0, 64) : bytes;
  // Asked without the name, which the sniffer would believe.
  final mime = sniffAttachmentMime(head, byteSize: bytes.length);
  final extension = _extension(name);
  // An MPEG-4 file of any brand: its name alone says it holds only sound.
  if (extension == 'm4a' &&
      head.length >= 8 &&
      String.fromCharCodes(head, 4, 8) == 'ftyp') {
    return 'audio/mp4';
  }
  if (!mime.startsWith('audio/')) return null;
  return mime == 'audio/mpeg' && extension == 'aac' ? 'audio/aac' : mime;
}

/// A project's audio: a player that reads the file on Play, never before, and
/// stops when it is left.
class ProjectFileAudioView extends StatefulWidget {
  const ProjectFileAudioView({
    super.key,
    required this.files,
    required this.path,
    this.actions,
  });

  final ProjectFiles files;
  final String path;

  /// What can still be done with an audio that could not be read.
  final Widget? actions;

  @override
  State<ProjectFileAudioView> createState() => _ProjectFileAudioViewState();
}

class _ProjectFileAudioViewState extends State<ProjectFileAudioView> {
  late final AudioPlaybackPort? _playback;

  /// This view's own, so leaving it stops no other audio.
  late final _playerId = 'project-file:${identityHashCode(this)}';
  late final _name = projectFileName(
    widget.path,
    windows: !widget.files.root.startsWith('/'),
  );
  ProjectFileRead<ProjectFileBytes>? _read;
  ProjectFileFailure? _failure;

  @override
  void initState() {
    super.initState();
    _playback = context.read<AudioPlaybackPort?>();
  }

  @override
  void dispose() {
    _read?.cancel();
    unawaited(_playback?.stop(id: _playerId));
    super.dispose();
  }

  Future<Uint8List> _bytes(int maxBytes) async =>
      (await (_read = widget.files.read(
        widget.path,
        maxBytes: maxBytes,
      )).result).bytes;

  /// A server that tells no file sizes refuses the audio's own cap; what it
  /// gives a picture it gives an audio too.
  Future<Uint8List> _audioBytes() async {
    try {
      return await _bytes(maxProjectAudioBytes);
    } on ProjectFileException catch (refused) {
      if (refused.failure != ProjectFileFailure.incompatible || !mounted) {
        rethrow;
      }
      try {
        return await _bytes(maxMarkdownImageBytes);
      } on ProjectFileException catch (error) {
        throw error.failure == ProjectFileFailure.tooLarge ? refused : error;
      }
    }
  }

  Future<AudioPlayerMedia?> _load() async {
    try {
      final bytes = await _audioBytes();
      final mime = projectAudioMime(_name, bytes);
      return mime == null ? null : (bytes: bytes, mimeType: mime);
    } on Object catch (error) {
      if (mounted) {
        setState(
          () => _failure = error is ProjectFileException
              ? error.failure
              : ProjectFileFailure.unavailable,
        );
      }
      return null;
    } finally {
      _read = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.v2L10n;
    if (_failure case final failure?) {
      return ProjectFileNotice(
        text: failure == ProjectFileFailure.tooLarge
            ? l.filesAudioTooLarge
            : readFailureText(l, failure),
        onRetry: readMayPass(failure)
            ? () => setState(() => _failure = null)
            : null,
        actions: failure == ProjectFileFailure.notFound ? null : widget.actions,
      );
    }
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: AudioPlayerCard(
            playerId: _playerId,
            keyId: 'file',
            name: _name,
            unavailableNote: l.attachmentAudioUnavailable,
            load: _load,
          ),
        ),
      ),
    );
  }
}
