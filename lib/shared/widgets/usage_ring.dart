import 'dart:math' as math;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'app_indeterminate_progress.dart';

/// Visual state of a compact circular [UsageRing].
enum UsageRingState { ok, unknown, stale, error }

/// Resolves theme color for context occupancy (`<65` primary, `65–84` tertiary,
/// `>=85` error).
Color usageRiskColor(
  BuildContext context, {
  required num? usedPercent,
  required bool available,
}) {
  final scheme = Theme.of(context).colorScheme;
  if (!available || usedPercent == null || !usedPercent.isFinite) {
    return scheme.onSurface.withValues(alpha: 0.38);
  }
  if (usedPercent >= 85) return scheme.error;
  if (usedPercent >= 65) return scheme.tertiary;
  return scheme.primary;
}

/// The color of a cache hit share: green from 95%, yellow from 50%, red below;
/// neutral when unavailable.
Color cacheHitColor(
  BuildContext context, {
  required num? hitPercent,
  required bool available,
}) {
  final scheme = Theme.of(context).colorScheme;
  final dark = scheme.brightness == Brightness.dark;
  if (!available || hitPercent == null || !hitPercent.isFinite) {
    return scheme.onSurface.withValues(alpha: 0.38);
  }
  if (hitPercent >= 95) {
    return dark ? const Color(0xFF81C784) : const Color(0xFF2E7D32);
  }
  if (hitPercent >= 50) {
    return dark ? const Color(0xFFFFD54F) : const Color(0xFFC98A00);
  }
  return scheme.error;
}

/// Compact circular gauge shared by Context usage, Cache hit rate (#762), and
/// Provider quota rings (#764).
///
/// The enclosing button owns the accessible label and tooltip; visual children
/// are excluded from duplicate semantics unless a busy spinner announces state.
class UsageRing extends StatelessWidget {
  const UsageRing({
    super.key,
    required this.fraction,
    required this.color,
    required this.center,
    this.state = UsageRingState.ok,
    this.busy = false,
    this.busyLabel,
    this.size = 20,
    this.strokeWidth = 1.5,
    this.badge,
    this.badgeColor,
  });

  /// Normalized arc fill in `[0, 1]`; values outside are clamped for geometry.
  final double? fraction;
  final Color color;
  final Widget center;
  final UsageRingState state;
  final bool busy;
  final String? busyLabel;
  final double size;
  final double strokeWidth;

  /// Optional small directional badge icon conveying stale or error state
  /// without relying on color alone.
  final IconData? badge;
  final Color? badgeColor;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final trackColor =
        state == UsageRingState.unknown || state == UsageRingState.error
        ? scheme.onSurface.withValues(alpha: 0.22)
        : color.withValues(alpha: 0.22);
    final dashed =
        state == UsageRingState.stale || state == UsageRingState.error;
    final drawArc =
        !busy &&
        (state == UsageRingState.ok || state == UsageRingState.stale) &&
        fraction != null &&
        fraction!.isFinite;
    final clamped = drawArc ? fraction!.clamp(0.0, 1.0) : 0.0;
    final centerOpacity = switch (state) {
      UsageRingState.ok => 1.0,
      UsageRingState.stale => 0.65,
      UsageRingState.unknown || UsageRingState.error => 0.48,
    };

    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.center,
        children: [
          ExcludeSemantics(
            child: CustomPaint(
              size: Size.square(size),
              painter: _UsageRingPainter(
                fraction: clamped,
                drawArc: drawArc && clamped > 0,
                trackColor: trackColor,
                arcColor: state == UsageRingState.stale
                    ? color.withValues(alpha: 0.6)
                    : color,
                strokeWidth: strokeWidth,
                dashed: dashed,
              ),
            ),
          ),
          if (busy)
            AppIndeterminateRing(
              size: size,
              strokeWidth: strokeWidth,
              color: color,
              semanticsLabel: busyLabel ?? '',
            )
          else
            ExcludeSemantics(
              child: Opacity(opacity: centerOpacity, child: center),
            ),
          if (badge != null && !busy)
            PositionedDirectional(
              end: -3,
              top: -3,
              child: ExcludeSemantics(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: scheme.surface,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(badge, size: 9, color: badgeColor ?? color),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _UsageRingPainter extends CustomPainter {
  const _UsageRingPainter({
    required this.fraction,
    required this.drawArc,
    required this.trackColor,
    required this.arcColor,
    required this.strokeWidth,
    required this.dashed,
  });

  final double fraction;
  final bool drawArc;
  final Color trackColor;
  final Color arcColor;
  final double strokeWidth;
  final bool dashed;

  @override
  void paint(Canvas canvas, Size size) {
    final inset = strokeWidth / 2;
    final rect = Rect.fromLTWH(
      inset,
      inset,
      size.width - strokeWidth,
      size.height - strokeWidth,
    );
    final trackPaint = Paint()
      ..color = trackColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;

    if (dashed) {
      const segments = 10;
      const step = (math.pi * 2) / segments;
      for (var i = 0; i < segments; i++) {
        canvas.drawArc(
          rect,
          -math.pi / 2 + i * step,
          step * 0.55,
          false,
          trackPaint,
        );
      }
    } else {
      canvas.drawArc(rect, -math.pi / 2, math.pi * 2, false, trackPaint);
    }

    if (drawArc) {
      final arcPaint = Paint()
        ..color = arcColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..strokeCap = StrokeCap.round;
      canvas.drawArc(
        rect,
        -math.pi / 2,
        math.pi * 2 * fraction,
        false,
        arcPaint,
      );
    }
  }

  @override
  bool shouldRepaint(_UsageRingPainter oldDelegate) =>
      fraction != oldDelegate.fraction ||
      drawArc != oldDelegate.drawArc ||
      trackColor != oldDelegate.trackColor ||
      arcColor != oldDelegate.arcColor ||
      strokeWidth != oldDelegate.strokeWidth ||
      dashed != oldDelegate.dashed;
}
