import 'dart:math' as math;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:mermaid_core/mermaid_core.dart' as core;
import 'package:mermaid_flutter/mermaid_flutter.dart';

import '../l10n/l10n_context.dart';

class FlowchartCanvas extends StatelessWidget {
  const FlowchartCanvas({super.key, required this.scene});
  final core.RenderScene scene;

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: Size(scene.size.width, scene.size.height),
    painter: ScenePainter(scene),
  );
}

/// MermaidView only takes source. Keep the card's resolved layout while
/// changing the viewport, so fit, zoom and export never reflow a diagram.
class MermaidFlowchartView extends StatelessWidget {
  const MermaidFlowchartView({super.key, required this.scene});
  final core.RenderScene scene;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (_, constraints) => _Viewport(
      key: ValueKey(scene.size),
      viewport: constraints.biggest,
      scene: scene,
    ),
  );
}

class _Viewport extends StatefulWidget {
  const _Viewport({super.key, required this.viewport, required this.scene});
  final Size viewport;
  final core.RenderScene scene;

  @override
  State<_Viewport> createState() => _ViewportState();
}

class _ViewportState extends State<_Viewport> {
  late final _transform = TransformationController(_fit());
  bool _locked = false;

  @override
  void didUpdateWidget(_Viewport oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.viewport != oldWidget.viewport) _transform.value = _fit();
  }

  @override
  void dispose() {
    _transform.dispose();
    super.dispose();
  }

  Matrix4 _fit() {
    final size = widget.scene.size;
    final view = widget.viewport;
    final scale = math
        .min((view.width - 32) / size.width, (view.height - 32) / size.height)
        .clamp(0.01, 8.0);
    return Matrix4.identity()
      ..translateByDouble(
        (view.width - size.width * scale) / 2,
        (view.height - size.height * scale) / 2,
        0,
        1,
      )
      // InteractiveViewer reads the largest of all three axes.
      ..scaleByDouble(scale, scale, scale, 1);
  }

  void _zoom(double factor) {
    final center = widget.viewport.center(Offset.zero);
    final point = _transform.toScene(center);
    final scale = (_transform.value.getMaxScaleOnAxis() * factor).clamp(
      0.01,
      8.0,
    );
    _transform.value = Matrix4.identity()
      ..translateByDouble(
        center.dx - point.dx * scale,
        center.dy - point.dy * scale,
        0,
        1,
      )
      ..scaleByDouble(scale, scale, scale, 1);
  }

  void _move(double x, double y) {
    _transform.value = Matrix4.translationValues(x, y, 0)
      ..multiply(_transform.value);
  }

  @override
  Widget build(BuildContext context) {
    final strings = context.v2L10n;
    final labels = WidgetsLocalizations.of(context);
    Widget button(IconData icon, String label, VoidCallback action) =>
        IconButton(
          icon: Icon(icon, size: 20),
          tooltip: label,
          onPressed: action,
          visualDensity: VisualDensity.compact,
        );
    return Stack(
      fit: StackFit.expand,
      children: [
        InteractiveViewer(
          transformationController: _transform,
          constrained: false,
          boundaryMargin: const EdgeInsets.all(double.infinity),
          minScale: 0.01,
          maxScale: 8,
          panEnabled: !_locked,
          scaleEnabled: !_locked,
          child: Semantics(
            image: true,
            label: strings.mermaidDiagramLabel,
            child: RepaintBoundary(child: FlowchartCanvas(scene: widget.scene)),
          ),
        ),
        Positioned(
          right: 8,
          bottom: 8,
          child: Card(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    button(
                      _locked ? Symbols.lock : Symbols.open_with,
                      _locked ? strings.mermaidUnlock : strings.mermaidLock,
                      () => setState(() => _locked = !_locked),
                    ),
                    button(
                      Symbols.arrow_upward,
                      labels.reorderItemUp,
                      () => _move(0, 64),
                    ),
                    button(
                      Symbols.add,
                      strings.mermaidZoomIn,
                      () => _zoom(1.25),
                    ),
                  ],
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    button(
                      Symbols.arrow_back,
                      labels.reorderItemLeft,
                      () => _move(64, 0),
                    ),
                    button(
                      Symbols.fit_screen,
                      strings.mermaidFit,
                      () => _transform.value = _fit(),
                    ),
                    button(
                      Symbols.arrow_forward,
                      labels.reorderItemRight,
                      () => _move(-64, 0),
                    ),
                  ],
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const SizedBox(width: 40),
                    button(
                      Symbols.arrow_downward,
                      labels.reorderItemDown,
                      () => _move(0, -64),
                    ),
                    button(
                      Symbols.remove,
                      strings.mermaidZoomOut,
                      () => _zoom(0.8),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
