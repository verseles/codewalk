import 'dart:math' as math;

import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../shared/l10n/l10n_context.dart';
import '../../shared/rendering/reading_place.dart';
import '../../shared/theme/app_surface_tokens.dart';

/// The sections the reader folded or opened, by file. A section is known by
/// its lines in the old file, which stay the same while the new one changes.
final class DiffFolds {
  final _files = <String, List<({int first, int last, bool open})>>{};

  static (int, int) _range(DiffSection section) => (
    section.oldStart,
    section.oldStart + math.max<int>(section.oldCount, 1) - 1,
  );

  /// Null for a section the reader left alone. One that joined several is
  /// open when any of them was.
  bool? _open(String path, DiffSection section) {
    final (first, last) = _range(section);
    bool? open;
    for (final known in _files[path] ?? const []) {
      if (known.first <= last && known.last >= first) {
        open = known.open || (open ?? false);
      }
    }
    return open;
  }

  void _keep(String path, Map<DiffSection, bool> sections) => _files[path] = [
    for (final MapEntry(key: section, value: open) in sections.entries)
      (first: _range(section).$1, last: _range(section).$2, open: open),
  ];
}

/// The unified diff of one file: a section per hunk that folds, its lines
/// numbered, signed and tinted. When [diff] changes for the same [path], the
/// first row on the screen stays where it is.
class FileDiffView extends StatefulWidget {
  const FileDiffView({
    super.key,
    required this.path,
    required this.diff,
    required this.folds,
  });

  final String path;
  final FileDiff diff;
  final DiffFolds folds;

  /// A longer section starts folded, unless it is the only one.
  static const longSection = 40;

  @override
  State<FileDiffView> createState() => _FileDiffViewState();
}

/// One row of the list. Its key names it by its lines in the old file, so it
/// is the same row after a refresh.
final class _Row {
  const _Row(this.key, {this.section, this.line, this.text});
  final String key;

  /// The section this row heads, or none.
  final DiffSection? section;
  final DiffLine? line;
  final String? text;
}

class _FileDiffViewState extends State<FileDiffView> {
  final _scroll = ScrollController();
  final _list = GlobalKey();

  /// The rows built now.
  final _built = <_DiffRowState>{};
  late var _open = _opened();
  late var _rows = _lay();
  late var _index = _indexed();

  Map<DiffSection, bool> _opened() {
    final sections = widget.diff.sections;
    return {
      for (final section in sections)
        section:
            widget.folds._open(widget.path, section) ??
            (sections.length == 1 ||
                section.lines.length <= FileDiffView.longSection),
    };
  }

  List<_Row> _lay() {
    final rows = <_Row>[];
    final keys = <String>{};
    String unique(String key) =>
        // A malformed diff can tell the same line twice.
        keys.add(key) ? key : '$key#${rows.length}';
    if (widget.diff.cut) rows.add(const _Row('cut'));
    for (final (i, note) in widget.diff.notes.indexed) {
      rows.add(_Row('note$i', text: note));
    }
    for (final section in widget.diff.sections) {
      rows.add(_Row(unique('s${section.oldStart}'), section: section));
      if (!_open[section]!) continue;
      var old = section.oldStart - (section.oldCount == 0 ? 0 : 1);
      var since = 0;
      for (final line in section.lines) {
        if (line.oldLine case final number?) {
          old = number;
          since = 0;
        }
        rows.add(_Row(unique('l$old.${since++}'), line: line));
      }
    }
    return rows;
  }

  Map<String, int> _indexed() => {
    for (final (i, row) in _rows.indexed) row.key: i,
  };

  @override
  void didUpdateWidget(FileDiffView old) {
    super.didUpdateWidget(old);
    if (identical(old.diff, widget.diff)) return;
    // What was open stays open, also where a rule would now fold it.
    widget.folds._keep(widget.path, _open);
    final before = _onScreen();
    _open = _opened();
    _rows = _lay();
    _index = _indexed();
    for (final (:row, :top, bottom: _) in before) {
      if (!_index.containsKey(row.key)) continue;
      _hold(row.key, top);
      break;
    }
  }

  void _toggle(DiffSection section) => setState(() {
    _open[section] = !_open[section]!;
    widget.folds._keep(widget.path, _open);
    _rows = _lay();
    _index = _indexed();
  });

