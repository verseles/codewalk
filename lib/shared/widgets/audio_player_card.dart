import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:provider/provider.dart';

import '../l10n/l10n_context.dart';
import '../media/attachment_sniff.dart';
import '../media/audio_playback.dart';
import '../media/last_sound.dart';
import '../media/pinned_media.dart';
import 'app_indeterminate_progress.dart';
import 'media_scrubber.dart';

export '../media/last_sound.dart' show AudioPlayerMedia;

/// An audio with an inline play/pause button and progress scrubber backed by
/// [AudioPlaybackPort]. Its bytes are read on the first Play, never before;
/// it degrades honestly when they cannot be had or the platform plays none.
class AudioPlayerCard extends StatefulWidget {
  const AudioPlayerCard({
    super.key,
    required this.playerId,
    required this.keyId,
    required this.load,
    this.name,
    this.sizeBytes,
    this.unavailable = false,
    this.unavailableNote,
    this.trailing,
    this.footer,
  });

  /// What the player calls this audio; one id plays at a time in the app.
  final String playerId;

  /// What tells this card's controls from another's.
  final String keyId;
  final String? name;
  final int? sizeBytes;

  /// Its bytes are known not to be had.
  final bool unavailable;

  /// What the card says then, or once [load] gave nothing; that the preview
  /// is unavailable on this device when null.
  final String? unavailableNote;

  /// After the name, at the end of the first row.
  final Widget? trailing;

  /// Under the audio: what can be done about one that does not play.
  final Widget? footer;

  /// Reads the bytes; null when there are none to play.
  final Future<AudioPlayerMedia?> Function() load;

  @override
  State<AudioPlayerCard> createState() => _AudioPlayerCardState();
}

