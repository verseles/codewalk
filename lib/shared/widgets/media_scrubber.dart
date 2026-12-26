// ignore: deprecated_member_use
import 'package:flutter/material.dart';

/// `1:05`, or `1:02:03` from an hour on.
String formatMediaClock(Duration at) {
  final seconds = at.inSeconds < 0 ? 0 : at.inSeconds;
  String two(int value) => value.toString().padLeft(2, '0');
  final minutes = seconds ~/ 60;
  return minutes < 60
      ? '$minutes:${two(seconds % 60)}'
      : '${minutes ~/ 60}:${two(minutes % 60)}:${two(seconds % 60)}';
}

/// Where an audio or video is, and a slider that takes it elsewhere.
class MediaScrubber extends StatelessWidget {
  const MediaScrubber({
    super.key,
    this.sliderKey,
    required this.position,
    required this.duration,
    required this.onSeek,
  });

  final Key? sliderKey;
  final Duration position;

  /// Zero while it is unknown, when nothing can be sought.
  final Duration duration;
  final ValueChanged<Duration>? onSeek;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final seek = onSeek;
    final length = duration.inMilliseconds;
    final at = length > 0 ? position.inMilliseconds.clamp(0, length) : 0;
    return LayoutBuilder(
      builder: (context, box) => Row(
        children: [
          Expanded(
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 3,
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
                overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
              ),
              child: Slider(
                key: sliderKey,
                value: length > 0 ? at / length : 0,
                onChanged: seek != null && length > 0
                    ? (value) =>
                          seek(Duration(milliseconds: (value * length).round()))
                    : null,
              ),
            ),
          ),
          // Large text on a narrow screen leaves the slider half of it.
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: box.maxWidth / 2),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                length > 0
                    ? '${formatMediaClock(position)} / ${formatMediaClock(duration)}'
                    : '0:00',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
