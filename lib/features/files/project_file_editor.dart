import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:highlight/highlight.dart' show Node, highlight;

import '../../shared/l10n/l10n_context.dart';
import '../../shared/rendering/message_render_budget.dart';
import '../../shared/rendering/render_highlight_theme.dart';
import '../../shared/theme/opencode_theme_presets.dart';

/// Syntax-highlighting [TextEditingController] backed by the existing
/// `highlight` package (#290). Falls back to plain monospace above
/// [MessageRenderBudget.codeHighlightMaxChars] or while an IME composition
/// range is active.
class ProjectFileHighlightController extends TextEditingController {
  ProjectFileHighlightController({super.text, this.language});

  String? language;

  String? _cachedText;
  String? _cachedLanguage;
  List<Node>? _cachedNodes;

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final baseStyle = style ?? const TextStyle(fontFamily: 'monospace');
    final lang = language;
    final composingActive =
        withComposing &&
        value.composing.isValid &&
        !value.composing.isCollapsed;
    if (lang == null ||
        text.isEmpty ||
        composingActive ||
        text.runes.length > MessageRenderBudget.codeHighlightMaxChars) {
      return super.buildTextSpan(
        context: context,
        style: baseStyle,
        withComposing: withComposing,
      );
    }

    final List<Node>? nodes;
    if (_cachedText == text && _cachedLanguage == lang) {
      nodes = _cachedNodes;
    } else {
      List<Node>? parsed;
      try {
        parsed = highlight.parse(text, language: lang).nodes;
      } on Object {
        parsed = null;
      }
      _cachedText = text;
      _cachedLanguage = lang;
      _cachedNodes = parsed;
      nodes = parsed;
    }
    if (nodes == null || nodes.isEmpty) {
      return TextSpan(style: baseStyle, text: text);
    }

    final theme = Theme.of(context);
    final tokens =
        theme.extension<OpenCodeThemeTokens>() ??
        classicThemeTokensFrom(theme.colorScheme);
    final highlightTheme = buildV2HighlightTheme(
      tokens: tokens,
      brightness: theme.brightness,
      baseStyle: baseStyle,
    );
    return TextSpan(
      style: baseStyle,
      children: _buildSpans(nodes, highlightTheme),
    );
  }

  static List<TextSpan> _buildSpans(
    List<Node> nodes,
    Map<String, TextStyle> theme,
  ) {
    final spans = <TextSpan>[];
    for (final node in nodes) {
      if (node.value != null) {
        spans.add(
          TextSpan(
            text: node.value,
            style: node.className == null ? null : theme[node.className!],
          ),
        );
      } else if (node.children != null) {
        spans.add(
          TextSpan(
            style: node.className == null ? null : theme[node.className!],
            children: _buildSpans(node.children!, theme),
          ),
        );
      }
    }
    return spans;
  }
}

/// Focused monospace code editor with line numbers, syntax highlighting,
/// Undo/Redo, gutter line selection for Add-to-chat, and platform-appropriate
/// clipboard menus (v1 §§51–52, re-implemented fresh in v2 for #290).
class ProjectFileEditor extends StatefulWidget {
  const ProjectFileEditor({
    super.key,
    required this.path,
    required this.text,
    required this.language,
    required this.writable,
    required this.undoController,
    required this.onChanged,
    this.initialLine,
    this.initialColumn,
    this.onFocusLost,
    this.onSelectionChanged,
  });

  final String path;
  final String text;
  final String? language;
  final bool writable;
  final UndoHistoryController undoController;
  final ValueChanged<String> onChanged;
  final int? initialLine;
  final int? initialColumn;
  final VoidCallback? onFocusLost;

  /// Called with the selected code snippet (from gutter line range or editor
  /// text selection), or null when nothing is selected.
  final ValueChanged<String?>? onSelectionChanged;

  @override
  State<ProjectFileEditor> createState() => ProjectFileEditorState();
}

class ProjectFileEditorState extends State<ProjectFileEditor> {
  late final ProjectFileHighlightController _controller =
      ProjectFileHighlightController(
        text: widget.text,
        language: widget.language,
      );
  final _focusNode = FocusNode();
  final _verticalScroll = ScrollController();
  final _horizontalScroll = ScrollController();

