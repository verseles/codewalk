import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:mermaid_core/mermaid_core.dart' as m;
import 'package:mermaid_flutter/mermaid_flutter.dart';

/// A null result leaves rendering (including parse errors and special looks)
/// to the package. Call only after the source and expansion budget checks.
m.RenderScene? flowchartScene(
  String source,
  m.MermaidTheme theme, {
  required double availableWidth,
}) {
  try {
    if (m.detectDiagramType(source) != m.DiagramType.flowchart ||
        source.contains('%%{') ||
        source.trimLeft().startsWith('---') ||
        m.resolveLayout(source) != 'dagre') {
      return null;
    }
    final graph = m.parseFlowchart(source);
    if (graph.nodes.isEmpty) return null;
    final style = _FlowStyle(graph, theme);
    m.RenderScene layout(m.FlowDirection direction) => m.layoutFlowchart(
      m.FlowGraph(
        direction: direction,
        nodes: style.layoutNodes,
        edges: graph.edges,
        classDefs: graph.classDefs,
        subgraphs: graph.subgraphs,
        title: graph.title,
      ),
      measurer: const _BoldMeasurer(),
      theme: theme,
      config: const m.FlowchartConfig(curve: 'linear', wrappingWidth: 184),
    );

    var scene = layout(graph.direction);
    // Turning a fork on its side can actually make it wider. Only reflow a
    // short, single chain, and only when its authored layout doesn't fit.
    if (scene.size.width > availableWidth && _canStack(graph)) {
      final stacked = layout(m.FlowDirection.tb);
      if (stacked.size.width < scene.size.width) scene = stacked;
    }
    style.numberSteps(scene);
    return m.RenderScene(
      size: scene.size,
      background: scene.background,
      nodes: scene.nodes.map(style.draw).toList(),
    );
  } on Object {
    // An unfamiliar scene or an incomplete streaming source must still get
    // the standard renderer's normal fallback.
    return null;
  }
}

bool _canStack(m.FlowGraph graph) {
  if (graph.direction != m.FlowDirection.lr ||
      graph.subgraphs.isNotEmpty ||
      graph.nodes.length > 10 ||
      graph.edges.any((edge) => edge.stroke == m.EdgeStroke.invisible) ||
      graph.edges.length != graph.nodes.length - 1) {
    return false;
  }
  final next = {for (final edge in graph.edges) edge.from: edge.to};
  final starts = graph.nodes.keys.toSet()..removeAll(next.values);
  if (starts.length != 1 || next.length != graph.edges.length) return false;
  String? id = starts.single;
  while (id != null) {
    id = next.remove(id);
  }
  return next.isEmpty;
}

m.TextStyleSpec _bold(m.TextStyleSpec style) =>
    style.copyWith(fontWeight: style.fontWeight >= 700 ? 900 : 700);

class _BoldMeasurer implements m.TextMeasurer {
  const _BoldMeasurer();

  @override
  m.Size measure(String text, m.TextStyleSpec style, {double? maxWidth}) =>
      const FlutterTextMeasurer().measure(
        text,
        _bold(style),
        maxWidth: maxWidth,
      );
}

class _FlowStyle {
  _FlowStyle(this.graph, this.theme) {
    for (final (index, group) in graph.subgraphs.indexed) {
      final color = [theme.cScale4, theme.cScale6, theme.cScale5][index % 3];
      accents[group.id] = color;
      for (final id in group.nodeIds) {
        accents[id] = color;
      }
    }
    for (final node in graph.nodes.values) {
      // Every box gets our radius and a step number, also one the author
      // colored with `class`, `:::` or `style` (#626); only an uncolored one
      // takes the theme's colors.
      final box =
          node.shape == m.FlowNodeShape.plain ||
          node.shape == m.FlowNodeShape.rect ||
          node.shape == m.FlowNodeShape.rounded;
      if (box) boxes.add(node.id);
      if (box &&
          node.styles.isEmpty &&
          node.classes.isEmpty &&
          !graph.classDefs.containsKey('default')) {
        tinted.add(node.id);
      }
      // Both kinds get our radius. Reserve the full rectangular gutter for
      // the badge before Dagre routes edges to the final perimeter.
      layoutNodes[node.id] = box && node.shape == m.FlowNodeShape.rounded
          ? node.copyWith(shape: m.FlowNodeShape.rect)
          : node;
    }
    // An author who numbered a step numbers the diagram: no second scheme.
    numbered = graph.nodes.values.any(
      (node) => _leadingNumber.hasMatch(node.label.text),
    );
  }

