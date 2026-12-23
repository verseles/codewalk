import 'dart:ui' show SemanticsRole;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app/app_preferences_controller.dart';

const _height = 6.0;

/// How much of a quota was used (#664), as a row of blocks or a continuous
/// bar by the user's choice. [label] names the window for a screen reader.
class QuotaBar extends StatelessWidget {
  const QuotaBar({super.key, required this.used, required this.label});

  /// The percentage used; it may pass 100.
  final num used;
  final String label;

  @override
  Widget build(BuildContext context) {
    final preferences = context.watch<AppPreferencesController?>();
    final scheme = Theme.of(context).colorScheme;
    final color = _usageColor(scheme, used);
    // The highest surface tone would vanish in many themes, and in AMOLED.
    final track = scheme.onSurface.withValues(alpha: 0.14);
    final filled = (used / 100).clamp(0, 1).toDouble();
    // A progress bar's value is a plain number.
    final value = '${used.round().clamp(0, 100)}';
    if (!(preferences?.quotaBarBlocks ?? true)) {
      return LinearProgressIndicator(
        value: filled,
        minHeight: _height,
        borderRadius: BorderRadius.circular(_height / 2),
        color: color,
        backgroundColor: track,
        semanticsLabel: label,
        semanticsValue: value,
      );
    }
    return Semantics(
      container: true,
      role: SemanticsRole.progressBar,
      label: label,
      value: value,
      minValue: '0',
      maxValue: '100',
      child: CustomPaint(
        size: const Size.fromHeight(_height),
        painter: _BlocksPainter(
          filled: filled,
          color: color,
          track: track,
          direction: Directionality.of(context),
        ),
      ),
    );
  }
}

class _BlocksPainter extends CustomPainter {
  const _BlocksPainter({
    required this.filled,
    required this.color,
    required this.track,
    required this.direction,
  });

  final double filled;
  final Color color;
  final Color track;
  final TextDirection direction;

  static const _block = 8.0;
  static const _gap = 2.0;

  @override
  void paint(Canvas canvas, Size size) {
    // As many whole blocks as fit, sharing what is left over. Counted here,
    // not in a LayoutBuilder, which the popover's intrinsic width forbids.
    final count = ((size.width + _gap) ~/ (_block + _gap)).clamp(1, 1000);
    final width = (size.width - _gap * (count - 1)) / count;
    void blocks(Color color) {
      final paint = Paint()..color = color;
      for (var i = 0; i < count; i++) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(i * (width + _gap), 0, width, size.height),
            const Radius.circular(2),
          ),
          paint,
        );
      }
    }

    blocks(track);
    if (filled == 0) return;
    final end = size.width * filled;
    // The block where the value ends is filled only up to it.
    canvas.clipRect(switch (direction) {
      TextDirection.ltr => Rect.fromLTWH(0, 0, end, size.height),
      TextDirection.rtl => Rect.fromLTWH(size.width - end, 0, end, size.height),
    });
    blocks(color);
  }

  @override
  bool shouldRepaint(_BlocksPainter oldDelegate) =>
      filled != oldDelegate.filled ||
      color != oldDelegate.color ||
      track != oldDelegate.track ||
      direction != oldDelegate.direction;
}

Color _usageColor(ColorScheme scheme, num used) {
  if (used >= 85) return scheme.error;
  if (used >= 65) return scheme.tertiary;
  return scheme.primary;
}
