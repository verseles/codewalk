import 'dart:async';

import 'package:flutter/foundation.dart' show precisionErrorTolerance;
import 'package:flutter/gestures.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:highlight/highlight.dart' show Node, highlight;
import 'package:markdown/markdown.dart' as md;
import 'package:material_symbols_icons/symbols.dart';

import '../l10n/generated/v2_localizations.dart';
import '../l10n/l10n_context.dart';
import '../theme/app_shapes.dart';
import '../theme/chat_appearance.dart';
import '../theme/conversation_fonts.dart';
import '../theme/opencode_theme_presets.dart';
import 'message_render_budget.dart';
import 'reading_place.dart';
import 'render_code_fullscreen.dart';
import 'render_highlight_theme.dart';
import 'render_mermaid_block.dart';
import 'render_svg_block.dart';
import 'svg_block_guard.dart';

/// Fenced code block builder with Mermaid routing and syntax highlighting.
///
/// V2 port without legacy imports. Routes `language == 'mermaid'` (or
/// mermaid-looking source) to [RenderMermaidBlock]; renders blocks <=
/// [MessageRenderBudget.codeHighlightMaxChars] with [HighlightedCode] and
/// larger blocks as plain monospace to protect frame times.
class RenderCodeBlockBuilder extends MarkdownElementBuilder {
  RenderCodeBlockBuilder({
    required this.themeTokens,
    required this.partId,
    required this.onCopyCode,
    this.onMermaidCode,
    this.enableMermaid = true,
    this.enableHighlight = true,
    this.enableSvg = false,
    this.codeFont = ConversationCodeFont.system,
  });

  final OpenCodeThemeTokens themeTokens;
  final String partId;
  int _blockIndex = 0;
  final ValueChanged<String> onCopyCode;
  final Widget Function(String code)? onMermaidCode;
  final bool enableMermaid;
  final bool enableHighlight;

  /// Draws a ```svg block the guard accepts as its picture (#619).
  final bool enableSvg;

  /// The font the code is drawn in (#714).
  final ConversationCodeFont codeFont;

  @override
  bool isBlockElement() => true;

  @override
  Widget? visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) {
    final code = element.textContent;
    if (code.trim().isEmpty) return null;
    final language = _markdownCodeLanguage(element);
    final blockIndex = _blockIndex++;
    // Only explicit `mermaid` language routes to diagrams. The previous
    // untagged heuristic hijacked ordinary prose-as-code (timeline, journey).
    final isMermaid = language == 'mermaid';
    if (isMermaid && enableMermaid) {
      if (onMermaidCode != null) return onMermaidCode!(code);
      return RenderMermaidBlock(
        key: ValueKey<String>('mermaid_${partId}_$blockIndex'),
        code: code,
        codeFont: codeFont,
        onCopySource: () => onCopyCode(code),
      );
    }
    final body = Theme.of(context).textTheme.bodyMedium;
    final inheritedStyle =
        preferredStyle ?? parentStyle ?? body ?? const TextStyle();
    final style = codeFont
        .apply(inheritedStyle)
        .copyWith(
          // A block keeps the body size where running text is larger (#489).
          fontSize: body?.fontSize,
          letterSpacing: body?.letterSpacing,
          color: themeTokens.markdownCodeBlock,
          backgroundColor: Colors.transparent,
          height: 1.45,
        );
    final useHighlight =
        enableHighlight &&
        language != null &&
        code.runes.length <= MessageRenderBudget.codeHighlightMaxChars;
    final svg = enableSvg && language == 'svg' ? svgBlockSize(code) : null;
    final highlightTheme = useHighlight
        ? buildV2HighlightTheme(
            tokens: themeTokens,
            brightness: Theme.of(context).brightness,
            baseStyle: style,
          )
        : null;
    final block = RenderScrollableCodeBlock(
      key: ValueKey<String>('markdown_code_${partId}_$blockIndex'),
      themeTokens: themeTokens,
      language: language,
      code: code,
      codeFont: codeFont,
      onCopy: () => onCopyCode(code),
      child: useHighlight
          ? HighlightedCode(
              code,
              language: language,
              theme: highlightTheme!,
              style: style,
            )
          : Text(code, style: style),
    );
    if (svg == null) return block;
    // The code block stays as what a drawing that fails shows.
    return RenderSvgBlock(
      key: ValueKey<String>('svg_${partId}_$blockIndex'),
      code: code,
      size: svg,
      fallback: block,
      onCopySource: () => onCopyCode(code),
    );
  }

  String? _markdownCodeLanguage(md.Element element) {
    for (final child in element.children ?? const <md.Node>[]) {
      if (child is! md.Element || child.tag != 'code') continue;
      final className = child.attributes['class']?.trim();
      if (className == null || className.isEmpty) return null;
      for (final token in className.split(RegExp(r'\s+'))) {
        if (token.startsWith('language-')) {
          final language = token.substring('language-'.length).trim();
          if (language.isNotEmpty) return language;
        }
      }
    }
    return null;
  }
}

