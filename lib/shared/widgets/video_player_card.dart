import 'dart:async';

import 'package:flutter/foundation.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:provider/provider.dart';

import '../l10n/l10n_context.dart';
import '../media/audio_playback.dart';
import '../media/last_video.dart';
import '../media/pinned_media.dart';
import '../media/video_playback.dart';
import 'app_indeterminate_progress.dart';
import 'media_scrubber.dart';

/// A video with its controls (#736). It is copied here on the first Play,
/// never before, and its height never changes: the picture, the wait and what
/// went wrong all fill the same frame. Its player goes when the card leaves
/// or is scrolled out of view, another page covers it or the app is out of
/// sight.
class VideoPlayerCard extends StatefulWidget {
  const VideoPlayerCard({
    super.key,
    required this.playerId,
    required this.keyId,
    required this.name,
    required this.load,
    this.titled = true,
    this.problem,
    this.footer,
    this.trailing,
  });

  /// What the player calls this video; one id plays at a time in the app.
  final String playerId;

  /// What tells this card's controls from another's.
  final String keyId;
  final String name;

  /// Whether the name shows.
  final bool titled;

  /// Copies the video; null when there is none to play.
  final Future<StagedVideo?> Function() load;

  /// Why it does not play, and what can be done about it.
  final String? problem;
  final Widget? footer;

  /// After the name, at the end of the first row.
  final Widget? trailing;

  @override
  State<VideoPlayerCard> createState() => _VideoPlayerCardState();
}

