import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:provider/provider.dart';

import '../../shared/l10n/l10n_context.dart';
import '../../shared/media/audio_file.dart' show fileExtension;
import '../../shared/media/file_export.dart';
import '../../shared/media/video_playback.dart';
import '../../shared/rendering/markdown_image_scope.dart';
import '../../shared/rendering/markdown_image_source.dart';
import '../../shared/rendering/markdown_media_player.dart';
import '../../shared/rendering/render_markdown_image.dart';
import '../../shared/sessions/session_output_media.dart';
import '../files/project_file_export.dart';
import 'attachment_image_viewer.dart';
import 'session_attachment_scope.dart';

/// The pictures a tool returned, small (#695): a tap shows one whole.
class OutputMediaThumbnails extends StatelessWidget {
  const OutputMediaThumbnails({
    super.key,
    required this.media,
    this.more = 0,
    this.onMore,
  });

  static const edge = 64.0;

  final List<AttachmentRef> media;

  /// How many are not shown, behind a button that calls [onMore].
  final int more;
  final VoidCallback? onMore;

  @override
  Widget build(BuildContext context) {
    final facet = SessionAttachmentScope.maybeOf(context);
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(32, 0, 8, 8),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          for (final (index, ref) in media.indexed)
            AttachmentImageThumbnail(
              key: ValueKey('output-media-$index-${ref.id}'),
              attachment: ref,
              facet: facet,
              edge: edge,
              actionsOf: outputMediaActions,
            ),
          if (more > 0)
            TextButton(
              key: const ValueKey('output-media-more'),
              onPressed: onMore,
              child: Text(context.v2L10n.chatMessageToolChainMore(more)),
            ),
        ],
      ),
    );
  }
}

const _extensions = {
  'image/png': '.png',
  'image/jpeg': '.jpg',
  'image/gif': '.gif',
  'image/webp': '.webp',
};

/// Save, Share and Open for a picture whose bytes are on this device.
List<Widget> outputMediaActions(
  BuildContext context,
  AttachmentRef ref,
  AttachmentMedia media,
) {
  final files = MemoryMediaFile(media.bytes);
  final name = ref.name ?? 'image${_extensions[media.mimeType] ?? ''}';
  final actions = projectFileActions(context, files, name);
  return [
    if (actions.isNotEmpty)
      Builder(
        builder: (context) => ProjectFileActionsMenu(
          actions: actions,
          onAction: (action) => unawaited(
            exportProjectFile(
              context,
              files: files,
              path: name,
              action: action,
            ),
          ),
        ),
      ),
  ];
}

/// A picture the call itself was asked to make: large, with its actions.
class GeneratedImage extends StatelessWidget {
  const GeneratedImage({super.key, required this.attachment});

  final AttachmentRef attachment;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: Align(
      child: AttachmentImageThumbnail(
        attachment: attachment,
        facet: SessionAttachmentScope.maybeOf(context),
        edge: 320,
        actionsOf: outputMediaActions,
      ),
    ),
  );
}

/// The files a finished generation saved on the server, one card each (#695).
class GeneratedMediaCards extends StatelessWidget {
  const GeneratedMediaCards({super.key, required this.media});

  final List<AttachmentRef> media;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (final ref in media)
        _GeneratedMediaCard(key: ValueKey('generated-${ref.id}'), media: ref),
    ],
  );
}

class _GeneratedMediaCard extends StatelessWidget {
  const _GeneratedMediaCard({super.key, required this.media});

  final AttachmentRef media;

  bool get _video => media.mimeType.startsWith('video/');

  void _export(
    BuildContext context,
    OutputMediaFile file,
    FileExportAction action,
  ) => unawaited(
    exportProjectFile(
      context,
      files: file.files,
      path: file.path,
      action: action,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final l10n = context.v2L10n;
    final theme = Theme.of(context);
    final file = SessionAttachmentScope.of(context)?.outputFile?.call(media);
    final actions = file == null
        ? const <FileExportAction>{}
        : projectFileActions(context, file.files, file.path);
    // The device's own player; where it has none, the file is saved.
    final play = !_video
        ? null
        : actions.contains(FileExportAction.open)
        ? FileExportAction.open
        : actions.contains(FileExportAction.save)
        ? FileExportAction.save
        : null;
    final images = MarkdownImageScope.maybeOf(context);
    final playsHere =
        _video &&
        file != null &&
        (context.read<VideoPlaybackPort?>()?.extensions.contains(
              fileExtension(file.path),
            ) ??
            false);
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 4),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(_video ? Symbols.movie : Symbols.image, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    media.name ?? media.mimeType,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall,
                  ),
                ),
              ],
            ),
            if (file == null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  l10n.attachmentPreviewUnavailable,
                  style: theme.textTheme.bodySmall,
                ),
              )
            else if (playsHere)
              MarkdownImageScope(
                cache: null,
                projectFiles: file.files,
                child: MarkdownMediaPlayer(
                  owner: (PageStorage.maybeOf(context), media.id),
                  target: LocalMarkdownImage(file.path),
                  label: media.name ?? '',
                  bare: true,
                ),
              )
            else if (!_video && images?.cache != null)
              MarkdownImageScope(
                cache: images!.cache,
                projectFiles: file.files,
                child: MarkdownTimelineImage(
                  rawSrc: file.path
                      .split('/')
                      .map(Uri.encodeComponent)
                      .join('/'),
                  alt: media.name,
                  layout: MarkdownImageLayout.standalone,
                  autoLoadStandalone: loadsByItself(file),
                ),
              ),
            if (file != null)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: Wrap(
                  spacing: 8,
                  children: [
                    if (play != null && !playsHere)
                      FilledButton.tonalIcon(
                        key: const ValueKey('generated-play'),
                        onPressed: () => _export(context, file, play),
                        icon: const Icon(Symbols.play_arrow),
                        label: Text(l10n.outputMediaPlayVideo),
                      ),
                    ProjectFileActionButtons(
                      actions: _video && !playsHere
                          ? actions.difference({FileExportAction.open})
                          : actions,
                      onAction: (action) => _export(context, file, action),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Whether a generated picture shows without a tap: only one of the session's
/// own project. For any other the server opens its folder as a project, which
/// it then lists and whose configured MCP servers it starts.
bool loadsByItself(OutputMediaFile file) => file.inProject;
