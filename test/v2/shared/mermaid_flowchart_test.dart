@TestOn('vm')
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/media/message_image.dart';
import 'package:codewalk/shared/rendering/mermaid_flowchart_scene.dart';
import 'package:codewalk/shared/rendering/mermaid_flowchart_view.dart';
import 'package:codewalk/shared/rendering/mermaid_image_export.dart';
import 'package:codewalk/shared/rendering/render_mermaid_block.dart';
import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:mermaid_core/mermaid_core.dart' as m;
import 'package:mermaid_flutter/mermaid_flutter.dart';
import 'package:provider/provider.dart';

const _flow = '''flowchart TD
subgraph Intake
  A[Start] -->|ready| B[Review]
end
B --> C{OK?}
C --> D[Save]
C --> E[Retry]''';
const _chain = 'flowchart LR\n A[Start] --> B[Review] --> C[Finish]';
const _bad = 'not a diagram {{{';
final _export = find.byKey(const ValueKey('mermaid-export-image'));
final _fullscreen = find.byKey(const ValueKey('mermaid-fullscreen-open'));

class _Sink implements MessageImageSink {
  _Sink({
    this.mode = MessageImageMode.share,
    this.outcome = MessageImageOutcome.shared,
  });
  @override
  final MessageImageMode mode;
  final MessageImageOutcome outcome;
  final sent = Completer<Uint8List>();
  late bool saved;
  late String name;
  Rect? anchor;
  int count = 0;

  @override
  Future<MessageImageOutcome> deliver(
    Uint8List png, {
    required String fileName,
    Rect? origin,
    bool save = false,
  }) async {
    saved = save;
    name = fileName;
    anchor = origin;
    count++;
    sent.complete(png);
    return outcome;
  }
}

Widget _app(
  String code, {
  _Sink? sink,
  double width = 360,
  Brightness brightness = Brightness.light,
  Widget? body,
}) => Provider<MessageImageSink?>.value(
  value: sink,
  child: MaterialApp(
    localizationsDelegates: V2Localizations.localizationsDelegates,
    supportedLocales: V2Localizations.supportedLocales,
    theme: ThemeData(brightness: brightness, colorSchemeSeed: Colors.teal),
    home: Scaffold(
      body: SingleChildScrollView(
        child: RepaintBoundary(
          key: const ValueKey('card'),
          child: SizedBox(
            width: width,
            child: body ?? RenderMermaidBlock(code: code),
          ),
        ),
      ),
    ),
  ),
);

Future<img.Image> _png(WidgetTester tester, _Sink sink) async {
  await tester.tap(_export);
  for (var i = 0; i < 100 && !sink.sent.isCompleted; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();
  }
  expect(sink.sent.isCompleted, isTrue);
  await tester.pumpAndSettle();
  return img.decodePng(await sink.sent.future)!;
}

double _contrast(m.Color a, m.Color b) {
  final x = Color(a.value).computeLuminance() + 0.05;
  final y = Color(b.value).computeLuminance() + 0.05;
  return x > y ? x / y : y / x;
}

