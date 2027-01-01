import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;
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

/// One of the values that a [UsageRing] shows at once.
@immutable
final class UsageRingArc {
  const UsageRingArc({
    required this.fraction,
    required this.color,
    this.stale = false,
  });

  /// Fill in `[0, 1]`; values outside are clamped for geometry.
  final double fraction;
  final Color color;

  /// Whether its value may have changed since it was read.
  final bool stale;

  @override
  bool operator ==(Object other) =>
      other is UsageRingArc &&
      fraction == other.fraction &&
      color == other.color &&
      stale == other.stale;

  @override
  int get hashCode => Object.hash(fraction, color, stale);
}

/// How far each of [fractions], in any order, is drawn so that all of them
/// show when the shorter ones lie over the longer ones from the same start:
/// the shortest is at least [gap] long, each passes the one over it by [gap],
/// and the longest stops at 1.
List<double> spreadRingArcs(List<double> fractions, {required double gap}) {
  final order = [for (var i = 0; i < fractions.length; i++) i]
    ..sort((a, b) {
      final byValue = fractions[a].compareTo(fractions[b]);
      return byValue != 0 ? byValue : a.compareTo(b);
    });
  final drawn = List.of(fractions);
  var over = 0.0;
  for (final index in order) {
    over = drawn[index] = math.max(drawn[index], over + gap);
  }
  var limit = 1.0;
  for (final index in order.reversed) {
    drawn[index] = math.min(drawn[index], limit);
    limit = drawn[index] - gap;
  }
  return drawn;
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
    this.arcs = const [],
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

  /// Shown instead of [fraction] over a neutral track, the shorter ones over
  /// the longer ones (#781).
  final List<UsageRingArc> arcs;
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
        : arcs.isNotEmpty
        ? scheme.onSurface.withValues(alpha: 0.14)
        : color.withValues(alpha: 0.22);
    final dashed =
        state == UsageRingState.stale || state == UsageRingState.error;
    final drawArc =
        !busy && (state == UsageRingState.ok || state == UsageRingState.stale);
    final shown = !drawArc
        ? const <UsageRingArc>[]
        : arcs.isNotEmpty
        ? arcs
        : [
            if (fraction case final value?)
              UsageRingArc(
                fraction: value,
                color: color,
                stale: state == UsageRingState.stale,
              ),
          ];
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
                arcs: [
                  for (final arc in shown)
                    if (arc.fraction.isFinite && arc.fraction > 0) arc,
                ],
                trackColor: trackColor,
                surface: scheme.surface,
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
    required this.arcs,
    required this.trackColor,
    required this.surface,
    required this.strokeWidth,
    required this.dashed,
  });

  final List<UsageRingArc> arcs;
  final Color trackColor;

  /// Behind a faded arc that lies over another one.
  final Color surface;
  final double strokeWidth;
  final bool dashed;

  /// How much of an arc shows at least past the one over it.
  static const _visibleTip = 3.0;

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

    if (arcs.isEmpty) return;
    final several = arcs.length > 1;
    final filled = [for (final arc in arcs) arc.fraction.clamp(0.0, 1.0)];
    final drawn = several
        ? spreadRingArcs(filled, gap: _visibleTip / (math.pi * rect.width))
        : filled;
    final order = [for (var i = 0; i < arcs.length; i++) i]
      ..sort((a, b) => drawn[b].compareTo(drawn[a]));
    for (final index in order) {
      final arc = arcs[index];
      final faded = arc.color.withValues(alpha: 0.6);
      canvas.drawArc(
        rect,
        -math.pi / 2,
        math.pi * 2 * drawn[index],
        false,
        Paint()
          ..color = !arc.stale
              ? arc.color
              : several
              ? Color.alphaBlend(faded, surface)
              : faded
          ..style = PaintingStyle.stroke
          ..strokeWidth = strokeWidth
          // Round ends would cover the tips of the arcs below.
          ..strokeCap = several ? StrokeCap.butt : StrokeCap.round,
      );
    }
  }

  @override
  bool shouldRepaint(_UsageRingPainter oldDelegate) =>
      !listEquals(arcs, oldDelegate.arcs) ||
      trackColor != oldDelegate.trackColor ||
      surface != oldDelegate.surface ||
      strokeWidth != oldDelegate.strokeWidth ||
      dashed != oldDelegate.dashed;
}
