import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:provider/provider.dart';

import '../l10n/generated/v2_localizations.dart';
import '../l10n/l10n_context.dart';
import '../media/attachment_sniff.dart' show formatAttachmentBytes;
import '../media/audio_file.dart';
import '../media/audio_playback.dart';
import '../media/file_export.dart';
import '../media/last_sound.dart';
import '../media/last_video.dart';
import '../media/pinned_media.dart';
import '../media/video_file.dart';
import '../media/video_playback.dart';
import '../sessions/session_project_files.dart';
import '../widgets/audio_player_card.dart';
import '../widgets/video_player_card.dart';
import 'file_path_markdown.dart';
import 'markdown_image_loader.dart';
import 'markdown_image_scope.dart';
import 'markdown_image_source.dart';
import 'markdown_link_opener.dart';
import 'markdown_media_source.dart';

/// Opens the player of an audio or a video linked inside a sentence (#732,
/// #736). Closing it stops it.
Future<void> showMarkdownMedia(
  BuildContext context,
  MarkdownImageTarget target, {
  String label = '',
}) {
  final scope = MarkdownImageScope.maybeOf(context);
  final links = FileLinkScope.maybeOf(context);
  final player = MarkdownMediaPlayer(
    owner: Object(),
    target: target,
    label: label,
  );
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Center(
          child: MarkdownImageScope(
            cache: scope?.cache,
            projectFiles: scope?.projectFiles,
            folder: scope?.folder,
            externalFetcher: scope?.externalFetcher,
            onOpenExternal: scope?.onOpenExternal,
            child: links?.around(player) ?? player,
          ),
        ),
      ),
    ),
  );
}

String _source(MarkdownImageTarget target) => switch (target) {
  LocalMarkdownImage(:final relativePath) => relativePath,
  ExternalMarkdownImage(:final uri) => '$uri',
  UnavailableMarkdownImage(:final rawSrc) => rawSrc,
};

/// Bytes that are no audio.
class _NotAudio implements Exception {
  const _NotAudio();
}

typedef _Read<M> = ({Future<M> result, void Function() cancel});

/// One audio or video of a body, shared by the widgets that follow each other
/// in its place: an answer that completes builds its body anew, and neither
/// what plays nor the read under way may be lost then.
class _Media<M> extends ChangeNotifier {
  _Media._(this._key, this._turn) {
    final turn = _turn;
    if (turn == null) return;
    _follow(turn.current);
    _updates = turn.updates?.listen(_follow);
    turn.addListener(_turned);
  }

  static _Media<M> of<M>(Object key, MediaTurn<M>? turn) =>
      (_all.putIfAbsent(key, () => _Media<M>._(key, turn)) as _Media<M>)
        .._players += 1;

  static final _all = <Object, _Media<Object?>>{};
  static int _made = 0;

  final Object _key;
  final MediaTurn<M>? _turn;
  StreamSubscription<AudioPlaybackState>? _updates;
  int _players = 0;
  _Read<M>? _read;

  final id = 'markdown-media:${_made++}';
  Object? failure;
  bool active = false;
  bool errored = false;

  /// The person agreed to a large copy over the mobile network.
  bool agreed = false;

  /// Which try this is.
  int attempt = 0;

  bool get reading => _read != null;

  /// What [read] brings; null when it fails, which stays until [retry], or
  /// when another audio or video was asked for first.
  Future<M?> load(_Read<M> read) async {
    // There is one at a time, and what the one before brought goes with it.
    _drop();
    _read = read;
    notifyListeners();
    M? media;
    Object? error;
    try {
      media = await read.result;
    } on Object catch (caught) {
      error = caught;
    }
    if (_read != read) return null;
    _read = null;
    failure = error;
    notifyListeners();
    return media;
  }

  /// Another try, which plays at once.
  void retry(_Read<M> Function() start) {
    failure = null;
    attempt++;
    notifyListeners();
    unawaited(_turn?.toggle(id, () => load(start())));
  }

  void _drop() {
    final read = _read;
    _read = null;
    read?.cancel();
  }

  /// Another one was asked for: this one's read is of no use.
  void _turned() {
    final turn = _turn!;
    if (turn.updates == null) _follow(turn.current);
    if (_read == null || turn.isReading(id)) return;
    _drop();
    notifyListeners();
  }

