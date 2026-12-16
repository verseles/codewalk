import 'dart:convert';
import 'dart:math' as math;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:markdown/markdown.dart' as md;

import '../theme/app_shapes.dart';

/// The element a table becomes on a narrow message (#637).
const tableBlocksTag = 'cwTableBlocks';

/// Below this message width a table that does not fit turns into blocks.
const tableBlocksWidth = 600.0;

/// More rows than this stay a table: each block is a body of its own.
const _maxRows = 100;

/// What may be a reference link or a footnote, `[text]` alone included: it is
/// defined outside the table, where a block cannot see it. A task box is not
/// one.
final _reference = RegExp(r'\[(?![ xX]?\])[^\]\n]*\](?!\()');
final _code = RegExp(r'(`+)(?!`).*?[^`]\1(?!`)');

/// Reads a table whose columns do not fit [available] side by side as one
/// block per row, each value under the name its header gives it. A table
/// with no header text, one column or no rows stays a table, and so does
/// one that fits.
class TableBlocksSyntax extends md.TableSyntax {
  const TableBlocksSyntax({required this.available, required this.fontSize});

  final double available;
  final double fontSize;

  @override
  md.Node? parse(md.BlockParser parser) {
    final table = super.parse(parser);
    if (table is! md.Element) return table;
    final rows = [
      for (final part in table.children!.cast<md.Element>())
        for (final row in (part.children ?? const []).cast<md.Element>())
          [
            for (final cell in row.children!.cast<md.Element>())
              cell.children!.map((node) => node.textContent).join().trim(),
          ],
    ];
    final head = rows.first;
    if (rows.length < 2 ||
        rows.length > _maxRows + 1 ||
        head.length < 2 ||
        head.every((name) => name.isEmpty) ||
        _fits(rows) ||
        rows.any(
          (row) => row.any(
            (cell) => _reference.hasMatch(cell.replaceAll(_code, '')),
          ),
        )) {
      return table;
    }
    return md.Element.empty(tableBlocksTag)
      ..attributes['rows'] = jsonEncode(rows);
  }

  /// An estimate from the text's length: exact measures of every cell would
  /// cost too much while an answer streams.
  bool _fits(List<List<String>> rows) {
    var total = 0.0;
    for (var x = 0; x < rows.first.length; x++) {
      var widest = 0.0;
      for (final row in rows) {
        for (final line in row[x].split(_break)) {
          var ems = 0.0;
          for (final rune in line.replaceAll(_markup, '').runes) {
            ems += rune < 0x2e80 ? 0.55 : 1;
          }
          widest = math.max(widest, ems * fontSize);
        }
      }
      // The table's cell padding, 16 on each side.
      total += widest + 32;
      if (total > available) return false;
    }
    return true;
  }

  static final _break = RegExp(r'<br\s*/?>', caseSensitive: false);

  /// Marks and link targets that do not show.
  static final _markup = RegExp(r'[*`~]|\]\([^)]*\)|<[^>]*>');
}

/// Draws the blocks: the first value on a raised strip, then the others.
class TableBlocksBuilder extends MarkdownElementBuilder {
  TableBlocksBuilder({
    required this.border,
    required this.raised,
    required this.body,
  });

  final Color border;
  final Color raised;

  /// The message's own rendering for a cell's Markdown, so links, files,
  /// code and replies work as in the rest of the answer.
  final Widget Function(String source, {required bool strong}) body;

  @override
  bool isBlockElement() => true;

  /// [value] after the name of its column. A name with marks of its own is
  /// left as written instead of made bold.
  static String _field(String name, String value) {
    // Alone on its line, a value such as `> 90%` would start a quote or a
    // list, and an image would load by itself; the mark keeps it inline.
    if (name.isEmpty) return '\u200b$value';
    final label = name.endsWith(':') ? name : '$name:';
    return name.contains(RegExp(r'[*_`~\[<\\]'))
        ? '$label $value'
        : '**$label** $value';
  }

  @override
  Widget? visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) {
    final [head, ...rows] = [
      for (final row in jsonDecode(element.attributes['rows']!) as List)
        (row as List).cast<String>(),
    ];
    return TableBlocks(blocks: [for (final row in rows) _block(head, row)]);
  }

  Widget _block(List<String> head, List<String> row) {
    final fields = [
      for (var x = 1; x < row.length; x++)
        if (row[x].isNotEmpty) _field(head[x], row[x]),
    ];
    const padding = EdgeInsets.symmetric(horizontal: 12, vertical: 8);
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(borderRadius: AppShapes.borderSmall),
      foregroundDecoration: BoxDecoration(
        borderRadius: AppShapes.borderSmall,
        border: Border.all(color: border),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (row.first.isNotEmpty)
            ColoredBox(
              color: raised,
              child: Padding(
                padding: padding,
                child: body(_field(head.first, row.first), strong: true),
              ),
            ),
          if (fields.isNotEmpty)
            Padding(
              padding: padding,
              child: body(fields.join('\n\n'), strong: false),
            ),
        ],
      ),
    );
  }
}

/// One table's blocks, one under the other.
class TableBlocks extends StatelessWidget {
  const TableBlocks({super.key, required this.blocks});

  final List<Widget> blocks;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (final (index, block) in blocks.indexed) ...[
        if (index > 0) const SizedBox(height: 8),
        block,
      ],
    ],
  );
}
