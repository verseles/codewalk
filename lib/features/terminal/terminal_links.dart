import 'package:xterm/xterm.dart';

final _link = RegExp(r'''https?://[^\s<>"'`\x00-\x1f│┃║|]+''');

/// The address that [match] found, without what belongs to the sentence around
/// it: closing punctuation, a bracket opened before it, or the mark that also
/// comes right before it, as in `*http://a.dev*`.
String _address(Match match) {
  final url = match[0]!;
  final before = match.start == 0 ? '' : match.input[match.start - 1];
  final after = match.end == match.input.length ? '' : match.input[match.end];
  // Between quotes nothing belongs to a sentence.
  if (after.isNotEmpty &&
      const {'"': '"', "'": "'", '`': '`', '<': '>'}[before] == after) {
    return url;
  }
  const pairs = {')': '(', ']': '[', '}': '{'};
  final open = <String, int>{};
  for (var i = 0; i < url.length; i++) {
    final char = url[i];
    open[char] = (open[char] ?? 0) + 1;
  }
  var end = url.length;
  while (end > 0) {
    final last = url[end - 1];
    final opening = pairs[last];
    final loose = opening != null
        ? (open[opening] ?? 0) < open[last]!
        : '.,;:!?'.contains(last) || ('*_~'.contains(last) && last == before);
    if (!loose) break;
    open[last] = open[last]! - 1;
    end--;
  }
  return url.substring(0, end);
}

/// The text of the line that [row] is part of, however many rows it was
/// wrapped in, with the cell of each of its characters.
(String, List<CellOffset>) _lineAt(Buffer buffer, int row) {
  final lines = buffer.lines;
  var first = row, last = row;
  while (first > 0 && lines[first].isWrapped) {
    first--;
  }
  while (last + 1 < lines.length && lines[last + 1].isWrapped) {
    last++;
  }
  final text = StringBuffer();
  final cells = <CellOffset>[];
  for (var y = first; y <= last; y++) {
    final line = lines[y];
    for (var x = 0; x < buffer.viewWidth && x < line.length; x++) {
      final code = line.getCodePoint(x);
      // The second half of a wide character.
      if (code == 0 && x > 0 && line.getWidth(x - 1) == 2) continue;
      final char = String.fromCharCode(code == 0 ? 0x20 : code);
      text.write(char);
      cells.addAll(List.filled(char.length, CellOffset(x, y)));
    }
  }
  return ('$text', cells);
}

/// The web address under [cell], or null.
String? terminalLinkAt(Buffer buffer, CellOffset cell) {
  if (cell.y < 0 || cell.y >= buffer.lines.length) return null;
  final (text, cells) = _lineAt(buffer, cell.y);
  for (final match in _link.allMatches(text)) {
    final url = _address(match);
    for (var i = match.start; i < match.start + url.length; i++) {
      if (cells[i] == cell) return url;
    }
  }
  return null;
}

/// Every web address in [buffer], the last one first.
List<String> terminalLinks(Buffer buffer) {
  final found = <String>{};
  for (var y = buffer.lines.length - 1; y >= 0; y--) {
    if (buffer.lines[y].isWrapped && y > 0) continue;
    final (text, _) = _lineAt(buffer, y);
    found.addAll(
      [for (final match in _link.allMatches(text)) _address(match)].reversed,
    );
  }
  return found.toList();
}