  static final _leadingNumber = RegExp(r'^\s*(<[^>]+>\s*)*\d');

  final m.FlowGraph graph;
  final m.MermaidTheme theme;
  final accents = <String, m.Color>{};
  final layoutNodes = <String, m.FlowNode>{};
  final boxes = <String>{};

  /// Boxes without the author's colors, drawn in the theme's.
  final tinted = <String>{};
  final numbers = <String, int>{};
  late final bool numbered;

  void numberSteps(m.RenderScene scene) {
    if (numbered) return;
    final simple = {
      for (final node in scene.nodes.whereType<m.SceneGroup>())
        if (node.role == m.SceneGroupRole.node &&
            node.children.length == 2 &&
            node.children.last is m.SceneText)
          node.id,
    };
    for (final id in boxes.where(simple.contains)) {
      numbers[id] = numbers.length + 1;
    }
  }

  m.SceneNode draw(m.SceneNode node) {
    if (node is m.SceneText) {
      return node.copyWith(style: _bold(node.style));
    }
    if (node is! m.SceneGroup) return node;
    final children = node.children.map(draw).toList();
    final box = node.role == m.SceneGroupRole.node && boxes.contains(node.id);
    final accent = _accent(accents[node.id] ?? theme.cScale4);
    for (final (i, child) in children.indexed) {
      if (child is! m.SceneShape) continue;
      final geometry = child.geometry;
      if (node.role == m.SceneGroupRole.edge &&
          child.paintRole == m.ScenePaintRole.edgeStroke &&
          geometry is m.PathGeometry &&
          graph.edges[node.edge!.linkIndex].interpolate == null) {
        children[i] = child.copyWith(geometry: _softBends(geometry));
      }
      // A decision and the other angular shapes keep their outline, with
      // corners that match the boxes (#637).
      if (node.role == m.SceneGroupRole.node &&
          child.paintRole == m.ScenePaintRole.nodeBody &&
          !box) {
        if (geometry is m.PolygonGeometry) {
          children[i] = child.copyWith(geometry: _softCorners(geometry));
        } else if (geometry is m.RectGeometry && geometry.rx == 0) {
          final side = math.min(geometry.rect.width, geometry.rect.height);
          final radius = math.min(6.0, side / 2);
          children[i] = child.copyWith(
            geometry: m.RectGeometry(geometry.rect, rx: radius, ry: radius),
          );
        }
      }
      if (geometry is! m.RectGeometry) continue;
      final rect = geometry.rect;
      if (node.role == m.SceneGroupRole.edgeLabel && i == 0) {
        children[i] = child.copyWith(
          geometry: m.RectGeometry(rect.inflate(2), rx: 9, ry: 9),
          fill: m.Fill(theme.background.withOpacity(1)),
          stroke: m.Stroke(color: theme.lineColor),
        );
      } else if (node.role == m.SceneGroupRole.cluster && i == 0) {
        children[i] = child.copyWith(
          geometry: m.RectGeometry(rect, rx: 14, ry: 14),
          fill: m.Fill(_tint(accent, 0.06)),
          stroke: m.Stroke(color: accent),
        );
      } else if (box && child.paintRole == m.ScenePaintRole.nodeBody) {
        if (tinted.contains(node.id)) {
          children[i] = child.copyWith(
            geometry: m.RectGeometry(rect, rx: 11, ry: 11),
            fill: m.Fill(_tint(accent, 0.12)),
            stroke: m.Stroke(color: accent, width: 1.5),
          );
          if (numbers[node.id] case final number?) {
            _number(children, rect, number, accent);
          }
          break;
        }
        // The author's fill, stroke and dashes stay; only the corners round.
        children[i] = child.copyWith(
          geometry: m.RectGeometry(rect, rx: 11, ry: 11),
        );
        // A see-through fill shows the theme's background under it.
        final fill = child.fill?.color;
        if (fill != null) _readableText(children, _over(fill));
        final stroke = child.stroke?.color;
        if (numbers[node.id] case final number?) {
          _number(
            children,
            rect,
            number,
            stroke == null || stroke.alpha == 0 ? accent : stroke,
          );
        }
        break;
      }
    }
    return m.SceneGroup(
      id: node.id,
      role: node.role,
      semanticLabel: node.semanticLabel,
      link: node.link,
      tooltip: node.tooltip,
      edge: node.edge,
      children: children,
    );
  }

  // Opaque blends keep nested groups from accumulating tint.
  m.Color _tint(m.Color accent, double amount) => m.Color(
    ui.Color.lerp(
      ui.Color(theme.background.value),
      ui.Color(accent.value),
      amount,
    )!.toARGB32(),
  );