  /// The rows laid out, in order, with their places in the list's window.
  List<({_Row row, double top, double bottom})> _laidOut() {
    final window = _list.currentContext?.findRenderObject();
    if (window is! RenderBox) return const [];
    final rows = <({_Row row, double top, double bottom})>[];
    for (final state in _built) {
      final box = state.context.findRenderObject();
      if (box is! RenderBox ||
          !box.attached ||
          lazyListPlace(box)?.layoutOffset == null) {
        continue;
      }
      final top = box.localToGlobal(Offset.zero, ancestor: window).dy;
      rows.add((
        row: state.widget.row,
        top: top,
        bottom: top + box.size.height,
      ));
    }
    return rows..sort((a, b) => a.top.compareTo(b.top));
  }

  List<({_Row row, double top, double bottom})> _onScreen() =>
      _laidOut().where((row) => row.bottom > 0).toList();

  /// How many frames a far row may take to be reached.
  static const _maxPasses = 8;

  /// Scrolls the row named [key] back to [top] once the new rows are laid out.
  void _hold(String key, double top, [int pass = 0]) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final target = _index[key];
      final rows = mounted && _scroll.hasClients
          ? _laidOut()
          : const <({_Row row, double top, double bottom})>[];
      if (target == null || rows.isEmpty) return;
      final there = rows.where((row) => row.row.key == key).firstOrNull;
      double place;
      if (there != null) {
        place = there.top;
      } else {
        // Not built: aimed at by the average height of the rows that are.
        final first = _index[rows.first.row.key]!;
        final average = (rows.last.bottom - rows.first.top) / rows.length;
        place = rows.first.top + (target - first) * average;
      }
      final position = _scroll.position;
      final pixels = (position.pixels + place - top).clamp(
        position.minScrollExtent,
        position.maxScrollExtent,
      );
      if ((pixels - position.pixels).abs() < 0.5 && there != null) return;
      position.jumpTo(pixels);
      if (pass < _maxPasses) _hold(key, top, pass + 1);
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    var last = 0;
    for (final section in widget.diff.sections) {
      last = math.max(last, section.oldStart + section.oldCount);
      last = math.max(last, section.newStart + section.newCount);
    }
    final digits = '$last'.length;
    return SelectionArea(
      child: Scrollbar(
        controller: _scroll,
        child: ListView.builder(
          key: _list,
          controller: _scroll,
          primary: false,
          padding: const EdgeInsets.only(bottom: 24),
          itemCount: _rows.length,
          findChildIndexCallback: (key) =>
              key is ValueKey<String> ? _index[key.value] : null,
          itemBuilder: (context, i) => _DiffRow(
            key: ValueKey(_rows[i].key),
            row: _rows[i],
            digits: digits,
            open: _open[_rows[i].section] ?? false,
            onToggle: _toggle,
            view: this,
          ),
        ),
      ),
    );
  }
}

class _DiffRow extends StatefulWidget {
  const _DiffRow({
    super.key,
    required this.row,
    required this.digits,
    required this.open,
    required this.onToggle,
    required this.view,
  });
  final _Row row;

  /// How wide the line numbers are.
  final int digits;
  final bool open;
  final ValueChanged<DiffSection> onToggle;
  final _FileDiffViewState view;

  @override
  State<_DiffRow> createState() => _DiffRowState();
}

class _DiffRowState extends State<_DiffRow> {
  late final _selection = _LineSelection(this);

  @override
  void initState() {
    super.initState();
    widget.view._built.add(this);
  }

  @override
  void dispose() {
    widget.view._built.remove(this);
    _selection.dispose();
    super.dispose();
  }

  int get _place => widget.view._index[widget.row.key] ?? -1;

  /// How many line ends the selection holds from this line to the next one it
  /// has text of; an empty line has none, and counts by its place.
  int get _endsSelected {
    final place = _place;
    final after = widget.view._built.where((row) => row._place > place).toList()
      ..sort((a, b) => a._place.compareTo(b._place));
    var ends = 1;
    for (final row in after) {
      if (row._selection.value.hasSelection) return ends;
      if (row.widget.row.line?.text.isEmpty ?? false) ends++;
    }
    return 0;
  }

