import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:simple_icons/simple_icons.dart';

import '../../shared/theme/contrast_color.dart';

/// The color of a service's name and logo (#662): pumpkin orange for Claude
/// Code, blue for Gemini, black or white for Codex, whichever reads on the
/// surface, and the text color for the others. Orange and blue darken or
/// lighten only as far as every surface that shows them needs to stay at
/// 4.5:1 at rest, so they are measured a little above it on one of them; the
/// short wash of a row just read (#661) may take them below it.
Color providerQuotaColor(ColorScheme scheme, QuotaProvider provider) {
  final surface = scheme.surfaceContainerHigh;
  Color readable(Color color) =>
      ensureForegroundContrast(color, surface, minRatio: 4.8);
  return switch (provider) {
    QuotaProvider.anthropic => readable(const Color(0xFFFF7518)),
    QuotaProvider.gemini => readable(const Color(0xFF4285F4)),
    // By the surface, not the brightness: some light presets are dark.
    QuotaProvider.chatGpt =>
      contrastRatio(Colors.black, surface) >=
              contrastRatio(Colors.white, surface)
          ? Colors.black
          : Colors.white,
    QuotaProvider.githubCopilot ||
    QuotaProvider.openRouter ||
    QuotaProvider.deepSeek ||
    QuotaProvider.openCodeGo ||
    QuotaProvider.openCodeZen => scheme.onSurface,
  };
}

/// The logo of a service, beside its name, growing with the text. It says
/// nothing to a screen reader: the name does.
class ProviderQuotaLogo extends StatelessWidget {
  const ProviderQuotaLogo(
    this.provider, {
    super.key,
    required this.color,
    this.size = 16,
    this.scaleWithText = true,
  });

  final QuotaProvider provider;
  final Color color;
  final double size;

  /// When `false`, keeps [size] fixed regardless of system text scale so the
  /// logo fits inside compact toolbar rings (#764).
  final bool scaleWithText;

  @override
  Widget build(BuildContext context) {
    final side = scaleWithText
        ? MediaQuery.textScalerOf(context).scale(size)
        : size;
    // Named constants only, so the icon font stays tree-shaken (ADR-068).
    Widget icon(IconData glyph) => Icon(glyph, size: side, color: color);
    return switch (provider) {
      // The package does not have OpenAI's mark.
      QuotaProvider.chatGpt => CustomPaint(
        size: Size.square(side),
        painter: _OpenAiMarkPainter(color),
      ),
      QuotaProvider.githubCopilot => icon(SimpleIcons.githubcopilot),
      QuotaProvider.openRouter => icon(SimpleIcons.openrouter),
      QuotaProvider.deepSeek => icon(SimpleIcons.deepseek),
      QuotaProvider.anthropic => icon(SimpleIcons.claudecode),
      QuotaProvider.openCodeGo ||
      QuotaProvider.openCodeZen => icon(SimpleIcons.opencode),
      QuotaProvider.gemini => icon(SimpleIcons.googlegemini),
    };
  }
}

class _OpenAiMarkPainter extends CustomPainter {
  const _OpenAiMarkPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 24);
    canvas.drawPath(openAiMark, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_OpenAiMarkPainter oldDelegate) =>
      color != oldDelegate.color;
}