void main() {
  for (final brightness in Brightness.values) {
    testWidgets(
      'measured labels, rounded steps, edges and groups ($brightness)',
      (tester) async {
        await tester.pumpWidget(_app(_flow, brightness: brightness));
        final scene = tester
            .widget<FlowchartCanvas>(find.byType(FlowchartCanvas))
            .scene;
        final groups = scene.nodes.whereType<m.SceneGroup>();
        final start = groups.singleWhere((g) => g.id == 'A');
        final box = start.children.first as m.SceneShape;
        final label = start.children.whereType<m.SceneText>().first;
        final badge = start.children.whereType<m.SceneShape>().last;
        final circle = badge.geometry as m.CircleGeometry;
        final number = start.children.last as m.SceneText;
        expect(number.text, '1');
        expect(circle.center.x + circle.radius, lessThan(label.bounds.left));
        expect(
          _contrast(number.color, badge.fill!.color),
          greaterThanOrEqualTo(4.5),
        );
        expect(
          _contrast(label.color, box.fill!.color),
          greaterThanOrEqualTo(4.5),
        );
        expect(
          _contrast(box.stroke!.color, box.fill!.color),
          greaterThanOrEqualTo(3),
        );
        expect((box.geometry as m.RectGeometry).rx, greaterThan(6));
        expect(
          groups.singleWhere((g) => g.id == 'C').children.first,
          isA<m.SceneShape>().having(
            (s) => s.geometry,
            'decision',
            isA<m.PathGeometry>().having(
              (path) => path.commands.whereType<m.QuadTo>().length,
              'rounded corners',
              4,
            ),
          ),
        );
        final cluster = groups.firstWhere(
          (g) => g.role == m.SceneGroupRole.cluster,
        );
        expect(
          (cluster.children.first as m.SceneShape).fill!.color,
          isNot(scene.background),
        );
        final edge = groups.singleWhere(
          (g) => g.role == m.SceneGroupRole.edgeLabel,
        );
        final pill = edge.children.first as m.SceneShape;
        expect(pill.stroke, isNotNull);
        expect((pill.geometry as m.RectGeometry).rx, greaterThan(2));
        expect(edge.children.whereType<m.SceneText>().single.text, 'ready');
        final children = groups.expand((g) => g.children);
        expect(
          children.whereType<m.SceneText>().map((t) => t.style.fontWeight),
          everyElement(700),
        );
        final paths = children
            .whereType<m.SceneShape>()
            .where((s) => s.paintRole == m.ScenePaintRole.edgeStroke)
            .map((s) => s.geometry as m.PathGeometry);
        expect(
          paths.expand((p) => p.commands).whereType<m.QuadTo>(),
          isNotEmpty,
        );
        for (final group in groups) {
          final bounds = m.sceneBounds(group.children)!;
          expect(bounds.left, greaterThanOrEqualTo(0));
          expect(bounds.top, greaterThanOrEqualTo(0));
          expect(bounds.right, lessThanOrEqualTo(scene.size.width));
          expect(bounds.bottom, lessThanOrEqualTo(scene.size.height));
        }
      },
    );
  }

  testWidgets(
    'only an overflowing compact LR chain stacks; styles and loops survive',
    (tester) async {
      await tester.pumpWidget(_app(_chain));
      final theme = mermaidThemeFor(
        tester.element(find.byType(RenderMermaidBlock)),
      );
      m.RenderScene scene(String source, double width) =>
          flowchartScene(source, theme, availableWidth: width)!;
      final wide = scene(_chain, 900);
      final stacked = scene(_chain, 200);
      expect(stacked.size.width, lessThan(wide.size.width));
      expect(stacked.size.height, greaterThan(wide.size.height));
      for (final source in [
        _chain.replaceFirst('LR', 'RL'),
        'graph LR\nA ~~~ B ~~~ C',
        'graph LR\nA-->B\nA-->C',
        'graph LR\nA-->B\nB-->A\nA-->A',
        'graph LR\nsubgraph Group\nA-->B\nend',
      ]) {
        expect(scene(source, 200).size, scene(source, 900).size);
      }
      final styled = scene(
        'graph TD\n A[Olá 世界] --> B\n style A fill:#123456',
        300,
      );
      final a = styled.nodes.whereType<m.SceneGroup>().singleWhere(
        (g) => g.id == 'A',
      );
      expect((a.children.first as m.SceneShape).fill!.color.value, 0xff123456);
      expect(a.semanticLabel, 'Olá 世界');
      // The author's colors stay, with our rounded corners (#626).
      final body = a.children.first as m.SceneShape;
      expect((body.geometry as m.RectGeometry).rx, 11);
      // Text in the theme's color on a dark fill turns readable.
      final label = a.children.whereType<m.SceneText>().first;
      expect(label.color.value, 0xffffffff);
      // An author who numbered the steps keeps the only numbering.
      final own = scene(
        'graph TD\nA["1 · Edital"] --> B["2 · Fontes"]\nclassDef x fill:#1d4ed8,color:#ffffff\nclass A,B x',
        300,
      );
      final ownA = own.nodes.whereType<m.SceneGroup>().singleWhere(
        (g) => g.id == 'A',
      );
      expect(
        (ownA.children.first as m.SceneShape).fill!.color.value,
        0xff1d4ed8,
      );
      expect(
        ownA.children.whereType<m.SceneShape>().any(
          (shape) => shape.geometry is m.CircleGeometry,
        ),
        isFalse,
      );
      final mixed = scene('graph TD\nA(Start) --> B{OK?} --> C[Save]', 300);
      for (final (id, number) in [('A', '1'), ('C', '2')]) {
        final node = mixed.nodes.whereType<m.SceneGroup>().singleWhere(
          (g) => g.id == id,
        );
        final texts = node.children.whereType<m.SceneText>();
        expect(texts.last.text, number);
        expect(texts.last.bounds.right, lessThan(texts.first.bounds.left));
      }
      final emphasis = scene('graph TD\nA[Check <b>now</b>]', 300);
      final labels = emphasis.nodes
          .whereType<m.SceneGroup>()
          .expand((g) => g.children)
          .whereType<m.SceneText>();
      expect(labels.map((t) => t.style.fontWeight), containsAll([700, 900]));
      expect(
        flowchartScene(
          '%%{init: {"theme": "dark"}}%%\n$_chain',
          theme,
          availableWidth: 300,
        ),
        isNull,
      );
    },
  );

  testWidgets('every angular shape gets soft corners and keeps its colors', (
    tester,
  ) async {
    await tester.pumpWidget(_app(_chain));
    final theme = mermaidThemeFor(
      tester.element(find.byType(RenderMermaidBlock)),
    );
    final scene = flowchartScene(
      'graph TD\n A{Ok?} --> B{{Hex}} --> C[/Lean/] --> D[[Sub]]\n'
      ' D --> E((Round)) --> F@{ shape: fork }\n style A fill:#123456',
      theme,
      availableWidth: 300,
    )!;
    m.SceneShape body(String id) =>
        scene.nodes
                .whereType<m.SceneGroup>()
                .singleWhere((g) => g.id == id)
                .children
                .first
            as m.SceneShape;
    for (final (id, corners) in [('A', 4), ('B', 6), ('C', 4)]) {
      final path = body(id).geometry as m.PathGeometry;
      expect(path.commands.whereType<m.QuadTo>(), hasLength(corners));
      expect(path.commands.last, isA<m.ClosePath>());
    }
    expect(body('A').fill!.color.value, 0xff123456);
    expect((body('D').geometry as m.RectGeometry).rx, 6);
    expect(body('E').geometry, isA<m.CircleGeometry>());
    final fork = body('F').geometry as m.RectGeometry;
    expect(fork.rx, inInclusiveRange(0.5, fork.rect.height / 2));
  });

  testWidgets('fit and successive zoom steps work below and above 100%', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 640);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(_app(_chain.replaceFirst('LR', 'RL')));
    await tester.tap(_fullscreen);
    await tester.pumpAndSettle();
    Matrix4 transform() => tester
        .widget<InteractiveViewer>(find.byType(InteractiveViewer))
        .transformationController!
        .value;
    Future<void> press(String tooltip) async {
      await tester.tap(find.byTooltip(tooltip));
      await tester.pumpAndSettle();
    }

    final fit = transform()[0];
    expect(fit, lessThan(1));
    await press('Zoom out');
    await press('Zoom out');
    expect(transform()[0], closeTo(fit * 0.64, 0.001));
    await press('Zoom in');
    expect(transform()[0], closeTo(fit * 0.8, 0.001));
    final top = transform()[13];
    await press('Move up');
    expect(transform()[13], closeTo(top + 64, 0.001));
    await press('Fit diagram');
    expect(transform()[0], closeTo(fit, 0.001));
    await press('Lock pan and zoom');
    tester.view.physicalSize = const Size(1200, 700);
    await tester.pumpAndSettle();
    expect(find.byTooltip('Enable pan and zoom'), findsOneWidget);
    expect(transform()[0], greaterThan(1));
  });

  testWidgets('other Mermaid types keep package rendering and export', (
    tester,
  ) async {
    for (final code in [
      'sequenceDiagram\nAlice->>Bob: Hello',
      'classDiagram\nAnimal <|-- Duck',
      'gantt\ndateFormat YYYY-MM-DD\nTask :a, 2025-01-01, 1d',
    ]) {
      await tester.pumpWidget(_app(code, sink: _Sink()));
      await tester.pumpAndSettle();
      expect(find.byType(MermaidDiagram), findsOneWidget);
      expect(_export, findsOneWidget, reason: code);
      await tester.tap(_fullscreen);
      await tester.pumpAndSettle();
      expect(find.byType(MermaidView), findsOneWidget);
      expect(_export, findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
    }
  });

  testWidgets(
    'no export for unavailable sink, failed source or stale preview',
    (tester) async {
      await tester.pumpWidget(
        _app(_chain, sink: _Sink(mode: MessageImageMode.none)),
      );
      expect(_export, findsNothing);
      await tester.pumpWidget(_app(_chain, sink: _Sink()));
      expect(_export, findsOneWidget);
      await tester.pumpWidget(_app(_bad, sink: _Sink()));
      await tester.pumpAndSettle();
      expect(_export, findsNothing);
      expect(find.byType(FlowchartCanvas), findsOneWidget);
      await tester.tap(_fullscreen);
      await tester.pumpAndSettle();
      expect(find.byType(MermaidSourceView), findsOneWidget);
      expect(_export, findsNothing);
    },
  );

  for (final platform in [
    TargetPlatform.linux,
    TargetPlatform.windows,
    TargetPlatform.macOS,
    TargetPlatform.android,
    TargetPlatform.iOS,
  ]) {
    testWidgets('full diagram PNG on $platform', (tester) async {
      debugDefaultTargetPlatformOverride = platform;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final mobile =
          platform == TargetPlatform.android || platform == TargetPlatform.iOS;
      final sink = _Sink(
        outcome: mobile
            ? MessageImageOutcome.shared
            : MessageImageOutcome.saved,
      );
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(_app(_chain, sink: sink, width: 240));
      await tester.pumpAndSettle();
      final scene = tester
          .widget<FlowchartCanvas>(find.byType(FlowchartCanvas))
          .scene;
      expect(scene.size.width, greaterThan(240));
      if (mobile) {
        await tester.tap(_fullscreen);
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Zoom in'));
        await tester.pumpAndSettle();
        await tester.drag(find.byType(InteractiveViewer), const Offset(-90, 0));
        await tester.pumpAndSettle();
        expect(
          tester.widget<FlowchartCanvas>(find.byType(FlowchartCanvas)).scene,
          same(scene),
        );
      }
      expect(
        find.byTooltip(mobile ? 'Share image' : 'Save image'),
        findsOneWidget,
      );
      final image = await _png(tester, sink);
      expect(sink.count, 1);
      expect(sink.saved, !mobile);
      expect(sink.anchor!.isEmpty, isFalse);
      expect(sink.name, matches(r'^codewalk-diagram-\d{8}-\d{6}\.png$'));
      expect(image.width, (scene.size.width + 32).ceil());
      expect(image.height, (scene.size.height + 32).ceil());
      final margin = image.getPixel(0, 0);
      final bg = Color(scene.background!.value).toARGB32();
      expect(
        [margin.r, margin.g, margin.b, margin.a],
        [(bg >> 16) & 255, (bg >> 8) & 255, bg & 255, 255],
      );
      expect(
        image.any(
          (p) =>
              p.x > image.width - 70 &&
              (p.r != margin.r || p.g != margin.g || p.b != margin.b),
        ),
        isTrue,
      );
      expect(find.text('Image saved'), mobile ? findsNothing : findsOneWidget);
    });
  }

  testWidgets(
    'oversize rejected before rasterization; failure and cancellation differ',
    (tester) async {
      final sink = _Sink();
      await tester.pumpWidget(
        _app(
          '',
          sink: sink,
          body: const MermaidImageButton(
            scene: m.RenderScene(size: m.Size(100, 18000), nodes: []),
          ),
        ),
      );
      await tester.tap(_export);
      await tester.pumpAndSettle();
      expect(sink.count, 0);
      expect(find.text('Too long to share as an image'), findsOneWidget);
      for (final outcome in [
        MessageImageOutcome.cancelled,
        MessageImageOutcome.failed,
      ]) {
        await tester.pumpWidget(const SizedBox());
        final other = _Sink(outcome: outcome);
        await tester.pumpWidget(_app(_chain, sink: other));
        await _png(tester, other);
        expect(
          find.text('The image could not be made'),
          outcome == MessageImageOutcome.failed ? findsOneWidget : findsNothing,
        );
      }
    },
  );
}
