import 'dart:async';
import 'dart:typed_data';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:provider/provider.dart';

import '../l10n/l10n_context.dart';
import '../media/attachment_sniff.dart';
import '../media/audio_playback.dart';
import 'app_indeterminate_progress.dart';

typedef AudioPlayerMedia = ({Uint8List bytes, String mimeType});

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

  /// Reads the bytes; null when there are none to play.
  final Future<AudioPlayerMedia?> Function() load;

  @override
  State<AudioPlayerCard> createState() => _AudioPlayerCardState();
}

class _AudioPlayerCardState extends State<AudioPlayerCard> {
  bool _fetching = false;
  bool _fetchUnavailable = false;
  AudioPlayerMedia? _loaded;

  bool get _unavailable => _fetchUnavailable || widget.unavailable;

  Future<void> _togglePlay(AudioPlaybackPort playback) async {
    if (_fetching) return;
    var media = _loaded;
    if (media == null) {
      setState(() => _fetching = true);
      try {
        media = await widget.load();
      } on Object {
        media = null;
      }
      if (!mounted) return;
      if (media != null && media.bytes.isEmpty) media = null;
      setState(() {
        _fetching = false;
        _loaded = media;
        _fetchUnavailable = media == null;
      });
    }
    if (media == null) return;
    await playback.togglePlay(
      id: widget.playerId,
      bytes: media.bytes,
      mimeType: media.mimeType,
    );
  }

  static String _formatClock(Duration d) {
    final totalSeconds = d.inSeconds < 0 ? 0 : d.inSeconds;
    final minutes = totalSeconds ~/ 60;
    final seconds = totalSeconds % 60;
    return '$minutes:${seconds.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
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
        final maxMs = duration.inMilliseconds;
        final posMs = maxMs > 0 ? position.inMilliseconds.clamp(0, maxMs) : 0;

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
                          ? () => unawaited(_togglePlay(playback))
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
                            maxLines: 1,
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
                  ],
                ),
                if (playable)
                  Row(
                    children: [
                      Expanded(
                        child: SliderTheme(
                          data: SliderTheme.of(context).copyWith(
                            trackHeight: 3,
                            thumbShape: const RoundSliderThumbShape(
                              enabledThumbRadius: 6,
                            ),
                            overlayShape: const RoundSliderOverlayShape(
                              overlayRadius: 12,
                            ),
                          ),
                          child: Slider(
                            key: ValueKey(
                              'attachment-audio-slider-${widget.keyId}',
                            ),
                            value: maxMs > 0 ? posMs / maxMs : 0.0,
                            onChanged: active && maxMs > 0
                                ? (v) => unawaited(
                                    playback.seek(
                                      Duration(
                                        milliseconds: (v * maxMs).round(),
                                      ),
                                    ),
                                  )
                                : null,
                          ),
                        ),
                      ),
                      Text(
                        maxMs > 0
                            ? '${_formatClock(position)} / ${_formatClock(duration)}'
                            : '0:00',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}