class _VideoPlayerCardState extends State<VideoPlayerCard>
    with AutomaticKeepAliveClientMixin, WidgetsBindingObserver {
  late final LastVideo _video = LastVideo.of(
    context.read<VideoPlaybackPort>(),
    context.read<AudioPlaybackPort?>(),
  );

  bool _watching = false;
  bool _wasLaidOut = false;
  PinnedMediaController? _pinned;
  Object? _ownerKey;

  /// The list below a video that fills the screen may move; its place stays.
  @override
  bool get wantKeepAlive =>
      _video.whole == widget.playerId ||
      (_pinned?.holds(widget.playerId) ?? false);

  @override
  void initState() {
    super.initState();
    _video
      ..enter(widget.playerId, title: widget.name)
      ..addListener(_changed);
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didUpdateWidget(VideoPlayerCard old) {
    super.didUpdateWidget(old);
    if (old.playerId != widget.playerId) {
      _pinned?.clear(this, old.playerId);
      _video
        ..enter(widget.playerId, title: widget.name)
        ..leave(old.playerId);
    }
    if (old.playerId != widget.playerId || old.name != widget.name) {
      _video.retitle(widget.playerId, widget.name);
      _syncPinned();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _ownerKey = PinnedMediaOwnerScope.maybeOf(context);
    final pinned = PinnedMediaScope.maybeOf(context);
    if (pinned != _pinned) {
      _pinned?.clear(this, widget.playerId);
      _pinned = pinned;
      _syncPinned();
      updateKeepAlive();
    }
    // Another page covers this one.
    if (!TickerMode.valuesOf(context).enabled &&
        _video.whole != widget.playerId) {
      _pinned?.clear(this, widget.playerId);
      _video.release(widget.playerId);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      _pinned?.clear(this, widget.playerId);
      _video.release(widget.playerId);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _pinned?.clear(this, widget.playerId);
    _video
      ..removeListener(_changed)
      ..leave(widget.playerId);
    super.dispose();
  }

  void _changed() {
    _syncPinned();
    setState(() {});
    updateKeepAlive();
    _watch();
  }

  bool get _open => _video.playerOf(widget.playerId) != null;

  void _syncPinned() {
    final pinned = _pinned;
    if (pinned == null) return;
    final state = _video.current;
    final mine = state.isActive(widget.playerId);
    final playing = mine && state.status == AudioPlaybackStatus.playing;
    if (_video.takePausedOutside(widget.playerId)) pinned.hold(widget.playerId);
    final heldPaused =
        mine &&
        state.status == AudioPlaybackStatus.paused &&
        !state.completed &&
        !_video.yielded(widget.playerId) &&
        pinned.holds(widget.playerId);
    if (!playing && !heldPaused) {
      pinned.clear(this, widget.playerId);
      updateKeepAlive();
      return;
    }
    pinned.report(
      PinnedMediaItem(
        reporter: this,
        id: widget.playerId,
        name: widget.name,
        isVideo: true,
        playing: playing,
        away: _video.whole != widget.playerId && !_inView(),
        ownerKey: _ownerKey,
        onToggle: _toggle,
        onStop: () => unawaited(_video.stop(id: widget.playerId)),
        card: () => mounted ? context : null,
      ),
    );
    // Back in view, a paused one is no longer held.
    updateKeepAlive();
  }

  /// While this card's player is open, playing or not, looks after each frame
  /// whether the card still shows: its message may be longer than the screen,
  /// and scrolling, a resize or what comes below it may push it out.
  void _watch() {
    if (_watching || (!_open && !(_pinned?.holds(widget.playerId) ?? false))) {
      return;
    }
    _watching = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _watching = false;
      if (!mounted) return;
      _syncPinned();
      if (_open &&
          _video.whole != widget.playerId &&
          !(_pinned?.holds(widget.playerId) ?? false) &&
          !_inView()) {
        _video.release(widget.playerId);
      }
      _watch();
    });
  }

  void _toggle() => unawaited(_video.toggle(widget.playerId, widget.load));

  Future<void> _fillScreen() async {
    final id = widget.playerId;
    _video.whole = id;
    final route = MaterialPageRoute<void>(
      fullscreenDialog: true,
      builder: (_) => _FullScreenVideo(
        video: _video,
        playerId: id,
        name: widget.name,
        onToggle: () => unawaited(_video.toggle(id, widget.load)),
      ),
    );
    unawaited(Navigator.of(context, rootNavigator: true).push(route));
    // Until it is gone from the screen, not only closed, it has the picture.
    await route.completed;
    if (_video.whole == id) _video.whole = null;
  }

  /// Whether some of the card is inside every list around it.
  bool _inView() {
    final seen = insideItsLists(context.findRenderObject());
    if (seen != null) _wasLaidOut = true;
    return seen ?? !_wasLaidOut;
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final problem = widget.problem;
    final footer = widget.footer;
    return Material(
      key: ValueKey('video-${widget.keyId}'),
      color: scheme.surfaceContainerHigh,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.titled)
            _VideoTitle(name: widget.name, trailing: widget.trailing),
          AspectRatio(
            aspectRatio: 16 / 9,
            child: problem == null
                ? _VideoFrame(
                    video: _video,
                    playerId: widget.playerId,
                    keyId: widget.keyId,
                    elsewhere: _video.whole == widget.playerId,
                    onToggle: _toggle,
                  )
                : ColoredBox(
                    color: scheme.surfaceContainerHighest,
                    child: Center(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              problem,
                              textAlign: TextAlign.center,
                              style: theme.textTheme.bodyMedium,
                            ),
                            ?footer,
                          ],
                        ),
                      ),
                    ),
                  ),
          ),
          _VideoControls(
            video: _video,
            playerId: widget.playerId,
            keyId: widget.keyId,
            onToggle: problem == null ? _toggle : null,
            onScreen: () => unawaited(_fillScreen()),
          ),
        ],
      ),
    );
  }
}

/// A video whose format the app does not play here: the device's own player
/// does.
class VideoHandOverCard extends StatelessWidget {
  const VideoHandOverCard({
    super.key,
    required this.name,
    required this.onPlay,
    this.trailing,
  });

  final String name;
  final VoidCallback? onPlay;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Material(
    color: Theme.of(context).colorScheme.surfaceContainerHigh,
    borderRadius: BorderRadius.circular(12),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _VideoTitle(name: name, trailing: trailing),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: FilledButton.tonalIcon(
              key: const ValueKey('video-hand-over'),
              onPressed: onPlay,
              icon: const Icon(Symbols.play_arrow),
              label: Text(context.v2L10n.outputMediaPlayVideo),
            ),
          ),
        ),
      ],
    ),
  );
}

class _VideoTitle extends StatelessWidget {
  const _VideoTitle({required this.name, this.trailing});