  m.Color _accent(m.Color color) {
    final fill = _tint(color, 0.12);
    return _contrast(color, fill) >= 3 ? color : theme.textColor;
  }

  /// [color] as it shows over the theme's background.
  m.Color _over(m.Color color) => m.Color(
    ui.Color.alphaBlend(
      ui.Color(color.value),
      ui.Color(theme.background.value),
    ).toARGB32(),
  );

  /// A label the author left in the theme's text color is made readable on
  /// the author's fill, white or black.
  void _readableText(List<m.SceneNode> children, m.Color fill) {
    for (final (i, child) in children.indexed) {
      if (child is! m.SceneText || child.color != theme.textColor) continue;
      if (_contrast(child.color, fill) >= 4.5) continue;
      const white = m.Color(0xffffffff);
      children[i] = child.copyWith(
        color:
            _contrast(white, fill) >= _contrast(const m.Color(0xff000000), fill)
            ? white
            : const m.Color(0xff000000),
      );
    }
  }

  void _number(
    List<m.SceneNode> children,
    m.Rect rect,
    int index,
    m.Color color,
  ) {
    final label = children.last as m.SceneText;
    // The layout adds extra paint tolerance to label bounds. Share the
    // remaining gutters asymmetrically without shrinking the measured label.
    final dx = math.max(0.0, 32 - (label.bounds.left - rect.left));
    if (label.bounds.right + dx > rect.right - 8 || rect.height < 28) return;
    final center = m.Point(rect.left + 16, rect.center.y);
    final text = '$index';
    final spec = label.style.copyWith(fontSize: index < 10 ? 11 : 9);
    final measured = const FlutterTextMeasurer().measure(text, spec);
    if (measured.width > 18 || measured.height > 17) return;
    children.last = label.copyWith(bounds: label.bounds.translate(dx, 0));
    const white = m.Color(0xffffffff);
    children.addAll([
      m.SceneShape(geometry: m.CircleGeometry(center, 10), fill: m.Fill(color)),
      m.SceneText(
        text: text,
        style: spec,
        bounds: m.Rect.fromCenter(center, measured.width, measured.height),
        color: _contrast(color, white) >= 4.5
            ? white
            : const m.Color(0xff000000),
      ),
    ]);
  }
}

double _contrast(m.Color a, m.Color b) {
  final x = ui.Color(a.value).computeLuminance() + 0.05;
  final y = ui.Color(b.value).computeLuminance() + 0.05;
  return math.max(x, y) / math.min(x, y);
}

/// Cut short enough that an edge ending on a corner still reads as touching.
m.ShapeGeometry _softCorners(m.PolygonGeometry polygon) {
  final points = polygon.points;
  if (points.length < 3) return polygon;
  final result = <m.PathCommand>[];
  for (final (i, p) in points.indexed) {
    final before = points[(i - 1) % points.length];
    final after = points[(i + 1) % points.length];
    final a = p.distanceTo(before);
    final b = p.distanceTo(after);
    if (a == 0 || b == 0) return polygon;
    final cut = math.min(8.0, math.min(a, b) / 3);
    final start = p + (before - p) * (cut / a);
    result
      ..add(i == 0 ? m.MoveTo(start) : m.LineTo(start))
      ..add(m.QuadTo(p, p + (after - p) * (cut / b)));
  }
  return m.PathGeometry(result..add(const m.ClosePath()));
}

/// Preserve marker tangents and leave pre-curved paths (e.g. loops) alone.
m.PathGeometry _softBends(m.PathGeometry path) {
  final commands = path.commands;
  if (commands.length < 3 ||
      commands.first is! m.MoveTo ||
      commands.skip(1).any((c) => c is! m.LineTo)) {
    return path;
  }
  final points = [
    (commands.first as m.MoveTo).p,
    ...commands.skip(1).cast<m.LineTo>().map((line) => line.p),
  ];
  final result = <m.PathCommand>[commands.first];
  for (var i = 1; i < points.length - 1; i++) {
    final p = points[i];
    final before = points[i - 1];
    final after = points[i + 1];
    final a = p.distanceTo(before);
    final b = p.distanceTo(after);
    final radius = math.min(8.0, math.min(a, b) / 2);
    if (radius == 0 || (a + b - before.distanceTo(after)).abs() < 0.01) {
      result.add(commands[i]);
      continue;
    }
    result
      ..add(m.LineTo(p + (before - p) * (radius / a)))
      ..add(m.QuadTo(p, p + (after - p) * (radius / b)));
  }
  return m.PathGeometry(result..add(commands.last));
}
