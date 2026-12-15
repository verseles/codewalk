import 'dart:async';

import 'package:flutter/gestures.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';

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

/// Quotes a selection and starts dictating right after it (#621). The live
/// page provides it above its timeline only where its composer can dictate,
/// so a device without dictation never shows the action.
class QuoteSpeaking extends InheritedWidget {
  const QuoteSpeaking({super.key, required this.onQuote, required super.child});

  final ValueChanged<String>? onQuote;

  static ValueChanged<String>? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<QuoteSpeaking>()?.onQuote;

  @override
  bool updateShouldNotify(QuoteSpeaking oldWidget) =>
      oldWidget.onQuote != onQuote;
}

/// A native selection area whose toolbar is a row of icons (#621): Copy, then
/// Quote and Quote speaking where a live composer takes them. Touch opens it
/// as the platform does; a mouse opens it as soon as a selection is made.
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
  final _area = GlobalKey<SelectionAreaState>();

  /// The toolbar a mouse selection opens, apart from the platform's own: one
  /// context menu shows at a time, so each closes the other.
  final _menu = ContextMenuController();
  String _selectedText = '';
  bool _mouseSelecting = false;
  ScrollPosition? _scroll;

  @override
  void dispose() {
    _close();
    super.dispose();
  }

  void _selectionChanged(SelectedContent? content) {
    final text = content?.plainText ?? '';
    if (_selectedText != text && mounted) {
      setState(() => _selectedText = text);
    }
    if (text.trim().isEmpty) _close();
    widget.onSelectionChanged?.call(content);
  }

  void _close() {
    _scroll?.removeListener(_close);
    _scroll = null;
    if (_menu.isShown) _menu.remove();
  }

  void _pointerDown(PointerDownEvent event) {
    _mouseSelecting =
        event.kind == PointerDeviceKind.mouse &&
        event.buttons == kPrimaryMouseButton;
  }

  /// A mouse selection opens the toolbar once the region has taken the
  /// release and reported what is selected.
  void _pointerUp(PointerUpEvent event) {
    if (!_mouseSelecting) return;
    _mouseSelecting = false;
    scheduleMicrotask(() {
      if (!mounted) return;
      WidgetsBinding.instance
        ..addPostFrameCallback((_) => _showForMouse())
        ..ensureVisualUpdate();
    });
  }

  void _showForMouse() {
    final region = _area.currentState;
    if (!mounted || region == null || _selectedText.trim().isEmpty) return;
    final state = region.selectableRegion;
    final text = _selectedText;
    final speaking = QuoteSpeaking.of(context);
    _menu.show(
      context: context,
      contextMenuBuilder: (menuContext) => TapRegion(
        // A click on the toolbar is not a click away from the selection.
        groupId: SelectableRegion,
        child: _toolbar(menuContext, state, text, speaking),
      ),
    );
    // The toolbar stays where the selection was; a scroll takes it away.
    _scroll?.removeListener(_close);
    _scroll = Scrollable.maybeOf(context)?.position?..addListener(_close);
  }

  Widget _toolbar(
    BuildContext context,
    SelectableRegionState state,
    String text,
    ValueChanged<String>? speaking,
  ) {
    final l10n = context.v2L10n;
    final quote = widget.onQuote;
    final copyItem = state.contextMenuButtonItems
        .where((item) => item.type == ContextMenuButtonType.copy)
        .firstOrNull;
    void copy() {
      _close();
      if (copyItem?.onPressed case final onPressed?) {
        onPressed();
      } else {
        unawaited(Clipboard.setData(ClipboardData(text: text)));
        state.hideToolbar();
      }
    }

    void quoteWith(ValueChanged<String>? callback) {
      if (!mounted || callback == null || text.trim().isEmpty) return;
      _close();
      state.hideToolbar();
      state.clearSelection();
      callback(text);
    }

    final anchors = state.contextMenuAnchors;
    final quotes = quote != null && text.trim().isNotEmpty;
    return TextSelectionToolbar(
      key: const ValueKey('timeline-selection-toolbar'),
      anchorAbove: anchors.primaryAnchor,
      anchorBelow: anchors.secondaryAnchor ?? anchors.primaryAnchor,
      children: [
        _ToolbarIcon(
          key: const ValueKey('timeline-selection-copy'),
          tooltip: MaterialLocalizations.of(context).copyButtonLabel,
          icon: const Icon(Symbols.content_copy, size: 20),
          onPressed: copy,
        ),
        if (quotes) ...[
          const _ToolbarDivider(),
          _ToolbarIcon(
            key: const ValueKey('timeline-selection-quote'),
            tooltip: l10n.messageQuote,
            icon: const Icon(Symbols.format_quote, size: 20),
            onPressed: () => quoteWith(quote),
          ),
          if (speaking != null)
            _ToolbarIcon(
              key: const ValueKey('timeline-selection-quote-speaking'),
              tooltip: l10n.messageQuoteSpeak,
              icon: const _QuoteSpeakingIcon(),
              onPressed: () => quoteWith(speaking),
            ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final speaking = QuoteSpeaking.of(context);
    return Listener(
      onPointerDown: _pointerDown,
      onPointerUp: _pointerUp,
      child: SelectionArea(
        key: _area,
        focusNode: widget.focusNode,
        onSelectionChanged: _selectionChanged,
        // The platform's own toolbar (touch, a right click) takes the
        // place of a mouse's, which it closes.
        contextMenuBuilder: (context, state) =>
            _toolbar(context, state, _selectedText, speaking),
        child: widget.child,
      ),
    );
  }
}

class _ToolbarIcon extends StatelessWidget {
  const _ToolbarIcon({
    super.key,
    required this.tooltip,
    required this.icon,
    required this.onPressed,
  });

  final String tooltip;
  final Widget icon;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) =>
      IconButton(tooltip: tooltip, icon: icon, onPressed: onPressed);
}

/// Sets Copy apart from the two quotes, so they do not read as one action.
class _ToolbarDivider extends StatelessWidget {
  const _ToolbarDivider();

  @override
  Widget build(BuildContext context) => const SizedBox(
    height: 24,
    child: VerticalDivider(width: 9, thickness: 1),
  );
}

/// A mic with a small quote mark, so it does not read as the composer's mic.
class _QuoteSpeakingIcon extends StatelessWidget {
  const _QuoteSpeakingIcon();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox.square(
      dimension: 24,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          const Center(child: Icon(Symbols.mic, size: 20)),
          PositionedDirectional(
            end: -3,
            bottom: -2,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHigh,
                shape: BoxShape.circle,
              ),
              child: Icon(
                Symbols.format_quote,
                size: 12,
                fill: 1,
                color: scheme.primary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