  @override
  Widget build(BuildContext context) {
    final row = widget.row;
    if (row.section case final section?) return _heading(context, section);
    if (row.line case final line?) return _line(context, line);
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: row.text == null
          ? Text(
              context.v2L10n.filesTruncated,
              style: theme.textTheme.bodySmall,
            )
          : Text(
              diffText(row.text!),
              textDirection: TextDirection.ltr,
              textAlign: startAlign(context),
              style: theme.textTheme.bodySmall?.copyWith(
                fontFamily: 'monospace',
              ),
            ),
    );
  }

  Widget _heading(BuildContext context, DiffSection section) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    // Where nothing is left, the lines are the old ones.
    final (start, count) = section.newCount == 0
        ? (section.oldStart, section.oldCount)
        : (section.newStart, section.newCount);
    final range = count > 1 ? '$start–${start + count - 1}' : '$start';
    return SelectionContainer.disabled(
      child: Semantics(
        button: true,
        expanded: widget.open,
        child: Material(
          color: scheme.surfaceContainerHighest,
          child: InkWell(
            key: ValueKey('changes-section-${section.oldStart}'),
            onTap: () => widget.onToggle(section),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(
                  children: [
                    Icon(
                      widget.open ? Symbols.expand_less : Symbols.expand_more,
                      size: 20,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            context.v2L10n.changesSection(isolated(range)),
                            style: theme.textTheme.labelMedium,
                          ),
                          if (section.heading.isNotEmpty)
                            Text(
                              diffText(section.heading),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              textDirection: TextDirection.ltr,
                              textAlign: startAlign(context),
                              style: theme.textTheme.bodySmall?.copyWith(
                                fontFamily: 'monospace',
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text.rich(
                      changeCounts(context, section.added, section.removed),
                      textDirection: TextDirection.ltr,
                      style: theme.textTheme.labelMedium,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _line(BuildContext context, DiffLine line) {
    final l = context.v2L10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final style = theme.textTheme.bodySmall!.copyWith(
      fontFamily: 'monospace',
      color: scheme.onSurface,
    );
    final number = line.newLine ?? line.oldLine;
    final (sign, tint, label) = switch (line.kind) {
      DiffLineKind.added => (
        '+',
        addedColor(context),
        l.changesLineAdded('$number'),
      ),
      DiffLineKind.removed => (
        '−',
        scheme.error,
        l.changesLineRemoved('$number'),
      ),
      DiffLineKind.context => (' ', null, '$number'),
      DiffLineKind.note => (' ', null, ''),
    };
    return Directionality(
      textDirection: TextDirection.ltr,
      child: MergeSemantics(
        child: ColoredBox(
          color: tint?.withValues(alpha: 0.16) ?? Colors.transparent,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SelectionContainer.disabled(
                  child: Text(
                    '${'${number ?? ''}'.padLeft(widget.digits)} $sign ',
                    semanticsLabel: label,
                    style: style.copyWith(color: scheme.onSurfaceVariant),
                  ),
                ),
                Expanded(
                  child: SelectionContainer(
                    delegate: _selection,
                    child: Text(
                      diffText(line.text),
                      style: line.kind == DiffLineKind.note
                          ? style.copyWith(
                              color: scheme.onSurfaceVariant,
                              fontStyle: FontStyle.italic,
                            )
                          : style,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A line's selected text, with its end where the selection goes on: lines
/// copied together stay apart.
final class _LineSelection extends StaticSelectionContainerDelegate {
  _LineSelection(this._row);
  final _DiffRowState _row;

  @override
  SelectedContent? getSelectedContent() {
    final content = super.getSelectedContent();
    return content == null
        ? null
        : SelectedContent(
            plainText: content.plainText + '\n' * _row._endsSelected,
          );
  }
}

/// [text] in the diff's font: a tab goes to the next of the columns, 4 apart,
/// and a control that reorders what follows is written out, since it can make
/// a line read as other code than what runs.
String diffText(String text) {
  final shown = text.contains(_reorders)
      ? text.replaceAllMapped(
          _reorders,
          (match) =>
              '<U+${match[0]!.codeUnitAt(0).toRadixString(16).toUpperCase()}>',
        )
      : text;
  if (!shown.contains('\t')) return shown;
  final out = StringBuffer();
  for (final part in shown.split('\t').indexed) {
    if (part.$1 > 0) out.write(' ' * (4 - out.length % 4));
    out.write(part.$2);
  }
  return out.toString();
}

final _reorders = RegExp('[\u202A-\u202E\u2066-\u2069]');

/// [text] kept in its own order inside a sentence of either direction.
String isolated(String text) => '\u2068$text\u2069';

/// Where left-to-right text starts from in the page around it.
TextAlign startAlign(BuildContext context) =>
    Directionality.of(context) == TextDirection.rtl
    ? TextAlign.right
    : TextAlign.left;

Color addedColor(BuildContext context) =>
    Theme.of(context).extension<AppSurfaceTokens>()?.statusOnline ??
    const Color(0xFF1E8E3E);

/// `+12 −3`; nothing for no lines at all.
TextSpan changeCounts(BuildContext context, int additions, int deletions) =>
    TextSpan(
      children: [
        if (additions > 0)
          TextSpan(
            text: '+$additions',
            style: TextStyle(color: addedColor(context)),
          ),
        if (additions > 0 && deletions > 0) const TextSpan(text: ' '),
        if (deletions > 0)
          TextSpan(
            text: '−$deletions',
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
      ],
    );