  OverlayEntry? _desktopMenu;
  Offset? _desktopMenuPosition;
  final Object _menuTapGroup = Object();

  int? _gutterStartLine;
  int? _gutterEndLine;
  int? _lastJumpedLine;

  /// The space above the first line, and a line's height at the text size
  /// in use, as last laid out.
  static const _topPadding = 8.0;
  double _lineHeight = 19;
  bool _suppressChange = false;
  late String _lastText = widget.text;

  bool get isDesktopMenuOpen => _desktopMenu != null;

  void dismissDesktopMenu() {
    _desktopMenu?.remove();
    _desktopMenu = null;
    _desktopMenuPosition = null;
  }

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onControllerChanged);
    _focusNode.addListener(_onFocusChanged);
    _verticalScroll.addListener(_onScrolled);
    _horizontalScroll.addListener(_onScrolled);
    _scheduleInitialLineJump();
  }

  @override
  void didUpdateWidget(ProjectFileEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.path != widget.path ||
        oldWidget.writable != widget.writable) {
      dismissDesktopMenu();
    }
    if (oldWidget.path != widget.path) {
      _gutterStartLine = null;
      _gutterEndLine = null;
      _lastJumpedLine = null;
    }
    _controller.language = widget.language;
    if (_controller.text != widget.text) {
      _suppressChange = true;
      final clampedOffset = _controller.selection.isValid
          ? math.min(_controller.selection.extentOffset, widget.text.length)
          : widget.text.length;
      _controller.value = TextEditingValue(
        text: widget.text,
        selection: TextSelection.collapsed(offset: clampedOffset),
      );
      _lastText = widget.text;
      _suppressChange = false;
    }
    if (widget.initialLine == null) {
      _lastJumpedLine = null;
    } else if (widget.initialLine != _lastJumpedLine) {
      _scheduleInitialLineJump();
    }
  }

  void _scheduleInitialLineJump() {
    final targetLine = widget.initialLine;
    if (targetLine == null || targetLine < 1) return;
    _lastJumpedLine = targetLine;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final lines = _controller.text.split('\n');
      final clampedLine = targetLine
          .clamp(1, math.max(1, lines.length))
          .toInt();
      var offset = 0;
      for (var i = 0; i < clampedLine - 1 && i < lines.length; i++) {
        offset += lines[i].length + 1;
      }
      final col = widget.initialColumn;
      if (col != null && col > 1 && clampedLine - 1 < lines.length) {
        offset += (col - 1).clamp(0, lines[clampedLine - 1].length).toInt();
      }
      offset = offset.clamp(0, _controller.text.length).toInt();
      _suppressChange = true;
      _controller.selection = TextSelection.collapsed(offset: offset);
      _suppressChange = false;
      if (_verticalScroll.hasClients) {
        // The line in the middle of the view, by the height it is drawn at
        // (#637): a fixed one drifts away with each line of a long file.
        final position = _verticalScroll.position;
        final top = _topPadding + (clampedLine - 1) * _lineHeight;
        final desired = top - (position.viewportDimension - _lineHeight) / 2;
        _verticalScroll.jumpTo(desired.clamp(0.0, position.maxScrollExtent));
      }
    });
  }

  void _onControllerChanged() {
    if (_suppressChange) return;
    if (_controller.text != _lastText) {
      _lastText = _controller.text;
      dismissDesktopMenu();
    }
    _emitSelectionSnippet();
  }

  void _onFocusChanged() {
    if (!_focusNode.hasFocus) {
      dismissDesktopMenu();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_focusNode.hasFocus) {
          widget.onFocusLost?.call();
        }
      });
    }
  }

  void _onScrolled() {
    if (_desktopMenu != null) dismissDesktopMenu();
  }

  void _emitSelectionSnippet() {
    final cb = widget.onSelectionChanged;
    if (cb == null) return;
    final snippet = _selectedSnippet();
    cb(snippet);
  }

  String? _selectedSnippet() {
    final lines = _controller.text.split('\n');
    if (_gutterStartLine != null) {
      final start = math.min(
        _gutterStartLine!,
        _gutterEndLine ?? _gutterStartLine!,
      );
      final end = math.max(
        _gutterStartLine!,
        _gutterEndLine ?? _gutterStartLine!,
      );
      final clampedStart = start.clamp(1, lines.length);
      final clampedEnd = end.clamp(clampedStart, lines.length);
      final body = lines.sublist(clampedStart - 1, clampedEnd).join('\n');
      final header = clampedStart == clampedEnd
          ? '${widget.path}:$clampedStart'
          : '${widget.path}:$clampedStart-$clampedEnd';
      return '$header\n```${widget.language ?? ''}\n$body\n```';
    }
    final sel = _controller.selection;
    if (!sel.isValid || sel.isCollapsed) return null;
    final startOffset = sel.start.clamp(0, _controller.text.length);
    final endOffset = sel.end.clamp(startOffset, _controller.text.length);
    if (startOffset == endOffset) return null;
    final startLine =
        '\n'.allMatches(_controller.text.substring(0, startOffset)).length + 1;
    final endLine =
        '\n'.allMatches(_controller.text.substring(0, endOffset)).length + 1;
    final clampedStart = startLine.clamp(1, lines.length);
    final clampedEnd = endLine.clamp(clampedStart, lines.length);
    final body = lines.sublist(clampedStart - 1, clampedEnd).join('\n');
    final header = clampedStart == clampedEnd
        ? '${widget.path}:$clampedStart'
        : '${widget.path}:$clampedStart-$clampedEnd';
    return '$header\n```${widget.language ?? ''}\n$body\n```';
  }

  void _toggleGutterLine(int lineNumber) {
    dismissDesktopMenu();
    setState(() {
      final shift = HardwareKeyboard.instance.isShiftPressed;
      if (shift && _gutterStartLine != null) {
        _gutterEndLine = lineNumber;
      } else if (_gutterStartLine == lineNumber &&
          (_gutterEndLine == null || _gutterEndLine == lineNumber)) {
        _gutterStartLine = null;
        _gutterEndLine = null;
      } else {
        _gutterStartLine = lineNumber;
        _gutterEndLine = lineNumber;
      }
    });
    _emitSelectionSnippet();
  }

  static bool get _isDesktopSurface {
    if (kIsWeb) return true;
    return switch (defaultTargetPlatform) {
      TargetPlatform.linux ||
      TargetPlatform.macOS ||
      TargetPlatform.windows => true,
      _ => false,
    };
  }

  void _openDesktopContextMenu(Offset globalPosition) {
    dismissDesktopMenu();
    if (!mounted) return;
    _desktopMenuPosition = globalPosition;
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null) return;
    final entry = OverlayEntry(builder: _buildDesktopMenuOverlay);
    _desktopMenu = entry;
    overlay.insert(entry);
  }

  Widget _buildDesktopMenuOverlay(BuildContext overlayContext) {
    final pos = _desktopMenuPosition ?? Offset.zero;
    final media = MediaQuery.sizeOf(overlayContext);
    final theme = Theme.of(context);
    final l = context.v2L10n;
    final hasSelection =
        _controller.selection.isValid && !_controller.selection.isCollapsed;
    final canCopy = hasSelection;
    final canCut = hasSelection && widget.writable;
    final canPaste = widget.writable;
    final canSelectAll = _controller.text.isNotEmpty;

    const menuWidth = 180.0;
    const menuHeight = 196.0;
    final left = pos.dx
        .clamp(8.0, math.max(8.0, media.width - menuWidth - 8))
        .toDouble();
    final top = pos.dy
        .clamp(8.0, math.max(8.0, media.height - menuHeight - 8))
        .toDouble();

    return Stack(
      children: [
        Positioned(
          left: left,
          top: top,
          child: TapRegion(
            groupId: _menuTapGroup,
            onTapOutside: (_) => dismissDesktopMenu(),
            child: Material(
              key: const ValueKey('files-desktop-context-menu'),
              elevation: 6,
              borderRadius: BorderRadius.circular(10),
              color: theme.colorScheme.surfaceContainerHigh,
              clipBehavior: Clip.antiAlias,
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  minWidth: menuWidth,
                  maxWidth: 220,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _DesktopMenuItem(
                      key: const ValueKey('files-menu-copy'),
                      label: l.filesMenuCopy,
                      enabled: canCopy,
                      onTap: _copySelection,
                    ),
                    _DesktopMenuItem(
                      key: const ValueKey('files-menu-cut'),
                      label: l.filesMenuCut,
                      enabled: canCut,
                      onTap: _cutSelection,
                    ),
                    _DesktopMenuItem(
                      key: const ValueKey('files-menu-paste'),
                      label: l.filesMenuPaste,
                      enabled: canPaste,
                      onTap: _pasteClipboard,
                    ),
                    _DesktopMenuItem(
                      key: const ValueKey('files-menu-select-all'),
                      label: l.filesMenuSelectAll,
                      enabled: canSelectAll,
                      onTap: _selectAllKeepMenu,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _copySelection() async {
    final sel = _controller.selection;
    if (!sel.isValid || sel.isCollapsed) return;
    final selected = sel.textInside(_controller.text);
    dismissDesktopMenu();
    await Clipboard.setData(ClipboardData(text: selected));
  }

  Future<void> _cutSelection() async {
    if (!widget.writable) return;
    final sel = _controller.selection;
    if (!sel.isValid || sel.isCollapsed) return;
    final selected = sel.textInside(_controller.text);
    final before = sel.textBefore(_controller.text);
    final after = sel.textAfter(_controller.text);
    dismissDesktopMenu();
    await Clipboard.setData(ClipboardData(text: selected));
    if (!mounted) return;
    final next = '$before$after';
    _controller.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: before.length),
    );
    widget.onChanged(next);
  }

  Future<void> _pasteClipboard() async {
    if (!widget.writable) return;
    dismissDesktopMenu();
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final pasted = data?.text;
    if (!mounted || pasted == null || pasted.isEmpty) return;
    final normalized = pasted.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    final sel = _controller.selection;
    final start = sel.isValid && sel.start >= 0
        ? sel.start
        : _controller.text.length;
    final end = sel.isValid && sel.end >= start ? sel.end : start;
    final before = _controller.text.substring(0, start);
    final after = _controller.text.substring(end);
    final next = '$before$normalized$after';
    _controller.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(
        offset: before.length + normalized.length,
      ),
    );
    widget.onChanged(next);
  }

  void _selectAllKeepMenu() {
    _focusNode.requestFocus();
    _suppressChange = true;
    _controller.selection = TextSelection(
      baseOffset: 0,
      extentOffset: _controller.text.length,
    );
    _suppressChange = false;
    _emitSelectionSnippet();
    // Refresh menu action states while keeping the menu open and editor focused.
    _desktopMenu?.markNeedsBuild();
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.escape &&
        _desktopMenu != null) {
      dismissDesktopMenu();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  void dispose() {
    dismissDesktopMenu();
    _controller.removeListener(_onControllerChanged);
    _focusNode.removeListener(_onFocusChanged);
    _verticalScroll.removeListener(_onScrolled);
    _horizontalScroll.removeListener(_onScrolled);
    _controller.dispose();
    _focusNode.dispose();
    _verticalScroll.dispose();
    _horizontalScroll.dispose();
    super.dispose();
  }

  /// The 1-based line of [value]'s cursor, or null without a cursor.
  static int? _cursorLine(TextEditingValue value) {
    final selection = value.selection;
    if (!selection.isValid || selection.extentOffset < 0) return null;
    final at = selection.extentOffset.clamp(0, value.text.length);
    return '\n'.allMatches(value.text.substring(0, at)).length + 1;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = (theme.textTheme.bodySmall ?? const TextStyle(fontSize: 13))
        .copyWith(
          fontFamily: 'monospace',
          height: 1.45,
          backgroundColor: Colors.transparent,
        );
    final gutterStyle = style.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final lineCount = math.max(1, '\n'.allMatches(_controller.text).length + 1);
    final digits = lineCount.toString().length;
    final gutterWidth = math.max(36.0, digits * 9.5 + 16.0);
    final selectedStart = _gutterStartLine == null
        ? null
        : math.min(_gutterStartLine!, _gutterEndLine ?? _gutterStartLine!);
    final selectedEnd = _gutterStartLine == null
        ? null
        : math.max(_gutterStartLine!, _gutterEndLine ?? _gutterStartLine!);

    return Directionality(
      textDirection: TextDirection.ltr,
      child: Focus(
        onKeyEvent: _handleKeyEvent,
        child: TapRegion(
          groupId: _menuTapGroup,
          child: Listener(
            onPointerDown: (event) {
              if (_isDesktopSurface &&
                  event.kind == PointerDeviceKind.mouse &&
                  (event.buttons & kSecondaryMouseButton) != 0) {
                _focusNode.requestFocus();
                _openDesktopContextMenu(event.position);
              } else if (_desktopMenu != null) {
                dismissDesktopMenu();
              }
            },
            child: LayoutBuilder(
              builder: (context, constraints) {
                final editorMinWidth = math.max(
                  200.0,
                  constraints.maxWidth - gutterWidth - 24,
                );
                final lines = _controller.text.split('\n');
                var longestChars = 0;
                for (final line in lines) {
                  if (line.length > longestChars) longestChars = line.length;
                }
                final scaler = MediaQuery.textScalerOf(context);
                // The field's own advance at the text size in use, so a long
                // line never wraps and the cursor's band stays on its row,
                // also with large text (#630).
                final advancePainter = TextPainter(
                  text: TextSpan(text: '0', style: style),
                  textDirection: TextDirection.ltr,
                  textScaler: scaler,
                )..layout();
                final charAdvance = advancePainter.width;
                advancePainter.dispose();
                final contentWidth = math.max(
                  editorMinWidth,
                  longestChars * charAdvance + 48.0,
                );
                final linePainter = TextPainter(
                  text: TextSpan(text: '0', style: gutterStyle),
                  textDirection: TextDirection.ltr,
                  textScaler: scaler,
                )..layout();
                final lineHeight = math.max(12.0, linePainter.height);
                _lineHeight = lineHeight;
                final viewportHeight = constraints.maxHeight.isFinite
                    ? constraints.maxHeight
                    : 800.0;
                return Scrollbar(
                  controller: _verticalScroll,
                  child: SingleChildScrollView(
                    key: const ValueKey('files-text'),
                    controller: _verticalScroll,
                    padding: const EdgeInsets.symmetric(vertical: _topPadding),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          width: gutterWidth,
                          padding: const EdgeInsets.only(right: 8, left: 4),
                          decoration: BoxDecoration(
                            border: Border(
                              right: BorderSide(
                                color: theme.colorScheme.outlineVariant,
                              ),
                            ),
                          ),
                          child: AnimatedBuilder(
                            // The cursor's line number stands out (#630).
                            animation: Listenable.merge([
                              _verticalScroll,
                              _controller,
                            ]),
                            builder: (context, _) {
                              final current = _cursorLine(_controller.value);
                              final offset = _verticalScroll.hasClients
                                  ? _verticalScroll.offset
                                  : 0.0;
                              final firstLine =
                                  ((offset / lineHeight).floor() - 8).clamp(
                                    1,
                                    lineCount,
                                  );
                              final lastLine =
                                  (((offset + viewportHeight) / lineHeight)
                                              .ceil() +
                                          8)
                                      .clamp(firstLine, lineCount);
                              bool inRange(int line) =>
                                  selectedStart != null &&
                                  selectedEnd != null &&
                                  line >= selectedStart &&
                                  line <= selectedEnd;
                              return Column(
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  if (firstLine > 1)
                                    SizedBox(
                                      height: (firstLine - 1) * lineHeight,
                                    ),
                                  for (
                                    var line = firstLine;
                                    line <= lastLine;
                                    line++
                                  )
                                    SizedBox(
                                      height: lineHeight,
                                      child: InkWell(
                                        key: ValueKey(
                                          'files-gutter-line-$line',
                                        ),
                                        onTap: () => _toggleGutterLine(line),
                                        child: Container(
                                          width: double.infinity,
                                          color: inRange(line)
                                              ? theme
                                                    .colorScheme
                                                    .primaryContainer
                                              : null,
                                          alignment: Alignment.centerRight,
                                          child: Text(
                                            '$line',
                                            style: line == current
                                                ? gutterStyle.copyWith(
                                                    color: inRange(line)
                                                        ? theme
                                                              .colorScheme
                                                              .onPrimaryContainer
                                                        : theme
                                                              .colorScheme
                                                              .onSurface,
                                                    fontWeight: FontWeight.w600,
                                                  )
                                                : inRange(line)
                                                ? gutterStyle.copyWith(
                                                    color: theme
                                                        .colorScheme
                                                        .onPrimaryContainer,
                                                  )
                                                : gutterStyle,
                                          ),
                                        ),
                                      ),
                                    ),
                                  if (lastLine < lineCount)
                                    SizedBox(
                                      height:
                                          (lineCount - lastLine) * lineHeight,
                                    ),
                                ],
                              );
                            },
                          ),
                        ),
                        Expanded(
                          child: SingleChildScrollView(
                            controller: _horizontalScroll,
                            scrollDirection: Axis.horizontal,
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            child: SizedBox(
                              width: contentWidth,
                              child: Stack(
                                children: [
                                  TextField(
                                    key: const ValueKey('files-editor-field'),
                                    groupId: _menuTapGroup,
                                    controller: _controller,
                                    focusNode: _focusNode,
                                    undoController: widget.undoController,
                                    readOnly: !widget.writable,
                                    maxLines: null,
                                    keyboardType: TextInputType.multiline,
                                    autocorrect: false,
                                    enableSuggestions: false,
                                    smartDashesType: SmartDashesType.disabled,
                                    smartQuotesType: SmartQuotesType.disabled,
                                    textCapitalization: TextCapitalization.none,
                                    spellCheckConfiguration:
                                        const SpellCheckConfiguration.disabled(),
                                    style: style,
                                    decoration: const InputDecoration(
                                      isCollapsed: true,
                                      border: InputBorder.none,
                                      contentPadding: EdgeInsets.zero,
                                    ),
                                    onChanged: (value) {
                                      if (!widget.writable) return;
                                      setState(() {});
                                      widget.onChanged(value);
                                    },
                                    contextMenuBuilder: (ctx, editableState) {
                                      if (_isDesktopSurface) {
                                        return const SizedBox.shrink();
                                      }
                                      final items = editableState
                                          .contextMenuButtonItems
                                          .where((item) {
                                            if (!widget.writable &&
                                                (item.type ==
                                                        ContextMenuButtonType
                                                            .cut ||
                                                    item.type ==
                                                        ContextMenuButtonType
                                                            .paste)) {
                                              return false;
                                            }
                                            return true;
                                          })
                                          .toList();
                                      return AdaptiveTextSelectionToolbar.buttonItems(
                                        anchors:
                                            editableState.contextMenuAnchors,
                                        buttonItems: items,
                                      );
                                    },
                                  ),
                                  // A faint band on the cursor's line, across the whole
                                  // width (#630): above the field, whose themed fill
                                  // would hide it, and never in the way of a tap.
                                  ValueListenableBuilder<TextEditingValue>(
                                    valueListenable: _controller,
                                    builder: (context, value, _) {
                                      final line = _cursorLine(value);
                                      if (line == null) {
                                        return const SizedBox.shrink();
                                      }
                                      return Positioned(
                                        top: (line - 1) * lineHeight,
                                        left: 0,
                                        right: 0,
                                        height: lineHeight,
                                        child: IgnorePointer(
                                          child: ColoredBox(
                                            key: const ValueKey(
                                              'files-current-line',
                                            ),
                                            color: theme.colorScheme.onSurface
                                                .withValues(alpha: 0.06),
                                          ),
                                        ),
                                      );
                                    },
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _DesktopMenuItem extends StatelessWidget {
  const _DesktopMenuItem({
    super.key,
    required this.label,
    required this.enabled,
    required this.onTap,
  });

  final String label;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      canRequestFocus: false,
      onTap: enabled ? onTap : null,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Text(
          label,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: enabled
                ? theme.colorScheme.onSurface
                : theme.colorScheme.onSurface.withValues(alpha: 0.38),
          ),
        ),
      ),
    );
  }
}
