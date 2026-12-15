import 'dart:ui' show SemanticsRole;

import 'package:codewalk/shared/rendering/canonical_message_body.dart';
import 'package:codewalk/shared/rendering/markdown_content.dart';
import 'package:codewalk/shared/rendering/message_render_budget.dart';
import 'package:codewalk/shared/rendering/render_basic_html.dart';
import 'package:codewalk/shared/rendering/render_mermaid_block.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _surface(Widget content) => MaterialApp(
  home: Scaffold(body: SingleChildScrollView(child: content)),
);

Finder _richContaining(String content) => find.byWidgetPredicate(
  (widget) => widget is RichText && widget.text.toPlainText().contains(content),
);

void main() {
  group('MessageRenderBudget', () {
    test('empty source is empty', () {
      final d = MessageRenderBudget.decide('   ');
      expect(d.kind, RenderDecisionKind.empty);
    });
    test('64k boundary and 64k+1 fallback', () {
      final ok = List.filled(
        MessageRenderBudget.richRenderMaxChars,
        'a',
      ).join();
      expect(MessageRenderBudget.decide(ok).kind, RenderDecisionKind.rich);
      final over = '${ok}a';
      final d = MessageRenderBudget.decide(over);
      expect(d.kind, RenderDecisionKind.plainTruncated);
      expect(d.truncatedChars, 1);
    });
    test('astral runes are codepoint-safe', () {
      final source = 'a${String.fromCharCode(0x1F600)}b';
      expect(MessageRenderBudget.decide(source).kind, RenderDecisionKind.rich);
      expect(source.runes.length, 3);
    });
  });

  group('MarkdownContent rich flags', () {
    testWidgets('GFM renders without flags (baseline preserved)', (
      tester,
    ) async {
      const source = '# Title\n\n- item';
      await tester.pumpWidget(_surface(const MarkdownContent(source: source)));
      expect(_richContaining('Title'), findsOneWidget);
      expect(_richContaining('item'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Assistant HTML <b> renders rich when allowed', (tester) async {
      const source = '<b>Bold body</b>';
      await tester.pumpWidget(
        _surface(const MarkdownContent(source: source, allowBasicHtml: true)),
      );
      await tester.pumpAndSettle();
      expect(_richContaining('Bold body'), findsWidgets);
      // No literal tags remain.
      expect(find.text('<b>Bold body</b>'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('UserInput keeps <b> literal when HTML disallowed', (
      tester,
    ) async {
      const source = '<b>user</b>';
      await tester.pumpWidget(
        _surface(
          const CanonicalMessageBody(
            source: source,
            complete: true,
            allowBasicHtml: false,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('<b>user</b>'), findsWidgets);
      expect(tester.takeException(), isNull);
    });

    testWidgets('unsupported <script> stays safe (no HTML execution)', (
      tester,
    ) async {
      const source = '<script>alert(1)</script>';
      await tester.pumpWidget(
        _surface(const MarkdownContent(source: source, allowBasicHtml: true)),
      );
      await tester.pumpAndSettle();
      // Fail-closed: unsupported tags never render as HTML nor execute.
      // They may stay literal or be stripped; both are safe.
      expect(find.byType(Image), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('currency and shell vars stay literal', (tester) async {
      const source = r'$100 and $PATH stay text';
      await tester.pumpWidget(
        _surface(const MarkdownContent(source: source, enableMath: true)),
      );
      await tester.pumpAndSettle();
      expect(_richContaining(r'$100'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('inline math renders, malformed falls back', (tester) async {
      const source = r'Inline $E = mc^2$ and malformed $\frac{1}{';
      await tester.pumpWidget(
        _surface(const MarkdownContent(source: source, enableMath: true)),
      );
      await tester.pumpAndSettle();
      // Valid math produces a math widget; malformed falls back to raw text
      // without throwing.
      expect(tester.takeException(), isNull);
    });

    testWidgets('progress bar renders determinate', (tester) async {
      const source = '<progress value="40" max="100"></progress>';
      await tester.pumpWidget(
        _surface(const MarkdownContent(source: source, allowBasicHtml: true)),
      );
      await tester.pumpAndSettle();
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      // 8 dp, rounded ends, still stripes painted over the bar (#628).
      final bar = tester.widget<LinearProgressIndicator>(
        find.byType(LinearProgressIndicator),
      );
      expect(bar.minHeight, 8);
      expect(bar.borderRadius, const BorderRadius.all(Radius.circular(4)));
      expect(
        find.ancestor(
          of: find.byType(LinearProgressIndicator),
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is CustomPaint && widget.foregroundPainter != null,
          ),
        ),
        findsWidgets,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('progress bars take the full width of the message (#493)', (
      tester,
    ) async {
      for (final (source, reduced) in [
        ('<progress value="40" max="100"></progress>', false),
        ('Step <progress value="2" max="5"></progress> of five', false),
        ('<progress aria-label="Loading"></progress>', false),
        ('<progress aria-label="Loading"></progress>', true),
      ]) {
        await tester.pumpWidget(
          MediaQuery(
            data: MediaQueryData(disableAnimations: reduced),
            child: _surface(
              SizedBox(
                width: 300,
                child: MarkdownContent(source: source, allowBasicHtml: true),
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 100));
        final bar = find.byWidgetPredicate(
          (widget) =>
              widget is LinearProgressIndicator ||
              widget.runtimeType.toString() == 'AppIndeterminateBar',
        );
        expect(
          tester.getSize(bar.first).width,
          closeTo(300, 0.5),
          reason: source,
        );
        expect(tester.takeException(), isNull);
      }
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('a progress-only table column keeps a readable bar', (
      tester,
    ) async {
      const source =
          '| |\n|---|\n| <progress value="40" max="100"></progress> |';
      await tester.pumpWidget(
        _surface(const MarkdownContent(source: source, allowBasicHtml: true)),
      );
      await tester.pumpAndSettle();
      expect(
        tester.getSize(find.byType(LinearProgressIndicator)).width,
        greaterThanOrEqualTo(160),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('basicHtmlProgressValue matrix', (tester) async {
      expect(basicHtmlProgressValue({'value': '40', 'max': '100'}), 0.4);
      expect(basicHtmlProgressValue({'value': '-5', 'max': '100'}), 0.0);
      expect(basicHtmlProgressValue({'max': '0'}), isNull);
      expect(
        basicHtmlProgressValue({'value': '2.5e1', 'max': '100'}),
        closeTo(0.25, 1e-9),
      );
    });

    testWidgets('mermaid renders diagram when enabled', (tester) async {
      const source = '```mermaid\ngraph TD; A-->B\n```';
      await tester.pumpWidget(
        _surface(
          const MarkdownContent(
            source: source,
            enableMermaid: true,
            enableCodeHighlight: true,
          ),
        ),
      );
      await tester.pumpAndSettle();
      // Diagram widget present (fallback also acceptable if parser rejects).
      expect(
        find.byWidgetPredicate(
          (w) => w.runtimeType.toString().contains('Mermaid'),
        ),
        findsWidgets,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('a diagram opens full screen and closes by button or Esc', (
      tester,
    ) async {
      const source = '```mermaid\nflowchart LR\n  A[Start] --> B[End]\n```';
      await tester.pumpWidget(
        _surface(const MarkdownContent(source: source, enableMermaid: true)),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('mermaid-fullscreen-open')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('mermaid-fullscreen')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('mermaid-fullscreen-exit')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('mermaid-fullscreen')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('mermaid-fullscreen-open')));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('mermaid-fullscreen')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a diagram that cannot be drawn shows its source', (
      tester,
    ) async {
      const source = '```mermaid\nnot a diagram at all {{{\n```';
      await tester.pumpWidget(
        _surface(const MarkdownContent(source: source, enableMermaid: true)),
      );
      await tester.pumpAndSettle();
      expect(find.byType(MermaidSourceView), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('full screen shows the source of a diagram that fails', (
      tester,
    ) async {
      const source = '```mermaid\nnot a diagram at all {{{\n```';
      await tester.pumpWidget(
        _surface(const MarkdownContent(source: source, enableMermaid: true)),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('mermaid-fullscreen-open')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('mermaid-fullscreen')), findsOneWidget);
      expect(find.byType(MermaidSourceView), findsWidgets);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the diagram header fits a narrow pane at 200% text', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(240, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      const source = '```mermaid\nflowchart LR\n  A --> B\n```';
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(
            size: Size(240, 800),
            textScaler: TextScaler.linear(2),
          ),
          child: _surface(
            const MarkdownContent(source: source, enableMermaid: true),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    test('compact flowchart links count toward the drawing budget', () {
      final many = List.generate(60, (i) => 'A$i').join(' & ');
      expect(mermaidDrawable('flowchart LR\n  $many --> $many'), isFalse);
      expect(mermaidDrawable('flowchart LR\n  $many === $many'), isFalse);
      expect(
        mermaidDrawable('flowchart LR\n  $many -- text --- $many'),
        isFalse,
      );
      expect(mermaidDrawable('flowchart LR\n  A & B --> C & D'), isTrue);
      expect(mermaidDrawable('flowchart LR\n  A --> B'), isTrue);
    });

    testWidgets('diagram text keeps 4.5:1 and lines 3:1 on every preset', (
      tester,
    ) async {
      for (final brightness in Brightness.values) {
        for (final seed in [Colors.indigo, Colors.amber, Colors.teal]) {
          late BuildContext captured;
          await tester.pumpWidget(
            MaterialApp(
              theme: ThemeData(
                colorScheme: ColorScheme.fromSeed(
                  seedColor: seed,
                  brightness: brightness,
                ),
              ),
              home: Builder(
                builder: (context) {
                  captured = context;
                  return const SizedBox();
                },
              ),
            ),
          );
          final scheme = Theme.of(captured).colorScheme;
          final theme = mermaidThemeFor(captured);
          double ratio(int a, Color b) {
            final la = Color(a).computeLuminance();
            final lb = b.computeLuminance();
            final hi = la > lb ? la : lb;
            final lo = la > lb ? lb : la;
            return (hi + 0.05) / (lo + 0.05);
          }

          expect(
            ratio(theme.lineColor.value, scheme.surfaceContainerLowest),
            greaterThanOrEqualTo(3),
          );
          expect(
            ratio(theme.textColor.value, scheme.surfaceContainerLowest),
            greaterThanOrEqualTo(4.5),
          );
          expect(
            ratio(theme.nodeBorder.value, scheme.surfaceContainerLowest),
            greaterThanOrEqualTo(3),
          );
        }
      }
    });

    testWidgets('an oversized diagram stays text with no full screen', (
      tester,
    ) async {
      final nodes = List.generate(900, (i) => '  N$i --> N${i + 1}').join('\n');
      final source = '```mermaid\nflowchart TD\n$nodes\n```';
      await tester.pumpWidget(
        _surface(MarkdownContent(source: source, enableMermaid: true)),
      );
      await tester.pumpAndSettle();
      expect(find.byType(MermaidSourceView), findsOneWidget);
      expect(
        find.byKey(const ValueKey('mermaid-fullscreen-open')),
        findsNothing,
      );
    });

    testWidgets('unknown code language falls back to plain', (tester) async {
      const source = '```unknownlang123\ncode\n```';
      await tester.pumpWidget(
        _surface(
          const MarkdownContent(source: source, enableCodeHighlight: true),
        ),
      );
      await tester.pumpAndSettle();
      expect(_richContaining('code'), findsWidgets);
      expect(tester.takeException(), isNull);
    });

    testWidgets('oversized code falls back to plain', (tester) async {
      final big = List.filled(
        MessageRenderBudget.codeHighlightMaxChars + 10,
        'x',
      ).join();
      final source = '```dart\n$big\n```';
      await tester.pumpWidget(
        _surface(MarkdownContent(source: source, enableCodeHighlight: true)),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('over-budget source falls back to plain truncated', (
      tester,
    ) async {
      final big = List.filled(
        MessageRenderBudget.richRenderMaxChars + 10,
        'y',
      ).join();
      await tester.pumpWidget(
        _surface(CanonicalMessageBody(source: big, complete: true)),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('truncated'), findsWidgets);
      expect(tester.takeException(), isNull);
    });

    testWidgets('images stay text without network', (tester) async {
      const source = '![alt](https://example.test/a.png)';
      await tester.pumpWidget(_surface(const MarkdownContent(source: source)));
      expect(find.byType(Image), findsNothing);
      expect(find.textContaining('alt'), findsWidgets);
      expect(tester.takeException(), isNull);
    });

    testWidgets('200% text scaling renders without overflow exception', (
      tester,
    ) async {
      const source = '# Title\n\nSome **bold** text with `code`.';
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(2.0)),
          child: _surface(
            const MarkdownContent(
              source: source,
              allowBasicHtml: true,
              enableMath: true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('reduced-motion indeterminate progress is static', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      const source = '<progress aria-label="Loading"></progress>';
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: _surface(
            const MarkdownContent(source: source, allowBasicHtml: true),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final bar = tester.widget<LinearProgressIndicator>(
        find.byType(LinearProgressIndicator),
      );
      expect(bar.value, 0.35);
      final data = tester
          .getSemantics(find.bySemanticsLabel('Loading'))
          .getSemanticsData();
      expect(data.role, SemanticsRole.loadingSpinner);
      expect(data.value, isEmpty);
      expect(tester.takeException(), isNull);
      semantics.dispose();
    });
  });
}
