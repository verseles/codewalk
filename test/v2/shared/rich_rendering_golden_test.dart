@TestOn('vm')
library;

import 'package:codewalk/features/sessions/session_timeline_tile.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/rendering/render_mermaid_block.dart';
import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

ItemMeta _meta(String id) => ItemMeta(
  id: ItemId('golden/$id'),
  generation: 'golden',
  status: OpenValue.unknown('golden'),
  source: SourceProvenance(
    harness: const HarnessRef(HostId('h'), HarnessInstanceId('test')),
    version: '2.0.22',
    nativeType: 'assistant',
  ),
);

/// The fixture lays out 610 logical px tall, but the shrink-wrapped height can
/// be reported a float sliver above it on some architectures. The golden capture
/// rounds with `ceil`, so that sliver becomes a 1px taller image on one host
/// and an exact one on another, and `matchesGoldenFile` rejects any size
/// mismatch before comparing pixels. Pinning the golden canvas to an integral height
/// keeps the captured image size identical everywhere; the sub-pixel sliver is
/// clipped, not lost.
const double _goldenCanvasHeight = 610;

Widget _goldenBody() => SessionTimelineTile(
  item: AssistantText(
    meta: _meta('a1'),
    text:
        '# Title\n\n- item\n\n| a | b |\n|---|---|\n| c | d |\n\n'
        '```dart\nfinal x = 1;\n```\n\n'
        r'Inline $E = mc^2$ text.'
        '\n\n'
        '<b>Bold</b> <progress value="40" max="100"></progress>\n\n'
        '```mermaid\ngraph TD; A-->B\n```',
    complete: true,
  ),
);

Future<void> _pumpGolden(
  WidgetTester tester,
  Locale locale,
  Size size,
  Brightness brightness,
) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      locale: locale,
      localizationsDelegates: V2Localizations.localizationsDelegates,
      supportedLocales: V2Localizations.supportedLocales,
      theme: ThemeData(
        colorSchemeSeed: Colors.teal,
        brightness: brightness,
        useMaterial3: true,
      ),
      home: Scaffold(
        body: RepaintBoundary(
          key: const ValueKey('rich_golden'),
          child: SizedBox(
            height: _goldenCanvasHeight,
            child: SingleChildScrollView(child: _goldenBody()),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  expect(
    tester.getSize(find.byType(SessionTimelineTile)).height,
    closeTo(_goldenCanvasHeight, 0.01),
    reason:
        'The fixture must keep matching the pinned golden canvas; otherwise '
        'the capture clips it silently instead of failing on a size change.',
  );
}

void main() {
  for (final brightness in Brightness.values) {
    testWidgets('grouped Mermaid flowchart ${brightness.name}', (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: V2Localizations.localizationsDelegates,
          supportedLocales: V2Localizations.supportedLocales,
          theme: ThemeData(
            brightness: brightness,
            colorSchemeSeed: Colors.teal,
          ),
          home: const Scaffold(
            body: RepaintBoundary(
              key: ValueKey('grouped-flow'),
              child: RenderMermaidBlock(
                code:
                    'flowchart TD\nsubgraph Plan\nA[Start] -->|ready| B[Review]\nend\nB --> C[Save]\nB --> D[Retry]',
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await expectLater(
        find.byKey(const ValueKey('grouped-flow')),
        matchesGoldenFile('goldens/mermaid_${brightness.name}.png'),
      );
    });
  }
  final cases = [
    (
      'mobile_light',
      const Size(390, 844),
      const Locale('en'),
      Brightness.light,
    ),
    ('mobile_dark', const Size(390, 844), const Locale('en'), Brightness.dark),
    (
      'desktop_light',
      const Size(1280, 800),
      const Locale('en'),
      Brightness.light,
    ),
    (
      'desktop_dark',
      const Size(1280, 800),
      const Locale('en'),
      Brightness.dark,
    ),
    (
      'mobile_ar_rtl',
      const Size(390, 844),
      const Locale('ar'),
      Brightness.light,
    ),
  ];
  for (final (name, size, locale, brightness) in cases) {
    testWidgets('rich rendering golden $name', (tester) async {
      await _pumpGolden(tester, locale, size, brightness);
      await expectLater(
        find.byKey(const ValueKey('rich_golden')),
        matchesGoldenFile('goldens/$name.png'),
      );
      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    });
  }
}
