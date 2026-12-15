import 'dart:convert';

import 'package:flutter/foundation.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../shared/theme/leaf_palette.dart';
import '../../shared/widgets/app_indeterminate_progress.dart';
import 'leaf_wind_keyframes.dart';

/// "Leaves in the wind" (#632): three leaves the wind carries, the owner's
/// animation for Thinking and Reasoning in the composer's status, in the
/// leaf palette of the theme in use. It holds its first pose under reduced
/// motion and pauses with its ticker; the status text already says what it
/// means, so it is left out of semantics.
class LeafWindIcon extends StatefulWidget {
  const LeafWindIcon({super.key, this.size = 20});

  final double size;

  /// One loop of the animation.
  static const cycle = Duration(seconds: 36);

  @override
  State<LeafWindIcon> createState() => _LeafWindIconState();
}

class _LeafWindIconState extends State<LeafWindIcon>
    with SingleTickerProviderStateMixin {
  late final _clock = AnimationController(
    vsync: this,
    duration: LeafWindIcon.cycle,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (AppIndeterminate.motion(context)) {
      if (!_clock.isAnimating) {
        // Its place in the loop comes from the wall clock, so a status that
        // rebuilds (a new heading while reasoning) does not start it over.
        final cycle = LeafWindIcon.cycle.inMilliseconds;
        _clock.value =
            (DateTime.now().millisecondsSinceEpoch % cycle) / cycle.toDouble();
        _clock.repeat();
      }
    } else {
      _clock
        ..stop()
        ..value = 0;
    }
  }

  /// The keyframe shown: the drawing changes 25 times a second, so it
  /// repaints that often, not on every display frame.
  late final _keyframe = ValueNotifier<int>(0);

  @override
  void initState() {
    super.initState();
    _clock.addListener(() {
      _keyframe.value = (_clock.value * (leafWindFrames - 1)).floor();
    });
  }

  @override
  void dispose() {
    _clock.dispose();
    _keyframe.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = LeafPaletteTheme.of(context);
    final colors = leafPaletteColors[palette]!;
    return ExcludeSemantics(
      child: RepaintBoundary(
        child: CustomPaint(
          key: const ValueKey('leaf-wind-icon'),
          size: Size.square(widget.size),
          painter: LeafWindPainter(
            clock: _clock,
            repaint: _keyframe,
            colors: Theme.of(context).brightness == Brightness.light
                ? colors.light
                : colors.dark,
          ),
        ),
      ),
    );
  }
}

/// Draws the leaves at [clock]'s point of the loop.
class LeafWindPainter extends CustomPainter {
  LeafWindPainter({
    required this.clock,
    required this.colors,
    Listenable? repaint,
  }) : super(repaint: repaint ?? clock);

  final Animation<double> clock;

  /// Three gradients of three stops, the vein's shadow and its highlight.
  final List<Color> colors;

  static final Float32List _frames = _decode();

  static Float32List _decode() {
    final bytes = base64Decode(leafWindKeyframes);
    final data = ByteData.sublistView(bytes);
    final values = Float32List(bytes.length ~/ 2);
    for (var i = 0; i < values.length; i++) {
      final scale =
          leafWindScales[(i ~/ leafWindFrames) % leafWindSeriesPerLeaf];
      values[i] = data.getInt16(i * 2, Endian.little) / scale;
    }
    return values;
  }

  /// [series] of [leaf] at [frame], between keyframes linearly.
  static double value(int leaf, int series, double frame) {
    final base = (leaf * leafWindSeriesPerLeaf + series) * leafWindFrames;
    final i = frame.floor().clamp(0, leafWindFrames - 1);
    final next = (i + 1).clamp(0, leafWindFrames - 1);
    final t = frame - i;
    return _frames[base + i] * (1 - t) + _frames[base + next] * t;
  }

  static final _body = Path()
    ..moveTo(-.09, .71)
    ..cubicTo(-.93, .32, -.55, -.5, .16, -.98)
    ..cubicTo(.2, -.62, .71, -.26, .54, .27)
    ..quadraticBezierTo(.42, .68, .016, .735)
    ..lineTo(.002, .93)
    ..quadraticBezierTo(-.05, 1.03, -.11, .94)
    ..close();

  static final _shadow = Path()
    ..moveTo(.16, -.98)
    ..cubicTo(.20, -.62, .71, -.26, .54, .27)
    ..quadraticBezierTo(.42, .68, .016, .735)
    ..quadraticBezierTo(-.12, .05, .16, -.98)
    ..close();

  static final _highlight = Path()
    ..moveTo(-.096, .714)
    ..quadraticBezierTo(-.155, .02, .116, -.667)
    ..quadraticBezierTo(-.046, .008, .022, .734)
    ..close();

  /// Each leaf's gradient line within its bounds, and its stops.
  static const _gradients = [
    (Alignment(-.5, -1), Alignment(.4, 1), [0.0, .48, 1.0]),
    (Alignment(-.2, -1), Alignment(.38, 1), [0.0, .54, 1.0]),
    (Alignment(-.4, -1), Alignment(.4, 1), [0.0, .48, 1.0]),
  ];

  /// The leaf's bounds, the same for every frame.
  static final _bounds = _body.getBounds();

  /// Each leaf's gradient, made once per palette and shared by painters.
  static final _shaderCache = Expando<List<Shader>>('leaf shaders');

  List<Shader> get _shaders => _shaderCache[colors] ??= [
    for (var leaf = 0; leaf < 3; leaf++)
      LinearGradient(
        begin: _gradients[leaf].$1,
        end: _gradients[leaf].$2,
        colors: colors.sublist(leaf * 3, leaf * 3 + 3),
        stops: _gradients[leaf].$3,
      ).createShader(_bounds),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final frame = clock.value * (leafWindFrames - 1);
    canvas
      ..save()
      ..clipRect(Offset.zero & size)
      // The drawing's view box is 32 units across, centered on 0.
      ..translate(size.width / 2, size.height / 2)
      ..scale(size.shortestSide / 32);
    for (var leaf = 0; leaf < 3; leaf++) {
      final opacity = value(leaf, 0, frame).clamp(0.0, 1.0);
      if (opacity <= 0) continue;
      // A layer only to fade a leaf, bounded to the drawing.
      if (opacity >= 1) {
        canvas.save();
      } else {
        canvas.saveLayer(
          const Rect.fromLTWH(-16, -16, 32, 32),
          Paint()..color = Color.fromRGBO(0, 0, 0, opacity),
        );
      }
      canvas
        ..translate(value(leaf, 1, frame), value(leaf, 2, frame))
        ..rotate(value(leaf, 3, frame) * 3.141592653589793 / 180)
        ..scale(value(leaf, 4, frame), value(leaf, 5, frame))
        ..drawPath(_body, Paint()..shader = _shaders[leaf])
        ..drawPath(_shadow, Paint()..color = colors[9].withValues(alpha: .23))
        ..drawPath(
          _highlight,
          Paint()..color = colors[10].withValues(alpha: .87),
        )
        ..restore();
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(LeafWindPainter old) =>
      old.clock != clock || !listEquals(old.colors, colors);
}
