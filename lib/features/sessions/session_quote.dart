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

  /// The selection the mouse toolbar was opened for.
  String? _shownFor;

  /// Advances on every close and press, so a toolbar queued at a release
  /// opens only if nothing happened since.
  int _showTurn = 0;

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
    // A selection that clears, or changes without the mouse (the keyboard,
    // a handle), takes the mouse toolbar away rather than leave it offering
    // the old text.
    if (text.trim().isEmpty || (_shownFor != null && _shownFor != text)) {
      _close();
    }
    widget.onSelectionChanged?.call(content);
  }

  void _close() {
    _showTurn++;
    _scroll?.removeListener(_close);
    _scroll = null;
    _shownFor = null;
    if (_menu.isShown) _menu.remove();
  }

  void _pointerDown(PointerDownEvent event) {
    _mouseSelecting =
        event.kind == PointerDeviceKind.mouse &&
        event.buttons == kPrimaryMouseButton;
    // A new press starts over: a right click opens the platform's menu (on
    // the Web the browser's, which would not close this one).
    _close();
  }

  /// A mouse selection opens the toolbar once the region has taken the
  /// release and reported what is selected.
  void _pointerUp(PointerUpEvent event) {
    if (!_mouseSelecting) return;
    _mouseSelecting = false;
    final turn = _showTurn;
    // A scroll before the toolbar opens takes it away too.
    final offset = Scrollable.maybeOf(context)?.position.pixels;
    scheduleMicrotask(() {
      if (!mounted) return;
      WidgetsBinding.instance
        ..addPostFrameCallback((_) {
          if (Scrollable.maybeOf(context)?.position.pixels != offset) return;
          _showForMouse(turn);
        })
        ..ensureVisualUpdate();
    });
  }

  void _showForMouse(int turn) {
    final region = _area.currentState;
    if (!mounted ||
        turn != _showTurn ||
        region == null ||
        _selectedText.trim().isEmpty) {
      return;
    }
    final state = region.selectableRegion;
    // Anchored above the selection itself, never at an older right click.
    final anchors = _selectionAnchors(state);
    if (anchors == null) return;
    final text = _selectedText;
    final speaking = QuoteSpeaking.of(context);
    _menu.show(
      context: context,
      contextMenuBuilder: (menuContext) => TapRegion(
        // A click on the toolbar is not a click away from the selection.
        groupId: SelectableRegion,
        onTapOutside: (_) => _close(),
        child: _toolbar(menuContext, state, text, speaking, anchors: anchors),
      ),
    );
    _shownFor = text;
    // The toolbar stays where the selection was; a scroll takes it away.
    _scroll?.removeListener(_close);
    _scroll = Scrollable.maybeOf(context)?.position?..addListener(_close);
  }

  /// Where a toolbar for [state]'s selection goes; null without a selected
  /// range (a collapsed one has no points to anchor to).
  static TextSelectionToolbarAnchors? _selectionAnchors(
    SelectableRegionState state,
  ) {
    if (!state.mounted || _copyItem(state) == null) return null;
    final box = state.context.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return null;
    return TextSelectionToolbarAnchors.fromSelection(
      renderBox: box,
      startGlyphHeight: state.startGlyphHeight,
      endGlyphHeight: state.endGlyphHeight,
      selectionEndpoints: state.selectionEndpoints,
    );
  }

  /// The platform's Copy, offered only for a selected range.
  static ContextMenuButtonItem? _copyItem(SelectableRegionState state) => state
      .contextMenuButtonItems
      .where((item) => item.type == ContextMenuButtonType.copy)
      .firstOrNull;

  Widget _toolbar(
    BuildContext context,
    SelectableRegionState state,
    String text,
    ValueChanged<String>? speaking, {
    TextSelectionToolbarAnchors? anchors,
  }) {
    final l10n = context.v2L10n;
    final quote = widget.onQuote;
    final copyItem = _copyItem(state);
    // Nothing selected (a right click beside a selection collapses it): no
    // toolbar, so nothing can copy an empty text over the clipboard.
    if (copyItem == null) {
      if (anchors == null) {
        // The platform's own toolbar: its right click's position is spent
        // here, so a later toolbar does not open there.
        try {
          state.contextMenuAnchors;
        } on Object {
          // No position and no selection to measure: nothing was kept.
        }
      }
      final turn = _showTurn;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        // The mouse toolbar, or the platform's, goes with the selection; a
        // newer one queued meanwhile stays.
        if (anchors != null) {
          if (mounted && turn == _showTurn) _close();
        } else if (state.mounted && _copyItem(state) == null) {
          state.hideToolbar();
        }
      });
      return const SizedBox.shrink();
    }
    void copy() {
      _close();
      copyItem.onPressed?.call();
    }

    void quoteWith(ValueChanged<String>? callback) {
      // The selection as it is now, which a keyboard may have changed.
      final picked = _selectedText.trim().isNotEmpty ? _selectedText : text;
      if (!mounted || callback == null || picked.trim().isEmpty) return;
      _close();
      state.hideToolbar();
      state.clearSelection();
      callback(picked);
    }

    final at = anchors ?? state.contextMenuAnchors;
    final quotes = quote != null && text.trim().isNotEmpty;
    return TextSelectionToolbar(
      key: const ValueKey('timeline-selection-toolbar'),
      anchorAbove: at.primaryAnchor,
      anchorBelow: at.secondaryAnchor ?? at.primaryAnchor,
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
      onPointerCancel: (_) => _mouseSelecting = false,
      child: Focus(
        // Escape closes the mouse toolbar first, and only then does what it
        // does elsewhere.
        canRequestFocus: false,
        skipTraversal: true,
        onKeyEvent: (_, event) {
          if (event is KeyDownEvent &&
              event.logicalKey == LogicalKeyboardKey.escape) {
            final shown = _menu.isShown;
            // Also a toolbar queued at a release never opens.
            _close();
            if (shown) return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: Listener(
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
        ),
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
    // As tall as the bar's buttons, so the line sits centered beside them.
    height: 44,
    child: VerticalDivider(width: 9, thickness: 1, indent: 10, endIndent: 10),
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