  final String name;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(minHeight: 48),
    child: Row(
      children: [
        const SizedBox(width: 12),
        const Icon(Symbols.movie, size: 20),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.labelLarge,
          ),
        ),
        trailing ?? const SizedBox(width: 12),
      ],
    ),
  );
}

/// The picture on black, with a Play button while it does not play.
class _VideoFrame extends StatelessWidget {
  const _VideoFrame({
    required this.video,
    required this.playerId,
    required this.keyId,
    required this.onToggle,
    this.elsewhere = false,
    this.onTap,
  });

  final LastVideo video;
  final String playerId;
  final String keyId;
  final VoidCallback onToggle;

  /// The picture shows in another place, and only one can have it.
  final bool elsewhere;

  /// What a tap on the picture does, instead of pausing.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final l = context.v2L10n;
    final player = elsewhere ? null : video.playerOf(playerId);
    final state = video.current;
    final mine = state.isActive(playerId);
    final playing = mine && state.status == AudioPlaybackStatus.playing;
    final waits =
        video.isReading(playerId) ||
        (mine && state.status == AudioPlaybackStatus.loading);
    final progress = waits ? video.progress : null;
    return ColoredBox(
      color: Colors.black,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (player != null)
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              // The buttons below do the same.
              excludeFromSemantics: true,
              onTap: onTap ?? onToggle,
              child: Center(
                child: AspectRatio(
                  aspectRatio: video.aspectRatio,
                  // A browser's own element would take the taps.
                  child: IgnorePointer(child: player.view()),
                ),
              ),
            ),
          if (waits)
            Center(
              child: progress == null
                  ? const AppIndeterminateRing(size: 32)
                  : SizedBox.square(
                      dimension: 32,
                      child: CircularProgressIndicator(
                        key: const ValueKey('video-progress'),
                        value: progress,
                      ),
                    ),
            )
          else if (!playing && !elsewhere)
            Center(
              child: IconButton.filledTonal(
                key: ValueKey('video-play-$keyId'),
                tooltip: l.outputMediaPlayVideo,
                iconSize: 32,
                padding: const EdgeInsets.all(12),
                onPressed: onToggle,
                icon: const Icon(Symbols.play_arrow),
              ),
            ),
        ],
      ),
    );
  }
}

class _VideoControls extends StatelessWidget {
  const _VideoControls({
    required this.video,
    required this.playerId,
    required this.keyId,
    required this.onToggle,
    this.onScreen,
  });

  final LastVideo video;
  final String playerId;
  final String keyId;
  final VoidCallback? onToggle;

  /// Fills the screen; null where it already does.
  final VoidCallback? onScreen;

  @override
  Widget build(BuildContext context) {
    final l = context.v2L10n;
    final state = video.current;
    final mine = state.isActive(playerId);
    final open = video.playerOf(playerId) != null;
    final playing = mine && state.status == AudioPlaybackStatus.playing;
    final waits =
        video.isReading(playerId) ||
        (mine && state.status == AudioPlaybackStatus.loading);
    return Row(
      children: [
        IconButton(
          key: ValueKey('video-toggle-$keyId'),
          tooltip: playing ? l.markdownVideoPause : l.outputMediaPlayVideo,
          onPressed: waits ? null : onToggle,
          icon: Icon(playing ? Symbols.pause : Symbols.play_arrow, size: 22),
        ),
        Expanded(
          child: MediaScrubber(
            sliderKey: ValueKey('video-slider-$keyId'),
            position: mine ? state.position : Duration.zero,
            duration: mine ? state.duration : Duration.zero,
            onSeek: open ? (at) => unawaited(video.seek(at)) : null,
          ),
        ),
        const SizedBox(width: 4),
        IconButton(
          key: ValueKey('video-mute-$keyId'),
          tooltip: open && video.muted
              ? l.markdownVideoUnmute
              : l.markdownVideoMute,
          onPressed: open
              ? () => unawaited(video.setMuted(!video.muted))
              : null,
          icon: Icon(
            open && video.muted ? Symbols.volume_off : Symbols.volume_up,
            size: 20,
          ),
        ),
        if (onScreen != null)
          IconButton(
            key: ValueKey('video-full-$keyId'),
            tooltip: l.mermaidFullscreen,
            onPressed: open ? onScreen : null,
            icon: const Icon(Symbols.fullscreen, size: 22),
          ),
      ],
    );
  }
}