  void _follow(AudioPlaybackState state) {
    final mine = state.isActive(id);
    final nowErrored = mine && state.status == AudioPlaybackStatus.error;
    final nowActive =
        mine && !nowErrored && state.status != AudioPlaybackStatus.idle;
    if (nowActive == active && nowErrored == errored) return;
    active = nowActive;
    errored = nowErrored;
    notifyListeners();
  }

  /// One widget less; without any it stops and is forgotten.
  void leave() {
    if (--_players > 0) return;
    _all.remove(_key);
    unawaited(_updates?.cancel());
    _turn?.removeListener(_turned);
    unawaited(_turn?.stop(id: id));
    _drop();
    dispose();
  }
}

/// The player of an audio or video link (#732, #736). It reads the project's
/// file, or asks the web address, on Play and never before. An audio stays
/// while it plays, even scrolled away; leaving it otherwise, and leaving a
/// video, stops it.
class MarkdownMediaPlayer extends StatefulWidget {
  const MarkdownMediaPlayer({
    super.key,
    required this.owner,
    required this.target,
    this.place = 0,
    this.label = '',
    this.maxWidth = 480,
    this.bare = false,
  });

  /// The body this player is in; with [target] and [place], those of its key.
  final Object owner;

  /// Which of the players of the same source in that body.
  final int place;
  final MarkdownImageTarget target;

  /// The link's words; the file's name when empty.
  final String label;
  final double maxWidth;

  /// Whether what is around a video already has its name and actions.
  final bool bare;

  @override
  State<MarkdownMediaPlayer> createState() => _MarkdownMediaPlayerState();
}

