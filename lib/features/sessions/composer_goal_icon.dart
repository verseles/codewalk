import 'dart:math';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../shared/widgets/app_indeterminate_progress.dart';
import 'composer_goal.dart';

/// The orange of a goal that waits for the user and the green of a met one,
/// readable on either brightness.
Color goalSignColor(ColorScheme scheme, ComposerGoalSign sign) {
  final dark = scheme.brightness == Brightness.dark;
  return switch (sign) {
    ComposerGoalSign.none => scheme.onSurfaceVariant,
    ComposerGoalSign.active => scheme.primary,
    ComposerGoalSign.stopped =>
      dark ? const Color(0xFFFFB454) : const Color(0xFFB45309),
    ComposerGoalSign.met =>
      dark ? const Color(0xFF57C878) : const Color(0xFF15803D),
  };
}

/// The composer's + as its conversation's goal has it (#641): the usual plus,
/// rings that breathe while the goal is pursued, two bars while it waits, and
/// a check once met. What it means is the button's to say.
class ComposerGoalIcon extends StatelessWidget {
  const ComposerGoalIcon({
    super.key,
    required this.sign,
    this.breathing = true,
    this.size = 22,
  });

  final ComposerGoalSign sign;

  /// Off while the conversation is not current: the rings then hold still.
  final bool breathing;
  final double size;

  @override
  Widget build(BuildContext context) {
    final color = goalSignColor(Theme.of(context).colorScheme, sign);
    return switch (sign) {
      ComposerGoalSign.none => Icon(Symbols.add, size: size),
      ComposerGoalSign.active => _Rings(
        color: color,
        size: size,
        breathing: breathing && AppIndeterminate.motion(context),
      ),
      ComposerGoalSign.stopped => Icon(
        Symbols.pause,
        size: size + 2,
        weight: 700,
        color: color,
      ),
      ComposerGoalSign.met => Icon(
        Symbols.check,
        size: size,
        weight: 700,
        color: color,
      ),
    };
  }
}

class _Rings extends StatefulWidget {
  const _Rings({
    required this.color,
    required this.size,
    required this.breathing,
  });

  final Color color;
  final double size;
  final bool breathing;

  /// One breath, in and out.
  static const cycle = Duration(seconds: 4);

  /// Redraws a second: smooth for so slow a move, at a fraction of the cost.
  static const _rate = 20;

  @override
  State<_Rings> createState() => _RingsState();
}

class _RingsState extends State<_Rings> with SingleTickerProviderStateMixin {
  late final _clock = AnimationController(vsync: this, duration: _Rings.cycle);
  late final _frame = ValueNotifier<int>(0);

  static final int _frames = _Rings.cycle.inSeconds * _Rings._rate;

  @override
  void initState() {
    super.initState();
    _clock.addListener(() => _frame.value = (_clock.value * _frames).floor());
    _follow();
  }

  @override
  void didUpdateWidget(_Rings old) {
    super.didUpdateWidget(old);
    if (old.breathing != widget.breathing) _follow();
  }

  void _follow() {
    if (widget.breathing) {
      _clock.repeat();
    } else {
      _clock.stop();
    }
  }

  @override
  void dispose() {
    _clock.dispose();
    _frame.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: RepaintBoundary(
      child: CustomPaint(
        key: const ValueKey('composer-goal-rings'),
        size: Size.square(widget.size),
        painter: _RingsPainter(_frame, _frames, widget.color),
      ),
    ),
  );
}

class _RingsPainter extends CustomPainter {
  _RingsPainter(this.frame, this.frames, this.color) : super(repaint: frame);

  final ValueNotifier<int> frame;
  final int frames;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    // 0 fully in, 1 fully out, easing at both ends.
    final breath = (1 - cos(2 * pi * frame.value / frames)) / 2;
    final center = size.center(Offset.zero);
    final unit = size.shortestSide / 22;
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8 * unit
      ..color = color;
    canvas
      ..drawCircle(center, (1.6 + .6 * breath) * unit, Paint()..color = color)
      ..drawCircle(center, (4.4 + 1.4 * breath) * unit, line)
      ..drawCircle(center, (7.6 + 2.4 * breath) * unit, line);
  }

  @override
  bool shouldRepaint(_RingsPainter old) =>
      old.frame != frame || old.color != color;
}