/// Code container with copy, that scrolls sideways from the pointer or the
/// keyboard, or wraps its long lines where the reader chose that.
class RenderScrollableCodeBlock extends StatefulWidget {
  const RenderScrollableCodeBlock({
    super.key,
    required this.themeTokens,
    required this.language,
    required this.code,
    required this.onCopy,
    required this.child,
    this.codeFont = ConversationCodeFont.system,
  });

  final OpenCodeThemeTokens themeTokens;
  final String? language;
  final String code;
  final VoidCallback onCopy;
  final ConversationCodeFont codeFont;
  final Widget child;

  @override
  State<RenderScrollableCodeBlock> createState() =>
      _RenderScrollableCodeBlockState();
}

class _RenderScrollableCodeBlockState extends State<RenderScrollableCodeBlock> {
  /// The blocks built now: they all wrap or unwrap at once.
  static final _built = <_RenderScrollableCodeBlockState>{};

  final _controller = ScrollController();
  final _focusNode = FocusNode(debugLabel: 'V2 code scrolling');

  /// The code itself, kept with its place when it wraps or unwraps.
  final _codeKey = GlobalKey();
  Timer? _interactionTimer;

  /// Whether a line is wider than the block, also while the lines wrap.
  bool _overflow = false;
  bool _hovered = false;
  bool _focused = false;
  bool _interacting = false;
  bool _metricsScheduled = false;

  @override
  void initState() {
    super.initState();
    _built.add(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Another text size changes what fits, even where nothing scrolls.
    MediaQuery.textScalerOf(context);
    _updateMetrics();
  }

  @override
  void didUpdateWidget(covariant RenderScrollableCodeBlock oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.code != widget.code ||
        oldWidget.language != widget.language ||
        oldWidget.codeFont != widget.codeFont) {
      _updateMetrics();
    }
  }

  @override
  void dispose() {
    _built.remove(this);
    _interactionTimer?.cancel();
    _focusNode.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _updateMetrics() {
    if (_metricsScheduled) return;
    _metricsScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _metricsScheduled = false;
      if (!mounted) return;
      final overflow = _measureOverflow();
      if (overflow != _overflow) setState(() => _overflow = overflow);
    });
    // A still screen would show the button only with its next frame.
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  bool _measureOverflow() {
    if (_controller.hasClients) return _controller.position.maxScrollExtent > 0;
    // Wrapped lines leave nothing to scroll: the widest one tells.
    final code = _codeKey.currentContext?.findRenderObject();
    return code is RenderBox && code.hasSize
        ? code.getMaxIntrinsicWidth(double.infinity) >
              code.size.width + precisionErrorTolerance
        : _overflow;
  }

  /// Wraps or unwraps every block, with this one staying where it is on
  /// screen while the ones above it change height.
  void _toggleWrap(ChatAppearance appearance) {
    final place = ReadingPlace.of(
      context,
      resizing: [for (final block in _built) block.context],
    );
    const ReaderResizeNotification().dispatch(context);
    appearance.onWrapCode!(!appearance.wrapCode);
    place.restore();
  }

