import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/rendering/markdown_content.dart';
import 'package:codewalk/shared/rendering/svg_block_guard.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';

const _circle =
    '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 120 60">'
    '<circle cx="30" cy="30" r="20" fill="#2bce89"/></svg>';

Future<void> _pump(
  WidgetTester tester,
  String source, {
  Brightness brightness = Brightness.light,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(brightness: brightness),
      localizationsDelegates: V2Localizations.localizationsDelegates,
      supportedLocales: V2Localizations.supportedLocales,
      home: Scaffold(
        body: SingleChildScrollView(
          child: SizedBox(
            width: 360,
            child: MarkdownContent(
              source: source,
              enableCodeHighlight: true,
              enableSvg: true,
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  test('the guard takes a closed drawing with a size (#619)', () {
    expect(svgBlockSize(_circle), (width: 120.0, height: 60.0));
    expect(
      svgBlockSize(
        '<?xml version="1.0"?>\n<!-- logo -->\n'
        '<svg width="48px" height="24"><rect width="4" height="4"/></svg>\n',
      ),
      (width: 48.0, height: 24.0),
    );
    for (final refused in [
      // Unfinished, as a streaming answer is.
      '<svg viewBox="0 0 10 10"><circle r="4"/>',
      // No finite size.
      '<svg width="100%" height="50"><circle r="4"/></svg>',
      '<svg><circle r="4"/></svg>',
      '<svg viewBox="0 0 0 10"><circle r="4"/></svg>',
      '<svg viewBox="0 0 ten 10"><circle r="4"/></svg>',
      // Something before the root.
      '<g/><svg viewBox="0 0 10 10"></svg>',
      // What the parser would do badly.
      '<svg viewBox="0 0 10 10"><image href="data:image/png;base64,AA"/></svg>',
      '<svg viewBox="0 0 10 10"><pattern id="p" width="9e9"/></svg>',
      '<svg viewBox="0 0 10 10"><style>.a{fill:red}</style></svg>',
      '<svg viewBox="0 0 10 10"><path d="M0 0H9" stroke-dasharray="0.001"/></svg>',
      '<svg viewBox="0 0 10 10"><path style="stroke-dasharray: 1"/></svg>',
      // CSS and character references could hide a refused property.
      '<svg viewBox="0 0 10 10"><path style="fill:red"/></svg>',
      '<svg viewBox="0 0 10 10"><path d="M0 0H9" '
          'stroke&#45;dasharray="0.001"/></svg>',
      '<!DOCTYPE svg><svg viewBox="0 0 10 10"></svg>',
      // Far taller than wide, or sized beyond a screen.
      '<svg viewBox="0 0 1 1e307"><circle r="4"/></svg>',
      '<svg viewBox="0 0 10 500"><circle r="4"/></svg>',
      '<svg width="9999999" height="10"><circle r="4"/></svg>',
    ]) {
      expect(svgBlockSize(refused), isNull, reason: refused);
    }
    expect(
      svgBlockSize('<svg viewBox="0 0 10 10">${'<g/>' * 1600}</svg>'),
      isNull,
    );
  });

  testWidgets('a ```svg block shows its drawing (#619)', (tester) async {
    await _pump(tester, '```svg\n$_circle\n```');
    expect(find.byKey(const ValueKey('svg-block-picture')), findsOneWidget);
    expect(find.text('SVG image'), findsOneWidget);
    final size = tester.getSize(
      find.byKey(const ValueKey('svg-block-picture')),
    );
    expect(size, const Size(120, 60));
    // A light theme draws it on the message itself.
    expect(find.byKey(const ValueKey('svg-block-plate')), findsNothing);
  });

  testWidgets('a dark theme puts the drawing on a light plate', (tester) async {
    await _pump(tester, '```svg\n$_circle\n```', brightness: Brightness.dark);
    expect(find.byKey(const ValueKey('svg-block-plate')), findsOneWidget);
  });

  testWidgets('a refused drawing stays code', (tester) async {
    const styled =
        '<svg viewBox="0 0 10 10"><style>.a{fill:red}</style>'
        '<rect class="a" width="5" height="5"/></svg>';
    await _pump(tester, '```svg\n$styled\n```');
    expect(find.byType(SvgPicture), findsNothing);
    expect(find.textContaining('fill:red', findRichText: true), findsWidgets);
  });

  testWidgets('full screen opens the drawing to zoom, Escape closes it', (
    tester,
  ) async {
    await _pump(tester, '```svg\n$_circle\n```');
    await tester.tap(find.byKey(const ValueKey('svg-fullscreen-open')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('svg-fullscreen')), findsOneWidget);
    expect(find.byType(InteractiveViewer), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('svg-fullscreen-exit')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('svg-fullscreen')), findsNothing);
  });
}