class _MarkdownMediaPlayerState extends State<MarkdownMediaPlayer>
    with AutomaticKeepAliveClientMixin {
  _Media<Object?>? _bound;
  Object? _identity;
  MarkdownImageScope? _scope;

  _Media<Object?> get _media => _bound!;
  bool get _video => isVideoFileName(markdownMediaName(widget.target));
  VideoPlaybackPort? _videos;
  PinnedMediaController? _pinned;

  @override
  bool get wantKeepAlive => switch (_bound) {
    // A video holds a decoder: scrolled away it goes unless it fills the
    // screen or the timeline's pinned media bar holds it while playing (#750).
    final media? =>
      (!_video && (media.reading || media.active)) ||
          (_video && (_pinned?.holds(media.id) ?? false)),
    null => false,
  };

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final pinned = PinnedMediaScope.maybeOf(context);
    if (pinned != _pinned) {
      _pinned?.removeListener(_changed);
      _pinned = pinned;
      _pinned?.addListener(_changed);
    }
    final scope = _scope = MarkdownImageScope.maybeOf(context);
    final playback = context.read<AudioPlaybackPort?>();
    final videos = _videos = context.read<VideoPlaybackPort?>();
    final target = widget.target;
    final turn = _video
        ? videos == null
              ? null
              : LastVideo.of(videos, playback)
        : playback == null
        ? null
        : LastSound.of(playback);
    final identity = (
      widget.owner,
      turn,
      // The same path in another project is another file.
      target is LocalMarkdownImage ? scope?.projectFiles : null,
      _source(target),
      widget.place,
    );
    if (identity == _identity) return;
    _identity = identity;
    _leave();
    _bound =
        (_video
              ? _Media.of<StagedVideo>(
                  identity,
                  turn as MediaTurn<StagedVideo>?,
                )
              : _Media.of<AudioPlayerMedia>(
                  identity,
                  turn as MediaTurn<AudioPlayerMedia>?,
                ))
          ..addListener(_changed);
    updateKeepAlive();
  }

  void _changed() {
    setState(() {});
    updateKeepAlive();
  }

  void _leave() {
    _bound?.removeListener(_changed);
    _bound?.leave();
  }

  @override
  void dispose() {
    _pinned?.removeListener(_changed);
    _leave();
    super.dispose();
  }

  String get _extension => fileExtension(markdownMediaName(widget.target));

  String get _fileName {
    final target = widget.target;
    if (target is! ExternalMarkdownImage) return target.fallbackLabel;
    final path = target.uri.path;
    final name = path.substring(path.lastIndexOf('/') + 1);
    try {
      return Uri.decodeComponent(name);
    } on Object {
      return name;
    }
  }

  _Read<AudioPlayerMedia> _readAudio() {
    final name = _fileName;
    _Read<AudioPlayerMedia> checked(
      Future<Uint8List> bytes,
      void Function() cancel,
    ) => (
      result: bytes.then((data) {
        final mime = audioFileMime(name, data);
        if (mime == null) throw const _NotAudio();
        return (bytes: data, mimeType: mime);
      }),
      cancel: cancel,
    );
    switch ((widget.target, _scope)) {
      case (
        LocalMarkdownImage(:final relativePath),
        MarkdownImageScope(:final projectFiles?),
      ):
        final read = ProjectAudioRead(projectFiles, relativePath);
        return checked(read.result, read.cancel);
      case (
        ExternalMarkdownImage(:final fetchUri),
        MarkdownImageScope(:final ExternalAudioFetcher externalFetcher),
      ):
        final read = externalFetcher.fetchAudio(
          fetchUri,
          maxBytes: maxAudioFileBytes,
        );
        return checked(read.result, read.cancel);
      default:
        return checked(
          Future.error(
            const MarkdownImageException(MarkdownImageFailure.unavailable),
          ),
          () {},
        );
    }
  }

  _Read<StagedVideo> _readVideo(VideoPlaybackPort port) {
    final scope = _scope;
    // The read may outlive this widget, not its video.
    final last = LastVideo.of(port, context.read<AudioPlaybackPort?>());
    final read = VideoRead(
      port,
      switch ((widget.target, scope)) {
        (
          LocalMarkdownImage(:final relativePath),
          MarkdownImageScope(:final projectFiles?),
        ) =>
          projectVideo(projectFiles, relativePath),
        (
          ExternalMarkdownImage(:final fetchUri),
          MarkdownImageScope(:final ExternalVideoFetcher externalFetcher),
        ) =>
          webVideo(externalFetcher, fetchUri),
        _ => (
          limit: maxVideoFileBytes,
          download: (_) => ProjectFileRead.stale(),
        ),
      },
      extension: _extension,
      onMobileNetwork: _media.agreed
          ? null
          : context.read<FileExportPort?>()?.onMobileNetwork,
      onProgress: (part) => last.progress = part,
    );
    return (result: read.result, cancel: read.cancel);
  }

  void _retry({bool agreed = false}) {
    if (agreed) _media.agreed = true;
    switch (_media) {
      case final _Media<StagedVideo> video:
        video.retry(() => _readVideo(_videos!));
      case final _Media<AudioPlayerMedia> audio:
        audio.retry(_readAudio);
    }
  }

  /// Why it does not play, and whether another try may.
  (String, bool) _explain(V2Localizations l, Object failure) =>
      switch (failure) {
        ProjectFileException(failure: ProjectFileFailure.tooLarge) ||
        MarkdownImageException(
          failure: MarkdownImageFailure.tooLarge,
        ) => (l.filesAudioTooLarge, false),
        VideoTooLarge(:final limit, :final sizeless) => (
          [
            if (sizeless) l.filesIncompatible,
            l.markdownVideoTooLarge(limit ~/ (1024 * 1024)),
          ].join(' '),
          false,
        ),
        MobileVideo(:final size) => (
          l.filesMobileData(
            size == null
                ? '> ${formatAttachmentBytes(mobileExportBytes)}'
                : formatAttachmentBytes(size),
          ),
          true,
        ),
        NotVideo() => (l.markdownVideoInvalid, true),
        // The browser does not tell a refusal from a broken network.
        MarkdownImageException(failure: MarkdownImageFailure.network)
            when _video && kIsWeb =>
          (l.markdownVideoBlocked, true),
        ProjectFileException(failure: ProjectFileFailure.unknownSize) => (
          l.filesIncompatible,
          false,
        ),
        // The agent may still be writing it.
        ProjectFileException(failure: ProjectFileFailure.notFound) => (
          l.filesNotFound,
          true,
        ),
        _NotAudio() => (l.markdownAudioInvalid, true),
        _ => (
          _video ? l.markdownVideoLoadFailed : l.markdownAudioLoadFailed,
          true,
        ),
      };

  String get _keys => _video ? 'markdown-video' : 'markdown-audio';

  Future<void> _openExternal(Uri uri) async =>
      await (_scope?.onOpenExternal?.call(uri) ??
          openExternalMarkdownLink(context, '$uri'));

  /// Under a player that failed: another try, and the browser for a link.
  Widget? _recovery(V2Localizations l, {required bool retry, Uri? uri}) {
    if (!retry && uri == null) return null;
    final asks = _media.failure is MobileVideo;
    final style = TextButton.styleFrom(minimumSize: const Size(48, 48));
    return Wrap(
      spacing: 4,
      children: [
        if (retry)
          TextButton(
            key: ValueKey('$_keys-retry'),
            style: style,
            onPressed: () => _retry(agreed: asks),
            child: Text(asks ? l.filesExportContinue : l.attachmentRetry),
          ),
        if (uri != null)
          TextButton(
            key: ValueKey('$_keys-open-external'),
            style: style,
            onPressed: () => unawaited(_openExternal(uri)),
            child: Text(l.markdownImageOpenExternal),
          ),
      ],
    );
  }

  /// What the link itself offered: the browser, or the file's own actions.
  Widget? _more(V2Localizations l) {
    if (widget.bare) return null;
    switch (widget.target) {
      case ExternalMarkdownImage(:final uri):
        return IconButton(
          key: ValueKey('$_keys-browser'),
          tooltip: l.markdownImageOpenExternal,
          onPressed: () => unawaited(_openExternal(uri)),
          icon: const Icon(Symbols.open_in_new, size: 20),
        );
      case LocalMarkdownImage(:final relativePath):
        final menu = FileLinkScope.maybeOf(context)?.onMenu;
        if (menu == null) return null;
        return Builder(
          builder: (context) => IconButton(
            key: ValueKey('$_keys-menu'),
            tooltip: l.filesMoreActions,
            onPressed: () {
              final box = context.findRenderObject()! as RenderBox;
              menu(
                context,
                relativePath,
                box.localToGlobal(box.size.center(Offset.zero)),
              );
            },
            icon: const Icon(Symbols.more_vert, size: 20),
          ),
        );
      case UnavailableMarkdownImage():
        return null;
    }
  }

  /// The device's own player, for a video this app has none for.
  VoidCallback? _handOver() {
    switch (widget.target) {
      case ExternalMarkdownImage(:final uri):
        return () => unawaited(_openExternal(uri));
      case LocalMarkdownImage(:final relativePath):
        final links = FileLinkScope.maybeOf(context);
        return links == null || !links.handsOver.contains(_extension)
            ? null
            : () => links.onPlay?.call(context, relativePath);
      case UnavailableMarkdownImage():
        return null;
    }
  }

  Widget _videoCard(V2Localizations l, String name, Uri? uri) {
    final port = _videos;
    final plays = port?.extensions.contains(_extension) ?? false;
    if (port == null || !plays) {
      return VideoHandOverCard(
        name: name,
        onPlay: _handOver(),
        trailing: _more(l),
      );
    }
    final failure = _media.failure;
    final (note, retry) = failure != null
        ? _explain(l, failure)
        : _media.errored
        ? (l.markdownVideoUnplayable, true)
        : (null, false);
    return VideoPlayerCard(
      key: ValueKey((_media.id, _media.attempt)),
      playerId: _media.id,
      keyId: _source(widget.target),
      name: name,
      titled: !widget.bare,
      problem: note,
      footer: note == null ? null : _recovery(l, retry: retry, uri: uri),
      trailing: _more(l),
      load: () => (_media as _Media<StagedVideo>).load(_readVideo(port)),
    );
  }

  Widget _audioCard(V2Localizations l, String name, Uri? uri) {
    final failure = _media.failure;
    final (note, retry) = failure == null
        ? (null, false)
        : _explain(l, failure);
    final footer = failure != null || _media.errored
        ? _recovery(l, retry: retry, uri: uri)
        : null;
    return AudioPlayerCard(
      key: ValueKey((_media.id, _media.attempt)),
      playerId: _media.id,
      keyId: _source(widget.target),
      name: name,
      unavailable: failure != null,
      unavailableNote: note,
      trailing: footer == null || uri == null ? _more(l) : null,
      footer: footer,
      load: () => (_media as _Media<AudioPlayerMedia>).load(_readAudio()),
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final l = context.v2L10n;
    final target = widget.target;
    final uri = target is ExternalMarkdownImage ? target.uri : null;
    final name = widget.label.isEmpty ? _fileName : widget.label;
    return Align(
      alignment: AlignmentDirectional.centerStart,
      heightFactor: 1,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: widget.maxWidth),
        child: SelectionContainer.disabled(
          child: Semantics(
            container: true,
            explicitChildNodes: true,
            label:
                '${_video ? l.modelInputVideo : l.composerAttachAudio}: $name',
            child: _video ? _videoCard(l, name, uri) : _audioCard(l, name, uri),
          ),
        ),
      ),
    );
  }
}