  void _showDuringInteraction() {
    _interactionTimer?.cancel();
    if (!_interacting) setState(() => _interacting = true);
    _interactionTimer = Timer(const Duration(milliseconds: 1200), () {
      if (mounted) setState(() => _interacting = false);
    });
  }

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    if (!node.hasPrimaryFocus ||
        !_overflow ||
        !_controller.hasClients ||
        event is KeyUpEvent ||
        HardwareKeyboard.instance.isControlPressed ||
        HardwareKeyboard.instance.isMetaPressed ||
        HardwareKeyboard.instance.isAltPressed ||
        HardwareKeyboard.instance.isShiftPressed) {
      return KeyEventResult.ignored;
    }
    final position = _controller.position;
    final double target;
    if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
      target = position.pixels - 80;
    } else if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
      target = position.pixels + 80;
    } else if (event.logicalKey == LogicalKeyboardKey.home) {
      target = position.minScrollExtent;
    } else if (event.logicalKey == LogicalKeyboardKey.end) {
      target = position.maxScrollExtent;
    } else {
      return KeyEventResult.ignored;
    }
    _controller.jumpTo(
      target.clamp(position.minScrollExtent, position.maxScrollExtent),
    );
    _showDuringInteraction();
    return KeyEventResult.handled;
  }

  void _routeWheelToChat(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || event.scrollDelta.dy == 0) return;
    final modifiers = ScrollConfiguration.of(context).pointerAxisModifiers;
    if (event.kind == PointerDeviceKind.mouse &&
        HardwareKeyboard.instance.logicalKeysPressed.any(modifiers.contains)) {
      return;
    }
    final chat = Scrollable.maybeOf(context, axis: Axis.vertical)?.position;
    if (chat == null) return;
    final code = _controller.hasClients ? _controller.position : null;
    double delta(ScrollPosition position, double amount) =>
        switch (position.axisDirection) {
          AxisDirection.up || AxisDirection.left => -amount,
          _ => amount,
        };
    bool canMove(ScrollPosition position, double amount) =>
        position.physics.shouldAcceptUserOffset(position) &&
        (position.pixels + amount).clamp(
              position.minScrollExtent,
              position.maxScrollExtent,
            ) !=
            position.pixels;
    final dy = delta(chat, event.scrollDelta.dy);
    final dx = code == null ? 0.0 : delta(code, event.scrollDelta.dx);
    final moveChat = canMove(chat, dy);
    final moveCode = code != null && dx != 0 && canMove(code, dx);
    if (!moveChat && !moveCode) return;
    // Reserve the wheel before the tall code's vertical viewport claims it.
    // With no scrollable chat, keep the code's own reading gestures intact.
    GestureBinding.instance.pointerSignalResolver.register(event, (_) {
      if (moveChat) chat.pointerScroll(dy);
      if (moveCode) code.pointerScroll(dx);
      event.respond(allowPlatformDefault: false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final platform = Theme.of(context).platform;
    final desktop =
        platform != TargetPlatform.android && platform != TargetPlatform.iOS;
    final appearance = ChatAppearance.maybeOf(context);
    final wrapped = appearance?.wrapCode ?? false;
    final visible =
        _overflow &&
        (desktop ? _hovered || _focused || _interacting : _focused);
    final l10n = context.v2L10n;
    return Focus(
      focusNode: _focusNode,
      canRequestFocus: _overflow,
      // Wrapped code has nothing to scroll from the keyboard.
      skipTraversal: wrapped,
      onFocusChange: (focused) => setState(() => _focused = focused),
      onKeyEvent: _handleKey,
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: widget.themeTokens.codeBlockBackground,
            border: Border.all(
              color: _focused
                  ? Theme.of(context).colorScheme.primary
                  : widget.themeTokens.border.withValues(alpha: 0.7),
            ),
            borderRadius: AppShapes.borderSmall,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              NotificationListener<SizeChangedLayoutNotification>(
                onNotification: (_) {
                  _updateMetrics();
                  return true;
                },
                child: SizeChangedLayoutNotifier(
                  child: _buildCodeHeader(context, l10n, appearance),
                ),
              ),
              if (wrapped)
                Padding(
                  padding: const EdgeInsets.all(8),
                  child: MediaQuery.removePadding(
                    context: context,
                    removeLeft: true,
                    removeTop: true,
                    removeRight: true,
                    removeBottom: true,
                    child: Directionality(
                      textDirection: TextDirection.ltr,
                      child: _buildCode(),
                    ),
                  ),
                )
              else
                NotificationListener<ScrollMetricsNotification>(
                  onNotification: (notification) {
                    if (notification.metrics.axis == Axis.horizontal) {
                      _updateMetrics();
                    }
                    return false;
                  },
                  child: NotificationListener<ScrollNotification>(
                    onNotification: (notification) {
                      if (notification.depth == 0 &&
                          notification.metrics.axis == Axis.horizontal) {
                        _updateMetrics();
                        if (notification is ScrollUpdateNotification) {
                          _showDuringInteraction();
                        }
                      }
                      return false;
                    },
                    child: MediaQuery.removePadding(
                      context: context,
                      removeLeft: true,
                      removeTop: true,
                      removeRight: true,
                      removeBottom: true,
                      child: Scrollbar(
                        controller: _controller,
                        interactive: true,
                        thumbVisibility: visible,
                        trackVisibility: desktop && visible,
                        scrollbarOrientation: ScrollbarOrientation.bottom,
                        thickness: 6,
                        child: SingleChildScrollView(
                          controller: _controller,
                          primary: false,
                          scrollDirection: Axis.horizontal,
                          padding: EdgeInsets.fromLTRB(
                            8,
                            8,
                            8,
                            _overflow ? 20 : 8,
                          ),
                          child: _buildCode(),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  void _copy() => _copyOf(widget);

  static void _copyOf(RenderScrollableCodeBlock block) {
    block.onCopy();
    Clipboard.setData(ClipboardData(text: block.code));
  }

  /// Over the whole app, not inside the workspace shell. The page keeps the
  /// code it opened with, also when this block leaves the screen.
  void _openFullscreen() {
    final block = widget;
    Navigator.of(context, rootNavigator: true).push(
      MaterialPageRoute<void>(
        builder: (_) => CodeFullscreenPage(
          title: Text(block.language ?? 'code'),
          themeTokens: block.themeTokens,
          onCopy: () => _copyOf(block),
          child: block.child,
        ),
      ),
    );
  }

  Widget _buildCode() => ConstrainedBox(
    constraints: const BoxConstraints(
      maxHeight: MessageRenderBudget.maxCodeBlockHeight,
    ),
    child: SingleChildScrollView(
      key: _codeKey,
      scrollDirection: Axis.vertical,
      primary: false,
      child: Listener(onPointerSignal: _routeWheelToChat, child: widget.child),
    ),
  );

  Widget _buildCodeHeader(
    BuildContext context,
    V2Localizations l10n,
    ChatAppearance? appearance,
  ) {
    final colorScheme = Theme.of(context).colorScheme;
    final buttonStyle = IconButton.styleFrom(
      visualDensity: VisualDensity.compact,
      padding: const EdgeInsets.all(6),
      minimumSize: const Size(32, 32),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 4, 4, 0),
      child: Row(
        children: [
          Expanded(
            child: Text(
              widget.language ?? 'code',
              style: widget.codeFont.apply(
                Theme.of(context).textTheme.labelSmall!.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          IconButton(
            key: const ValueKey('code-fullscreen-open'),
            icon: const Icon(Symbols.fullscreen, size: 16),
            tooltip: l10n.mermaidFullscreen,
            style: buttonStyle,
            onPressed: _openFullscreen,
          ),
          if (appearance != null && appearance.onWrapCode != null && _overflow)
            IconButton(
              key: const ValueKey('code-wrap'),
              icon: const Icon(Symbols.wrap_text, size: 16),
              color: appearance.wrapCode ? colorScheme.primary : null,
              tooltip: appearance.wrapCode
                  ? l10n.codeUnwrapLines
                  : l10n.codeWrapLines,
              style: buttonStyle,
              onPressed: () => _toggleWrap(appearance),
            ),
          IconButton(
            icon: const Icon(Symbols.content_copy, size: 16),
            tooltip: l10n.commonCopiedToClipboard,
            style: buttonStyle,
            onPressed: _copy,
          ),
        ],
      ),
    );
  }
}

/// Syntax-highlighted code that follows the inherited text scaler.
///
/// Mirrors flutter_highlight's HighlightView, whose RichText ignores both the
/// platform and the app text sizes.
/// Code painted with a highlight theme, selectable inside a selection area.
class HighlightedCode extends StatelessWidget {
  HighlightedCode(
    String code, {
    super.key,
    required this.language,
    required this.theme,
    required this.style,
  }) : code = code.replaceAll('\t', ' ' * 8);

  final String code;
  final String? language;
  final Map<String, TextStyle> theme;
  final TextStyle style;

  List<TextSpan> _spans(List<Node> nodes) => [
    for (final node in nodes)
      TextSpan(
        text: node.value,
        style: node.className == null ? null : theme[node.className!],
        children: node.value == null ? _spans(node.children ?? const []) : null,
      ),
  ];

  @override
  Widget build(BuildContext context) {
    final root = theme['root'];
    return Container(
      color: root?.backgroundColor ?? const Color(0xffffffff),
      // Registers with an enclosing selection area, as a Text does, so the
      // highlighted code stays selectable (#539).
      child: RichText(
        textScaler: MediaQuery.textScalerOf(context),
        selectionRegistrar: SelectionContainer.maybeOf(context),
        selectionColor:
            DefaultSelectionStyle.of(context).selectionColor ??
            DefaultSelectionStyle.defaultColor,
        text: TextSpan(
          style: TextStyle(
            color: root?.color ?? const Color(0xff000000),
          ).merge(style),
          children: _spans(
            highlight.parse(code, language: language).nodes ?? const [],
          ),
        ),
      ),
    );
  }
}
