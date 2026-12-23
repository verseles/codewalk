import 'dart:math' as math;

enum DiffLineKind {
  context,
  added,
  removed,

  /// A remark on the line above, such as a missing final newline.
  note,
}

final class DiffLine {
  const DiffLine(this.kind, this.text, {this.oldLine, this.newLine});
  final DiffLineKind kind;

  /// The line without its sign and line ending.
  final String text;
  final int? oldLine;
  final int? newLine;
}

/// One hunk.
final class DiffSection {
  DiffSection({
    required this.oldStart,
    required this.oldCount,
    required this.newStart,
    required this.newCount,
    required this.heading,
    required List<DiffLine> lines,
  }) : lines = List.unmodifiable(lines),
       added = lines.where((line) => line.kind == DiffLineKind.added).length,
       removed = lines
           .where((line) => line.kind == DiffLineKind.removed)
           .length;

  final int oldStart;
  final int oldCount;
  final int newStart;
  final int newCount;

  /// What the hunk is in, such as a function; may be empty.
  final String heading;
  final List<DiffLine> lines;
  final int added;
  final int removed;
}

/// A file's unified diff, read to be shown: a malformed one gives what could
/// be read and never throws.
final class FileDiff {
  const FileDiff._({
    required this.sections,
    required this.notes,
    required this.binary,
    required this.submodule,
    required this.cut,
  });

  /// Reads at most [maxLines] lines, each of at most [maxLineLength] UTF-16
  /// units.
  factory FileDiff.parse(
    String patch, {
    int maxLines = 5000,
    int maxLineLength = 2000,
  }) => _Parser(patch, maxLines, maxLineLength).read();

  final List<DiffSection> sections;

  /// Git's own words on what is no line: a mode change or a submodule.
  final List<String> notes;
  final bool binary;
  final bool submodule;

  /// Whether lines, or parts of them, were left out.
  final bool cut;

  /// The line to show first in the file as it is now; null without one.
  int? get firstChangedLine {
    for (final section in sections) {
      var next = section.newStart;
      for (final line in section.lines) {
        switch (line.kind) {
          case DiffLineKind.added || DiffLineKind.removed:
            return math.max(1, line.newLine ?? next);
          case DiffLineKind.context:
            next = line.newLine! + 1;
          case DiffLineKind.note:
            break;
        }
      }
    }
    return null;
  }
}

final class _Parser {
  _Parser(this._patch, this._maxLines, this._maxLineLength);

  static final _hunk = RegExp(
    r'^@@ -(\d{1,9})(?:,(\d{1,9}))? \+(\d{1,9})(?:,(\d{1,9}))? @@ ?(.*)$',
  );
  static final _submoduleMode = RegExp(
    r'^(?:(?:new file|deleted file|old|new) mode |index \S+ )160000$',
  );

  final String _patch;
  final int _maxLines;
  final int _maxLineLength;

  final _sections = <DiffSection>[];
  final _notes = <String>[];
  bool _binary = false;
  bool _submodule = false;
  bool _cut = false;
  int _kept = 0;

  // The hunk being read, whose counts say how many lines it still has: a
  // removed `-- x` looks like a file header, so signs alone do not tell.
  RegExpMatch? _header;
  var _lines = <DiffLine>[];

  /// Which of [_lines] ended in a carriage return.
  final _returns = <int>{};
  int _oldLeft = 0;
  int _newLeft = 0;
  int _old = 0;
  int _new = 0;

  FileDiff read() {
    var start = 0;
    while (start < _patch.length) {
      if (_kept >= _maxLines) {
        _cut = true;
        break;
      }
      final end = _patch.indexOf('\n', start);
      final stop = end < 0 ? _patch.length : end;
      _line(_patch.substring(start, stop));
      start = stop + 1;
    }
    _close();
    return FileDiff._(
      sections: List.unmodifiable(_sections),
      notes: List.unmodifiable(_notes),
      binary: _binary,
      submodule: _submodule,
      cut: _cut,
    );
  }

