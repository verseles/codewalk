import 'dart:async';
import 'dart:typed_data';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:provider/provider.dart';

import '../l10n/generated/v2_localizations.dart';
import '../l10n/l10n_context.dart';
import '../media/audio_file.dart';
import '../media/audio_playback.dart';
import '../media/last_sound.dart';
import '../sessions/session_project_files.dart';
import '../widgets/audio_player_card.dart';
import 'file_path_markdown.dart';
import 'markdown_image_loader.dart';
import 'markdown_image_scope.dart';
import 'markdown_image_source.dart';
import 'markdown_link_opener.dart';

/// Opens the player of an audio linked inside a sentence (#732). Closing it
/// stops the audio.
Future<void> showMarkdownAudio(
  BuildContext context,
  MarkdownImageTarget target, {
  String label = '',
}) {
  final scope = MarkdownImageScope.maybeOf(context);
  final links = FileLinkScope.maybeOf(context);
  final player = MarkdownAudioPlayer(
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

typedef _Read = ({Future<AudioPlayerMedia> result, void Function() cancel});

/// One audio of a body, shared by the widgets that follow each other in its
/// place: an answer that completes builds its body anew, and neither the
/// sound nor the read under way may be lost then.
class _Audio extends ChangeNotifier {
  _Audio._(this._key, this._playback) {
    final playback = _playback;
    if (playback == null) return;
    _follow(playback.current);
    _updates = playback.updates.listen(_follow);
    _sound = LastSound.of(playback)..addListener(_asked);
  }

  factory _Audio.of(Object key, AudioPlaybackPort? playback) =>
      _all.putIfAbsent(key, () => _Audio._(key, playback)).._players += 1;

  static final _all = <Object, _Audio>{};
  static int _made = 0;

  final Object _key;
  final AudioPlaybackPort? _playback;
  LastSound? _sound;
  StreamSubscription<AudioPlaybackState>? _updates;
  int _players = 0;
  _Read? _read;

  final id = 'markdown-audio:${_made++}';
  Object? failure;
  bool active = false;
  bool errored = false;

  /// Which try this is.
  int attempt = 0;

  bool get reading => _read != null;

  /// The bytes [read] brings; null when they fail, which stays until [retry],
  /// or when another audio was asked for first.
  Future<AudioPlayerMedia?> load(_Read read) async {
    _read = read;
    notifyListeners();
    AudioPlayerMedia? media;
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
  void retry(_Read Function() start) {
    failure = null;
    attempt++;
    notifyListeners();
    unawaited(_sound?.toggle(id, () => load(start())));
  }

  void _drop() {
    final read = _read;
    _read = null;
    read?.cancel();
  }

  /// Another audio was asked for: this one's read is of no use.
  void _asked() {
    if (_read == null || _sound!.isReading(id)) return;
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

  /// One widget less; without any the audio stops and is forgotten.
  void leave() {
    if (--_players > 0) return;
    _all.remove(_key);
    unawaited(_updates?.cancel());
    _sound?.removeListener(_asked);
    unawaited(_playback?.stop(id: id));
    _drop();
    dispose();
  }
}

/// The player of an audio link (#732). It reads the project's file, or asks
/// the web address, on Play and never before. It stays while its audio plays,
/// even scrolled away, and leaving it otherwise stops the audio.
class MarkdownAudioPlayer extends StatefulWidget {
  const MarkdownAudioPlayer({
    super.key,
    required this.owner,
    required this.target,
    this.place = 0,
    this.label = '',
  });

  /// The body this player is in; with [target] and [place], those of its key.
  final Object owner;

  /// Which of the players of the same audio in that body.
  final int place;
  final MarkdownImageTarget target;

  /// The link's words; the file's name when empty.
  final String label;

  @override
  State<MarkdownAudioPlayer> createState() => _MarkdownAudioPlayerState();
}

class _MarkdownAudioPlayerState extends State<MarkdownAudioPlayer>
    with AutomaticKeepAliveClientMixin {
  _Audio? _bound;
  Object? _identity;
  MarkdownImageScope? _scope;

  _Audio get _audio => _bound!;

  @override
  bool get wantKeepAlive => switch (_bound) {
    final audio? => audio.reading || audio.active,
    null => false,
  };

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scope = _scope = MarkdownImageScope.maybeOf(context);
    final playback = context.read<AudioPlaybackPort?>();
    final target = widget.target;
    final identity = (
      widget.owner,
      playback,
      // The same path in another project is another audio.
      target is LocalMarkdownImage ? scope?.projectFiles : null,
      _source(target),
      widget.place,
    );
    if (identity == _identity) return;
    _identity = identity;
    _leave();
    _bound = _Audio.of(identity, playback)..addListener(_changed);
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
    _leave();
    super.dispose();
  }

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

  _Read _read() {
    final name = _fileName;
    _Read checked(Future<Uint8List> bytes, void Function() cancel) => (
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

  /// Why the audio does not play, and whether another try may.
  (String, bool) _explain(V2Localizations l, Object failure) =>
      switch (failure) {
        ProjectFileException(failure: ProjectFileFailure.tooLarge) ||
        MarkdownImageException(
          failure: MarkdownImageFailure.tooLarge,
        ) => (l.filesAudioTooLarge, false),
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
        _ => (l.markdownAudioLoadFailed, true),
      };

  Future<void> _openExternal(Uri uri) async =>
      await (_scope?.onOpenExternal?.call(uri) ??
          openExternalMarkdownLink(context, '$uri'));

  /// Under a player that failed: another try, and the browser for a link.
  Widget? _recovery(V2Localizations l, {required bool retry, Uri? uri}) {
    if (!retry && uri == null) return null;
    final style = TextButton.styleFrom(minimumSize: const Size(48, 48));
    return Wrap(
      spacing: 4,
      children: [
        if (retry)
          TextButton(
            key: const ValueKey('markdown-audio-retry'),
            style: style,
            onPressed: () => _audio.retry(_read),
            child: Text(l.attachmentRetry),
          ),
        if (uri != null)
          TextButton(
            key: const ValueKey('markdown-audio-open-external'),
            style: style,
            onPressed: () => unawaited(_openExternal(uri)),
            child: Text(l.markdownImageOpenExternal),
          ),
      ],
    );
  }

  /// What the link itself offered: the browser, or the file's own actions.
  Widget? _more(V2Localizations l) {
    switch (widget.target) {
      case ExternalMarkdownImage(:final uri):
        return IconButton(
          key: const ValueKey('markdown-audio-browser'),
          tooltip: l.markdownImageOpenExternal,
          onPressed: () => unawaited(_openExternal(uri)),
          icon: const Icon(Symbols.open_in_new, size: 20),
        );
      case LocalMarkdownImage(:final relativePath):
        final menu = FileLinkScope.maybeOf(context)?.onMenu;
        if (menu == null) return null;
        return Builder(
          builder: (context) => IconButton(
            key: const ValueKey('markdown-audio-menu'),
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

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final l = context.v2L10n;
    final target = widget.target;
    final uri = target is ExternalMarkdownImage ? target.uri : null;
    final failure = _audio.failure;
    final (note, retry) = failure == null
        ? (null, false)
        : _explain(l, failure);
    final footer = failure != null || _audio.errored
        ? _recovery(l, retry: retry, uri: uri)
        : null;
    final name = widget.label.isEmpty ? _fileName : widget.label;
    return Align(
      alignment: AlignmentDirectional.centerStart,
      heightFactor: 1,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: SelectionContainer.disabled(
          child: Semantics(
            container: true,
            explicitChildNodes: true,
            label: '${l.composerAttachAudio}: $name',
            child: AudioPlayerCard(
              key: ValueKey((_audio.id, _audio.attempt)),
              playerId: _audio.id,
              keyId: _source(target),
              name: name,
              unavailable: failure != null,
              unavailableNote: note,
              trailing: footer == null || uri == null ? _more(l) : null,
              footer: footer,
              load: () => _audio.load(_read()),
            ),
          ),
        ),
      ),
    );
  }
}
