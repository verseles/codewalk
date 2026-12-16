import 'package:codewalk/shared/rendering/markdown_content.dart';
import 'package:codewalk/shared/rendering/markdown_table_blocks.dart';
import 'package:codewalk/shared/rendering/markdown_table_width.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> _pump(WidgetTester tester, String source, double width) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: width,
              child: MarkdownContent(source: source),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

final _long = List.filled(30, 'word').join(' ');

void main() {
  test('equal widths compare equal, so the body does not parse again', () {
    expect(
      const WrappingColumnWidth(available: 300),
      const WrappingColumnWidth(available: 300),
    );
    expect(
      const WrappingColumnWidth(available: 300),
      isNot(const WrappingColumnWidth(available: 320)),
    );
  });

  testWidgets('a table of long text wraps inside the message (#633)', (
    tester,
  ) async {
    await _pump(tester, '| A | B |\n| --- | --- |\n| $_long | $_long |\n', 640);
    final table = tester.getSize(find.byType(Table));
    expect(table.width, lessThanOrEqualTo(640));
    // Nothing to scroll: the whole table is in view.
    final scroll = tester.widget<SingleChildScrollView>(
      find
          .ancestor(
            of: find.byType(Table),
            matching: find.byType(SingleChildScrollView),
          )
          .first,
    );
    expect(scroll.scrollDirection, Axis.horizontal);
    final position = tester
        .state<ScrollableState>(
          find
              .ancestor(
                of: find.byType(Table),
                matching: find.byType(Scrollable),
              )
              .first,
        )
        .position;
    expect(position.maxScrollExtent, 0);
  });

  testWidgets('a short table keeps its columns to their content', (
    tester,
  ) async {
    await _pump(tester, '| A | B |\n| --- | --- |\n| 1 | 2 |\n', 330);
    expect(tester.getSize(find.byType(Table)).width, lessThan(150));
  });

  testWidgets('a table with many columns still scrolls sideways (#633)', (
    tester,
  ) async {
    final head = List.generate(8, (i) => 'Column $i').join(' | ');
    final rule = List.filled(8, '---').join(' | ');
    final row = List.filled(8, _long).join(' | ');
    await _pump(tester, '| $head |\n| $rule |\n| $row |\n', 640);
    final position = tester
        .state<ScrollableState>(
          find
              .ancestor(
                of: find.byType(Table),
                matching: find.byType(Scrollable),
              )
              .first,
        )
        .position;
    expect(position.maxScrollExtent, greaterThan(0));
    // Each column wraps at its floor instead of growing to one long line.
    expect(tester.getSize(find.byType(Table)).width, lessThan(8 * 200));
  });

  testWidgets('short delimiters and quoted tables wrap too (#633)', (
    tester,
  ) async {
    for (final source in [
      '| A | B |\n| - | - |\n| $_long | $_long |\n',
      // Spaces after the last pipe of the delimiter row.
      '| A | B |\n| --- | --- |   \n| $_long | $_long |\n',
      '> | A | B |\n> | --- | --- |\n> | $_long | $_long |\n',
    ]) {
      await _pump(tester, source, 640);
      expect(
        tester.getSize(find.byType(Table)).width,
        lessThanOrEqualTo(640),
        reason: source.substring(0, 20),
      );
    }
  });

  group('on a narrow message (#637)', () {
    final blocks = find.byType(TableBlocks);
    final wide =
        '| Item | Status | Note |\n| --- | --- | --- |\n'
        '| Login | **ok** | $_long |\n| Logout |  | a \\| b |\n';

    testWidgets('a table that does not fit reads as one block per row', (
      tester,
    ) async {
      await _pump(tester, wide, 330);
      expect(find.byType(Table), findsNothing);
      expect(blocks, findsOneWidget);
      expect(tester.getSize(blocks).width, 330);
      Finder text(String value) => find.text(value, findRichText: true);
      expect(text('Item: Login'), findsOneWidget);
      expect(text('Status: ok'), findsOneWidget);
      expect(text('Note: $_long'), findsOneWidget);
      expect(text('Item: Logout'), findsOneWidget);
      // An empty cell adds no line; an escaped pipe stays one character.
      expect(
        find.textContaining('Status:', findRichText: true),
        findsOneWidget,
      );
      expect(text('Note: a | b'), findsOneWidget);
      // The same table on a wide message is a table.
      await _pump(tester, wide, 700);
      expect(blocks, findsNothing);
      expect(find.byType(Table), findsOneWidget);
    });

    testWidgets('a table without header text, or that fits, stays a table', (
      tester,
    ) async {
      for (final source in [
        '|  |  |\n| --- | --- |\n| $_long | $_long |\n',
        '| A | B |\n| --- | --- |\n| 1 | 2 |\n',
        '| A | B |\n| --- | --- |\n| $_long | [y][1] |\n\n[1]: http://a.b\n',
        '| A | B |\n| --- | --- |\n| $_long | [doc] |\n\n[doc]: http://a.b\n',
      ]) {
        await _pump(tester, source, 330);
        expect(blocks, findsNothing, reason: source);
        expect(find.byType(Table), findsOneWidget, reason: source);
      }
    });

    testWidgets('two tables in one answer, and the limit at 600 dp', (
      tester,
    ) async {
      await _pump(tester, '$wide\n$wide', 330);
      expect(tester.takeException(), isNull);
      expect(blocks, findsNWidgets(2));
      for (final (width, narrow) in [(599.0, true), (600.0, false)]) {
        await _pump(tester, wide, width);
        expect(blocks, narrow ? findsOneWidget : findsNothing);
      }
    });

    testWidgets('a value under no name stays the text it is', (tester) async {
      await _pump(
        tester,
        '|  | B |\n| --- | --- |\n| > 90% | $_long |\n| - | $_long |\n',
        330,
      );
      expect(find.textContaining('> 90%', findRichText: true), findsOneWidget);
      expect(find.text('\u200b-', findRichText: true), findsOneWidget);
    });

    testWidgets('fenced code that looks like a table stays code', (
      tester,
    ) async {
      await _pump(
        tester,
        '```\n|-----|\n| box |\n```\n\nAfter the box.\n',
        330,
      );
      expect(find.byType(Table), findsNothing);
      expect(find.text('After the box.', findRichText: true), findsOneWidget);
    });

    testWidgets('larger text turns a table into blocks and keeps the code '
        'after it tappable', (tester) async {
      final copied = <String>[];
      final opened = <String>[];
      Future<void> pump(double scale) async {
        await tester.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: MediaQueryData(textScaler: TextScaler.linear(scale)),
              child: Scaffold(
                body: SizedBox(
                  width: 330,
                  child: MarkdownContent(
                    source:
                        '| A | B |\n| - | - |\n'
                        '| [`one`](http://a.b) | two words here |\n\n'
                        'Run `later` now.\n',
                    onLink: (_, href, _) => opened.add(href),
                    onCopyInlineCode: copied.add,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      await pump(1);
      expect(blocks, findsNothing);
      await pump(2);
      expect(blocks, findsOneWidget);
      await tester.tapOnText(find.textRange.ofSubstring('later'));
      expect(copied, ['later']);
      await tester.tapOnText(find.textRange.ofSubstring('one'));
      expect(opened, ['http://a.b']);
    });

    testWidgets('links and code in a block work as in the answer', (
      tester,
    ) async {
      final opened = <String>[];
      final copied = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 330,
              child: MarkdownContent(
                source:
                    '| Link | Code | Text |\n| - | - | - |\n'
                    '| [site](http://a.b) | `run` | $_long |\n',
                onLink: (_, href, _) => opened.add(href),
                onCopyInlineCode: copied.add,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tapOnText(find.textRange.ofSubstring('site'));
      await tester.tapOnText(find.textRange.ofSubstring('run'));
      expect(opened, ['http://a.b']);
      expect(copied, ['run']);
    });
  });
}