/// The video alone on the screen. Its controls leave while it plays and come
/// back with a tap or the pointer.
class _FullScreenVideo extends StatefulWidget {
  const _FullScreenVideo({
    required this.video,
    required this.playerId,
    required this.name,
    required this.onToggle,
  });

  final LastVideo video;
  final String playerId;
  final String name;
  final VoidCallback onToggle;

  @override
  State<_FullScreenVideo> createState() => _FullScreenVideoState();
}

class _FullScreenVideoState extends State<_FullScreenVideo> {
  static const _keyId = 'full';
  bool _controls = true;
  bool _closing = false;
  bool _pressed = false;
  late bool _played = widget.video.playing;
  Timer? _hide;

  static bool get _phone =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  @override
  void initState() {
    super.initState();
    widget.video.addListener(_changed);
    if (_phone) {
      unawaited(
        SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky),
      );
    }
    _show();
  }

  @override
  void dispose() {
    _hide?.cancel();
    widget.video.removeListener(_changed);
    if (_phone) {
      unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
    }
    super.dispose();
  }

  void _changed() {
    final state = widget.video.current;
    // Its message is gone, another video took its place, or it failed, which
    // its card tells with what can be done.
    if (!state.isActive(widget.playerId) ||
        state.status == AudioPlaybackStatus.error) {
      final route = ModalRoute.of(context);
      if (!_closing && route != null && route.isActive) {
        _closing = true;
        Navigator.of(context).removeRoute(route);
      }
      return;
    }
    final playing = widget.video.playing;
    if (playing && !_played) _show();
    _played = playing;
    setState(() {});
  }

  /// Shows the controls, for a while unless something of them is pressed.
  void _show() {
    _hide?.cancel();
    if (!_pressed) {
      _hide = Timer(const Duration(seconds: 3), () {
        if (widget.video.playing) setState(() => _controls = false);
      });
    }
    if (!_controls) setState(() => _controls = true);
  }

  void _press(bool pressed) {
    _pressed = pressed;
    _show();
  }

  void _tapped() {
    if (!_controls) return _show();
    if (!widget.video.playing) return widget.onToggle();
    _hide?.cancel();
    setState(() => _controls = false);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.v2L10n;
    final theme = ThemeData(
      colorScheme: ColorScheme.fromSeed(
        seedColor: Theme.of(context).colorScheme.primary,
        brightness: Brightness.dark,
      ),
    );
    final shown = _controls || !widget.video.playing;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.of(context).maybePop(),
        const SingleActivator(LogicalKeyboardKey.space): widget.onToggle,
      },
      child: Focus(
        autofocus: true,
        child: Theme(
          data: theme,
          child: Scaffold(
            key: const ValueKey('video-full'),
            backgroundColor: Colors.black,
            body: MouseRegion(
              onHover: (_) => _show(),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  _VideoFrame(
                    video: widget.video,
                    playerId: widget.playerId,
                    keyId: _keyId,
                    onToggle: widget.onToggle,
                    onTap: _tapped,
                  ),
                  if (shown) ...[
                    Align(
                      alignment: Alignment.topCenter,
                      child: _shade(
                        SafeArea(
                          bottom: false,
                          child: Row(
                            children: [
                              IconButton(
                                key: const ValueKey('video-full-exit'),
                                tooltip: l.mermaidExitFullscreen,
                                onPressed: () =>
                                    Navigator.of(context).maybePop(),
                                icon: const Icon(Symbols.close),
                              ),
                              Expanded(
                                child: Text(
                                  widget.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.titleMedium,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    Align(
                      alignment: Alignment.bottomCenter,
                      child: _shade(
                        SafeArea(
                          top: false,
                          child: Listener(
                            onPointerDown: (_) => _press(true),
                            onPointerUp: (_) => _press(false),
                            onPointerCancel: (_) => _press(false),
                            // The slider would take all the height it may.
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                _VideoControls(
                                  video: widget.video,
                                  playerId: widget.playerId,
                                  keyId: _keyId,
                                  onToggle: widget.onToggle,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  static Widget _shade(Widget child) => Material(
    color: Colors.black54,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: child,
    ),
  );
}