  void _line(String line) {
    if (_header != null) {
      if (line.startsWith(r'\')) {
        _add(DiffLineKind.note, line.substring(1).trim());
        return;
      }
      if ((_oldLeft > 0 || _newLeft > 0) && _body(line)) return;
      _close();
    }
    _outside(line);
  }

  /// Takes a line of the hunk; false for one no hunk can contain, so a wrong
  /// count does not swallow the next header.
  bool _body(String line) {
    final returned = line.endsWith('\r');
    final value = returned ? line.substring(0, line.length - 1) : line;
    final text = value.isEmpty ? '' : value.substring(1);
    switch (value.isEmpty ? ' ' : value[0]) {
      case ' ':
        _oldLeft--;
        _newLeft--;
        _add(DiffLineKind.context, text, oldLine: _old++, newLine: _new++);
      case '+':
        _newLeft--;
        _add(DiffLineKind.added, text, newLine: _new++);
      case '-':
        _oldLeft--;
        _add(DiffLineKind.removed, text, oldLine: _old++);
      default:
        return false;
    }
    if (returned) _returns.add(_lines.length - 1);
    return true;
  }

  void _outside(String raw) {
    final line = raw.trimRight();
    if (_hunk.firstMatch(line) case final header?) {
      int number(int group, int fallback) =>
          int.parse(header[group] ?? '$fallback');
      _header = header;
      _old = number(1, 0);
      _oldLeft = number(2, 1);
      _new = number(3, 0);
      _newLeft = number(4, 1);
      return;
    }
    if (line == 'GIT binary patch' ||
        (line.startsWith('Binary files ') && line.endsWith(' differ'))) {
      _binary = true;
      return;
    }
    if (_submoduleMode.hasMatch(line)) _submodule = true;
    if (line.startsWith('Submodule ')) {
      _submodule = true;
    } else if (_submodule &&
        (line.startsWith('  > ') || line.startsWith('  < '))) {
      // The commits of a submodule, under its name.
    } else if (!line.startsWith('old mode ') && !line.startsWith('new mode ')) {
      return;
    }
    _notes.add(_short(line));
    _kept++;
  }

  void _add(DiffLineKind kind, String text, {int? oldLine, int? newLine}) {
    _lines.add(
      DiffLine(kind, _short(text), oldLine: oldLine, newLine: newLine),
    );
    _kept++;
  }

  /// [text] within the length limit, never cut inside a surrogate pair.
  String _short(String text) {
    if (text.length <= _maxLineLength) return text;
    _cut = true;
    final last = text.codeUnitAt(_maxLineLength - 1);
    return text.substring(
      0,
      last >= 0xD800 && last < 0xDC00 ? _maxLineLength - 1 : _maxLineLength,
    );
  }

  void _close() {
    final header = _header;
    if (header == null) return;
    _showEndings();
    _sections.add(
      DiffSection(
        oldStart: int.parse(header[1]!),
        oldCount: int.parse(header[2] ?? '1'),
        newStart: int.parse(header[3]!),
        newCount: int.parse(header[4] ?? '1'),
        heading: _short(header[5]!),
        lines: _lines,
      ),
    );
    _header = null;
    _lines = [];
    _returns.clear();
  }

  /// Where a hunk mixes line endings, the carriage returns are written out: a
  /// change of nothing else would read as the same text removed and added.
  void _showEndings() {
    if (_returns.isEmpty) return;
    // A last line without its newline tells nothing about endings.
    final mixed = _lines.indexed.any((entry) {
      final (i, line) = entry;
      return line.kind != DiffLineKind.note &&
          !_returns.contains(i) &&
          (i + 1 == _lines.length || _lines[i + 1].kind != DiffLineKind.note);
    });
    if (!mixed) return;
    for (final i in _returns) {
      final line = _lines[i];
      _lines[i] = DiffLine(
        line.kind,
        '${line.text}\u240D',
        oldLine: line.oldLine,
        newLine: line.newLine,
      );
    }
  }
}
