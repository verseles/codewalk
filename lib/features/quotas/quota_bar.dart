import 'dart:math';
import 'dart:ui' show SemanticsRole;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app/app_preferences_controller.dart';
import '../../shared/l10n/l10n_context.dart';

const _height = 6.0;

/// Whether the user chose to see what is left instead of what was used.
bool quotaShowsRemaining(BuildContext context) =>
    context.watch<AppPreferencesController?>()?.quotaShowRemaining ?? false;

/// The whole percentage shown for [used]: never less than nothing left.
int _shownPercent(num used, {required bool remaining}) =>
    remaining ? max(0, 100 - used.round()) : used.round();

/// A quota's percentage by the user's choice (#665): "42% used" or "58%
/// left". [bare] is for places that show what was used as a plain number.
String quotaPercentText(BuildContext context, num used, {bool bare = false}) {
  final remaining = quotaShowsRemaining(context);
  final percent = '${_shownPercent(used, remaining: remaining)}';
  final l10n = context.v2L10n;
  return remaining
      ? l10n.providerQuotaRemainingPercent(percent)
      : bare
      ? '$percent%'
      : l10n.providerQuotaUsedPercent(percent);
}

/// How much of a quota was used, or is left (#665), as a row of blocks or a
/// continuous bar (#664), both by the user's choice; the color always follows
/// the usage. [label] names the window for a screen reader.
class QuotaBar extends StatelessWidget {
  const QuotaBar({super.key, required this.used, required this.label});

  /// The percentage used; it may pass 100.
  final num used;
  final String label;

  @override
  Widget build(BuildContext context) {
    final blocks =
        context.watch<AppPreferencesController?>()?.quotaBarBlocks ?? true;
    final remaining = quotaShowsRemaining(context);
    final scheme = Theme.of(context).colorScheme;
    final color = _usageColor(scheme, used);
    // The highest surface tone would vanish in many themes, and in AMOLED.
    final track = scheme.onSurface.withValues(alpha: 0.14);
    final filled = ((remaining ? 100 - used : used) / 100)
        .clamp(0, 1)
        .toDouble();
    // A progress bar's value is a plain number.
    final value = '${min(100, _shownPercent(used, remaining: remaining))}';
    if (!blocks) {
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