class _AudioPlayerCardState extends State<AudioPlayerCard>
    with AutomaticKeepAliveClientMixin {
  bool _fetchUnavailable = false;
  bool _watching = false;
  bool _wasLaidOut = false;
  LastSound? _sound;
  AudioPlaybackPort? _playback;
  StreamSubscription<AudioPlaybackState>? _updates;
  PinnedMediaController? _pinned;
  Object? _ownerKey;

  /// The line at the top of a timeline needs the card it leads back to.
  @override
  bool get wantKeepAlive => _pinned?.holds(widget.playerId) ?? false;

  @override
  void initState() {
    super.initState();
    final playback = _playback = context.read<AudioPlaybackPort?>();
    if (playback == null) return;
    _sound = LastSound.of(playback)
      ..enter(widget.playerId, title: widget.name)
      ..addListener(_changed);
    _updates = playback.updates.listen(_onPlaybackState);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _ownerKey = PinnedMediaOwnerScope.maybeOf(context);
    final pinned = PinnedMediaScope.maybeOf(context);
    if (pinned == _pinned) return;
    _pinned?.clear(this, widget.playerId);
    _pinned = pinned;
    _syncPinned();
  }

  @override
  void didUpdateWidget(AudioPlayerCard old) {
    super.didUpdateWidget(old);
    if (old.playerId != widget.playerId) {
      _pinned?.clear(this, old.playerId);
      _sound?.enter(widget.playerId, title: widget.name);
      _sound?.leave(old.playerId);
    }
    if (old.playerId != widget.playerId || old.name != widget.name) {
      _sound?.retitle(widget.playerId, widget.name);
      _syncPinned();
    }
  }

  @override
  void dispose() {
    _pinned?.clear(this, widget.playerId);
    unawaited(_updates?.cancel());
    _sound?.removeListener(_changed);
    _sound?.leave(widget.playerId);
    super.dispose();
  }

  void _changed() {
    setState(() {});
    _syncPinned();
  }

  void _onPlaybackState(AudioPlaybackState state) {
    if (!mounted) return;
    _syncPinned(state);
  }

  void _syncPinned([AudioPlaybackState? latest]) {
    final pinned = _pinned;
    final playback = _playback;
    if (pinned == null || playback == null) return;
    final state = latest ?? playback.current;
    final active = state.isActive(widget.playerId);
    final playing = active && state.status == AudioPlaybackStatus.playing;
    if (_sound?.takePausedOutside(widget.playerId) ?? false) {
      pinned.hold(widget.playerId);
    }
    final heldPaused =
        active &&
        state.status == AudioPlaybackStatus.paused &&
        !state.completed &&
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
        name: widget.name ?? context.v2L10n.composerAttachAudio,
        isVideo: false,
        playing: playing,
        away: !_inView(),
        ownerKey: _ownerKey,
        onToggle: () => unawaited(_togglePlay()),
        onStop: () => unawaited(_sound?.stop(id: widget.playerId)),
        card: () => mounted ? context : null,
      ),
    );
    updateKeepAlive();
    _watch();
  }

  void _watch() {
    if (_watching || _pinned == null) return;
    final state = _playback?.current;
    final mine = state?.isActive(widget.playerId) ?? false;
    final keep =
        mine &&
        (state!.status == AudioPlaybackStatus.playing ||
            (_pinned!.holds(widget.playerId) &&
                state.status == AudioPlaybackStatus.paused &&
                !state.completed));
    if (!keep) return;
    _watching = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _watching = false;
      if (!mounted) return;
      _syncPinned();
    });
  }

  bool _inView() {
    final seen = insideItsLists(context.findRenderObject());
    if (seen != null) _wasLaidOut = true;
    return seen ?? !_wasLaidOut;
  }

  bool get _fetching => _sound?.isReading(widget.playerId) ?? false;

  bool get _unavailable => _fetchUnavailable || widget.unavailable;

  Future<void> _togglePlay() async {
    final sound = _sound;
    if (sound == null || _fetching) return;
    final had = await sound.toggle(widget.playerId, widget.load);
    if (!had && mounted) setState(() => _fetchUnavailable = true);
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final l10n = context.v2L10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final playback = context.read<AudioPlaybackPort?>();
    final name = widget.name ?? l10n.composerAttachAudio;
    final sizeBytes = widget.sizeBytes;
    final supported = playback != null && playback.supported;
    final playable = supported && !_unavailable;

    return StreamBuilder<AudioPlaybackState>(
      stream: playback?.updates,
      initialData: playback?.current ?? const AudioPlaybackState(),
      builder: (context, snapshot) {
        final state = snapshot.data ?? const AudioPlaybackState();
        final active = state.isActive(widget.playerId);
        final playing = active && state.status == AudioPlaybackStatus.playing;
        final loading =
            _fetching ||
            (active && state.status == AudioPlaybackStatus.loading);
        final errored = active && state.status == AudioPlaybackStatus.error;
        final duration = active ? state.duration : Duration.zero;
        final position = active ? state.position : Duration.zero;

        final String? statusNote;
        if (!supported) {
          statusNote = l10n.attachmentAudioUnavailable;
        } else if (_unavailable) {
          statusNote =
              widget.unavailableNote ?? l10n.attachmentPreviewUnavailable;
        } else if (errored) {
          statusNote = l10n.attachmentAudioUnavailable;
        } else {
          statusNote = null;
        }

        return Material(
          key: ValueKey('attachment-audio-${widget.keyId}'),
          color: scheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(12),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 12, 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    IconButton.filledTonal(
                      key: ValueKey('attachment-audio-play-${widget.keyId}'),
                      tooltip: playing
                          ? l10n.attachmentPauseAudio
                          : l10n.attachmentPlayAudio,
                      onPressed: playable && !loading
                          ? () => unawaited(_togglePlay())
                          : null,
                      icon: loading
                          ? const AppIndeterminateRing(size: 18, strokeWidth: 2)
                          : Icon(
                              playing ? Symbols.pause : Symbols.play_arrow,
                              size: 22,
                            ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelLarge,
                          ),
                          Text(
                            statusNote ??
                                (sizeBytes != null
                                    ? formatAttachmentBytes(sizeBytes)
                                    : l10n.composerAttachAudio),
                            // Why it fails is read whole.
                            maxLines: statusNote == null ? 1 : 4,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: errored
                                  ? scheme.error
                                  : scheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    ?widget.trailing,
                  ],
                ),
                ?widget.footer,
                if (playable)
                  MediaScrubber(
                    sliderKey: ValueKey(
                      'attachment-audio-slider-${widget.keyId}',
                    ),
                    position: position,
                    duration: duration,
                    onSeek: active
                        ? (at) => unawaited(playback.seek(at))
                        : null,
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}
