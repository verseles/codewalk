import 'package:codewalk/shared/rendering/markdown_content.dart';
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
    await _pump(tester, '| A | B |\n| --- | --- |\n| $_long | $_long |\n', 330);
    final table = tester.getSize(find.byType(Table));
    expect(table.width, lessThanOrEqualTo(330));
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
    await _pump(tester, '| $head |\n| $rule |\n| $row |\n', 330);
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
      await _pump(tester, source, 330);
      expect(
        tester.getSize(find.byType(Table)).width,
        lessThanOrEqualTo(330),
        reason: source.substring(0, 20),
      );
    }
  });
}
