// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../shared/l10n/l10n_context.dart';

/// Formats the visible selection as a Markdown blockquote, preserving its
/// logical lines rather than any visual wrapping on screen.
String markdownQuote(String selected) {
  final normalized = selected
      .replaceAll('\r\n', '\n')
      .replaceAll('\r', '\n')
      .replaceFirst(RegExp(r'\n+$'), '');
  if (normalized.trim().isEmpty) return '';
  return normalized
      .split('\n')
      .map((line) => line.isEmpty ? '>' : '> $line')
      .join('\n');
}

/// Inserts [selected] at the draft caret and leaves the caret on the empty
/// comment line after the quote. The existing draft listener owns persistence.
bool insertQuoteIntoDraft(TextEditingController draft, String selected) {
  final quote = markdownQuote(selected);
  if (quote.isEmpty) return false;
  final value = draft.value;
  final text = value.text;
  final selection = value.selection;
  final start = selection.isValid && selection.start >= 0
      ? selection.start
      : text.length;
  final end = selection.isValid && selection.end >= start
      ? selection.end
      : start;
  final before = text.substring(0, start);
  final after = text.substring(end);
  final lead = before.isEmpty || before.endsWith('\n\n')
      ? ''
      : before.endsWith('\n')
      ? '\n'
      : '\n\n';
  final trail = after.isNotEmpty && !after.startsWith('\n') ? '\n' : '';
  final inserted = '$lead$quote\n\n$trail';
  final caret = before.length + lead.length + quote.length + 2;
  draft.value = value.copyWith(
    text: '$before$inserted$after',
    selection: TextSelection.collapsed(offset: caret),
    composing: TextRange.empty,
  );
  return true;
}

/// A native selection area with an optional Quote action for a live composer.
class TimelineSelectionArea extends StatefulWidget {
  const TimelineSelectionArea({
    super.key,
    required this.child,
    this.focusNode,
    this.onSelectionChanged,
    this.onQuote,
  });

  final Widget child;
  final FocusNode? focusNode;
  final ValueChanged<SelectedContent?>? onSelectionChanged;
  final ValueChanged<String>? onQuote;

  @override
  State<TimelineSelectionArea> createState() => _TimelineSelectionAreaState();
}

class _TimelineSelectionAreaState extends State<TimelineSelectionArea> {
  String _selectedText = '';

  void _selectionChanged(SelectedContent? content) {
    final text = content?.plainText ?? '';
    if (_selectedText != text && mounted) {
      setState(() => _selectedText = text);
    }
    widget.onSelectionChanged?.call(content);
  }

  @override
  Widget build(BuildContext context) {
    final onQuote = widget.onQuote;
    return SelectionArea(
      focusNode: widget.focusNode,
      onSelectionChanged: _selectionChanged,
      contextMenuBuilder: (context, state) {
        if (onQuote == null) {
          return AdaptiveTextSelectionToolbar.selectableRegion(
            selectableRegionState: state,
          );
        }
        final items = List<ContextMenuButtonItem>.of(
          state.contextMenuButtonItems,
        );
        if (_selectedText.trim().isNotEmpty) {
          final quote = ContextMenuButtonItem(
            label: context.v2L10n.messageQuote,
            onPressed: () {
              final callback = widget.onQuote;
              final text = _selectedText;
              if (!mounted || callback == null || text.trim().isEmpty) return;
              state.hideToolbar();
              state.clearSelection();
              callback(text);
            },
          );
          final copy = items.indexWhere(
            (item) => item.type == ContextMenuButtonType.copy,
          );
          items.insert(copy < 0 ? items.length : copy + 1, quote);
        }
        return AdaptiveTextSelectionToolbar.buttonItems(
          anchors: state.contextMenuAnchors,
          buttonItems: items,
        );
      },
      child: widget.child,
    );
  }
}
