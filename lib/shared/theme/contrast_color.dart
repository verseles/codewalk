import 'dart:math' as math;
import 'dart:ui';

/// WCAG 2.1 contrast ratio between [foreground] and [background] (1.0 to 21.0).
double contrastRatio(Color foreground, Color background) {
  final l1 = foreground.computeLuminance();
  final l2 = background.computeLuminance();
  final lighter = math.max(l1, l2);
  final darker = math.min(l1, l2);
  return (lighter + 0.05) / (darker + 0.05);
}

/// Black or white, whichever reads better as the check mark of a selected
/// chip over its [avatar], which Flutter darkens with its select scrim.
Color chipCheckmarkColor(Color avatar) {
  // `_kSelectScrimColor` of Flutter's chip.dart.
  final back = Color.alphaBlend(const Color(0x60191919), avatar);
  const black = Color(0xFF000000);
  const white = Color(0xFFFFFFFF);
  return contrastRatio(black, back) >= contrastRatio(white, back)
      ? black
      : white;
}

/// Returns [foreground] unchanged when its contrast against [background] is at
/// least [minRatio]; otherwise blends it only as far as needed toward black or
/// white (whichever gives higher contrast on [background]).
Color ensureForegroundContrast(
  Color foreground,
  Color background, {
  required double minRatio,
}) {
  if (contrastRatio(foreground, background) >= minRatio) return foreground;
  const black = Color(0xFF000000);
  const white = Color(0xFFFFFFFF);
  final target =
      contrastRatio(black, background) >= contrastRatio(white, background)
      ? black
      : white;
  if (contrastRatio(target, background) < minRatio) return target;
  var lo = 0.0;
  var hi = 1.0;
  for (var i = 0; i < 12; i++) {
    final mid = (lo + hi) / 2;
    final candidate = Color.lerp(foreground, target, mid)!;
    if (contrastRatio(candidate, background) >= minRatio) {
      hi = mid;
    } else {
      lo = mid;
    }
  }
  return Color.lerp(foreground, target, hi)!;
}