/// OpenAI's current mark in a 24x24 box, converted command by command from
/// Lobe Icons (MIT, see NOTICE):
/// https://raw.githubusercontent.com/lobehub/lobe-icons/a88f09a2892016a74f4c20f096c167c88f6c19c1/packages/static-svg/icons/openai.svg
final Path openAiMark = Path()
  ..fillType = PathFillType.evenOdd
  ..moveTo(9.205, 8.658)
  ..relativeLineTo(0, -2.26)
  ..relativeCubicTo(0, -0.19, 0.072, -0.333, 0.238, -0.428)
  ..relativeLineTo(4.543, -2.616)
  ..relativeCubicTo(0.619, -0.357, 1.356, -0.523, 2.117, -0.523)
  ..relativeCubicTo(2.854, 0, 4.662, 2.212, 4.662, 4.566)
  ..relativeCubicTo(0, 0.167, 0, 0.357, -0.024, 0.547)
  ..relativeLineTo(-4.71, -2.759)
  ..relativeArcToPoint(
    const Offset(-0.856, 0),
    radius: const Radius.circular(0.797),
    clockwise: false,
  )
  ..relativeLineTo(-5.97, 3.473)
  ..close()
  ..moveTo(19.814, 17.458)
  ..lineTo(19.814, 12.06)
  ..relativeCubicTo(0, -0.333, -0.143, -0.57, -0.429, -0.737)
  ..relativeLineTo(-5.97, -3.473)
  ..relativeLineTo(1.95, -1.118)
  ..relativeArcToPoint(
    const Offset(0.476, 0),
    radius: const Radius.circular(0.433),
  )
  ..relativeLineTo(4.543, 2.617)
  ..relativeCubicTo(1.309, 0.76, 2.189, 2.378, 2.189, 3.948)
  ..relativeCubicTo(0, 1.808, -1.07, 3.473, -2.76, 4.163)
  ..close()
  ..moveTo(7.802, 12.703)
  ..relativeLineTo(-1.95, -1.142)
  ..relativeCubicTo(-0.167, -0.095, -0.239, -0.238, -0.239, -0.428)
  ..lineTo(5.613, 5.899)
  ..relativeCubicTo(0, -2.545, 1.95, -4.472, 4.591, -4.472)
  ..relativeCubicTo(1, 0, 1.927, 0.333, 2.712, 0.928)
  ..lineTo(8.23, 5.067)
  ..relativeCubicTo(-0.285, 0.166, -0.428, 0.404, -0.428, 0.737)
  ..relativeLineTo(0, 6.898)
  ..close()
  ..moveTo(12, 15.128)
  ..relativeLineTo(-2.795, -1.57)
  ..relativeLineTo(0, -3.33)
  ..lineTo(12, 8.658)
  ..relativeLineTo(2.795, 1.57)
  ..relativeLineTo(0, 3.33)
  ..lineTo(12, 15.128)
  ..close()
  ..moveTo(13.796, 22.358)
  ..relativeCubicTo(-1, 0, -1.927, -0.332, -2.712, -0.927)
  ..relativeLineTo(4.686, -2.712)
  ..relativeCubicTo(0.285, -0.166, 0.428, -0.404, 0.428, -0.737)
  ..relativeLineTo(0, -6.898)
  ..relativeLineTo(1.974, 1.142)
  ..relativeCubicTo(0.167, 0.095, 0.238, 0.238, 0.238, 0.428)
  ..relativeLineTo(0, 5.233)
  ..relativeCubicTo(0, 2.545, -1.974, 4.472, -4.614, 4.472)
  ..close()
  ..moveTo(8.159, 17.055)
  ..relativeLineTo(-4.544, -2.617)
  ..relativeCubicTo(-1.308, -0.761, -2.188, -2.378, -2.188, -3.948)
  ..arcToPoint(const Offset(4.21, 6.327), radius: const Radius.circular(4.482))
  ..relativeLineTo(0, 5.423)
  ..relativeCubicTo(0, 0.333, 0.143, 0.571, 0.428, 0.738)
  ..relativeLineTo(5.947, 3.449)
  ..relativeLineTo(-1.95, 1.118)
  ..relativeArcToPoint(
    const Offset(-0.476, 0),
    radius: const Radius.circular(0.432),
  )
  ..close()
  ..moveTo(7.897, 20.955)
  ..relativeCubicTo(-2.688, 0, -4.662, -2.021, -4.662, -4.519)
  ..relativeCubicTo(0, -0.19, 0.024, -0.38, 0.047, -0.57)
  ..relativeLineTo(4.686, 2.71)
  ..relativeCubicTo(0.286, 0.167, 0.571, 0.167, 0.856, 0)
  ..relativeLineTo(5.97, -3.448)
  ..relativeLineTo(0, 2.26)
  ..relativeCubicTo(0, 0.19, -0.07, 0.333, -0.237, 0.428)
  ..relativeLineTo(-4.543, 2.616)
  ..relativeCubicTo(-0.619, 0.357, -1.356, 0.523, -2.117, 0.523)
  ..close()
  ..moveTo(13.796, 23.785)
  ..relativeArcToPoint(
    const Offset(5.827, -4.756),
    radius: const Radius.circular(5.947),
    clockwise: false,
  )
  ..cubicTo(22.287, 18.339, 24, 15.84, 24, 13.296)
  ..relativeCubicTo(0, -1.665, -0.713, -3.282, -1.998, -4.448)
  ..relativeCubicTo(0.119, -0.5, 0.19, -0.999, 0.19, -1.498)
  ..relativeCubicTo(0, -3.401, -2.759, -5.947, -5.946, -5.947)
  ..relativeCubicTo(-0.642, 0, -1.26, 0.095, -1.88, 0.31)
  ..arcToPoint(
    const Offset(10.205, 0),
    radius: const Radius.circular(5.962),
    clockwise: false,
  )
  ..relativeArcToPoint(
    const Offset(-5.827, 4.757),
    radius: const Radius.circular(5.947),
    clockwise: false,
  )
  ..cubicTo(1.713, 5.447, 0, 7.945, 0, 10.49)
  ..relativeCubicTo(0, 1.666, 0.713, 3.283, 1.998, 4.448)
  ..relativeCubicTo(-0.119, 0.5, -0.19, 1, -0.19, 1.499)
  ..relativeCubicTo(0, 3.401, 2.759, 5.946, 5.946, 5.946)
  ..relativeCubicTo(0.642, 0, 1.26, -0.095, 1.88, -0.309)
  ..relativeArcToPoint(
    const Offset(4.162, 1.713),
    radius: const Radius.circular(5.96),
    clockwise: false,
  )
  ..close();
