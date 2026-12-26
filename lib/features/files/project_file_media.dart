import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../shared/l10n/l10n_context.dart';
import '../../shared/media/audio_file.dart';
import '../../shared/media/audio_playback.dart';
import '../../shared/media/video_file.dart';
import '../../shared/rendering/markdown_image_scope.dart';
import '../../shared/rendering/markdown_image_source.dart';
import '../../shared/rendering/markdown_media_player.dart';
import '../../shared/sessions/session_project_files.dart';
import '../../shared/widgets/audio_player_card.dart';
import 'project_file_export.dart';
import 'project_file_notice.dart';
import 'project_files_controller.dart';

/// What a project file shows as, going by its name; its bytes confirm it
/// before anything is drawn or played (#690).
enum ProjectFileMediaKind { image, audio, video }

const _pictures = {'png', 'jpg', 'jpeg', 'gif', 'webp'};

/// An audio without a player ([audio] false), or a video that neither the app
/// nor the device plays (not in [videos]), is any other file.
ProjectFileMediaKind? projectFileMediaKind(
  String name, {
  required bool audio,
  Set<String> videos = const {},
}) {
  if (_pictures.contains(fileExtension(name))) {
    return ProjectFileMediaKind.image;
  }
  if (isVideoFileName(name) && videos.contains(fileExtension(name))) {
    return ProjectFileMediaKind.video;
  }
  return audio && isAudioFileName(name) ? ProjectFileMediaKind.audio : null;
}

/// A project's video (#736), with the player of a video link: the file is
/// read on Play, never before, and leaving it ends all of it. A format the app
/// does not play goes, on Play, to the device's own player.
class ProjectFileVideoView extends StatelessWidget {
  const ProjectFileVideoView({
    super.key,
    required this.files,
    required this.path,
  });

  final ProjectFiles files;
  final String path;

  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: MarkdownImageScope(
        cache: null,
        projectFiles: files,
        child: ProjectFileLinkScope(
          files: files,
          child: MarkdownMediaPlayer(
            key: ValueKey(path),
            owner: files,
            target: LocalMarkdownImage(path),
            maxWidth: 800,
            // The viewer's header has them.
            bare: true,
          ),
        ),
      ),
    ),
  );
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
  ProjectAudioRead? _read;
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

  Future<AudioPlayerMedia?> _load() async {
    try {
      final bytes = await (_read = ProjectAudioRead(
        widget.files,
        widget.path,
      )).result;
      final mime = audioFileMime(_name, bytes);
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
