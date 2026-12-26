import 'dart:math' as math;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:mermaid_core/mermaid_core.dart' as core;
import 'package:mermaid_flutter/mermaid_flutter.dart';

import '../l10n/l10n_context.dart';
import '../layout/window_size_class.dart';
import '../theme/app_shapes.dart';
import '../theme/conversation_fonts.dart';
import 'mermaid_flowchart_scene.dart';
import 'mermaid_flowchart_view.dart';
import 'mermaid_image_export.dart';
import 'message_render_budget.dart';

/// Renders Mermaid diagram source as a visual diagram (#560).
///
/// `mermaid_flutter` is a pure Dart port of mermaid.js painted on a canvas,
/// so every platform, the Web included, draws the same diagram types. The
/// source shows, selectable, whenever the diagram cannot be drawn.
class RenderMermaidBlock extends StatefulWidget {
  const RenderMermaidBlock({
    super.key,
    required this.code,
    this.onCopySource,
    this.codeFont = ConversationCodeFont.system,
  });

  final String code;

  /// The font of the source of a diagram that cannot be drawn (#714).
  final ConversationCodeFont codeFont;
  final VoidCallback? onCopySource;

  @override
  State<RenderMermaidBlock> createState() => _RenderMermaidBlockState();
}

class _RenderMermaidBlockState extends State<RenderMermaidBlock> {
  (String, core.MermaidTheme, double)? _input;
  core.RenderScene? _flow;
  core.RenderScene? _current;
  core.RenderScene? _previous;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: _card);

  Widget _card(BuildContext context, BoxConstraints constraints) {
    final code = widget.code;
    final onCopySource = widget.onCopySource;
    // A source too long to lay out in a frame stays text, as long code does.
    final drawable = mermaidDrawable(code);
    final theme = mermaidThemeFor(context);
    // Without a card or padding the drawing takes the whole width (#624).
    final width = context.windowSizeClass.isCompact
        ? constraints.maxWidth
        : double.infinity;
    final visible = constraints.hasBoundedWidth
        ? math.max(200.0, constraints.maxWidth)
        : 200.0;
    final input = (code, theme, width);
    if (_input != input) {
      final reusable =
          _input?.$1 == code && _input?.$2 == theme && _flow == null;
      _previous = drawable && _input?.$2 == theme
          ? _current ?? _previous
          : null;
      _input = input;
      _flow = drawable
          ? flowchartScene(code, theme, availableWidth: width)
          : null;
      _current = _flow ?? (reusable ? _current : null);
    }
    final flow = _flow;
    // The diagram sits on the message itself, without a card, a border or
    // padding (#624), its actions on a thin row above it.
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          _MermaidHeader(
            code: code,
            scene: _current,
            onCopySource: onCopySource,
            onFullscreen: !drawable
                ? null
                // Over the whole app, not inside the workspace shell.
                : () => Navigator.of(context, rootNavigator: true).push(
                    MaterialPageRoute<void>(
                      builder: (_) => MermaidFullscreenPage(
                        code: code,
                        onCopySource: onCopySource,
                        flow: flow,
                        flowTheme: theme,
                        layoutWidth: width,
                        codeFont: widget.codeFont,
                        conversation: ConversationFonts.above(context),
                      ),
                    ),
                  ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: !drawable
                ? ConstrainedBox(
                    constraints: BoxConstraints(minWidth: visible),
                    child: _CappedSource(code: code, codeFont: widget.codeFont),
                  )
                // A diagram narrower than the message is centered; a wider
                // one scrolls from its start (#622).
                : ConstrainedBox(
                    constraints: BoxConstraints(minWidth: visible),
                    child: Center(
                      child: Semantics(
                        image: true,
                        label: context.v2L10n.mermaidDiagramLabel,
                        child: RepaintBoundary(
                          child: _flow != null
                              ? FlowchartCanvas(scene: _flow!)
                              : MermaidDiagram(
                                  source: code,
                                  theme: theme,
                                  onSceneChanged: (scene) {
                                    if (mounted && _input == input) {
                                      setState(() => _current = scene);
                                    }
                                  },
                                  // While an answer streams, the last diagram
                                  // that drew stays, dimmed, instead of
                                  // flashing the source; a finished answer
                                  // is built anew and shows its source if it
                                  // does not draw.
                                  keepLastGoodSceneOnError: true,
                                  errorBuilder: (_, _) => _previous == null
                                      ? _CappedSource(
                                          code: code,
                                          codeFont: widget.codeFont,
                                        )
                                      : Opacity(
                                          opacity: 0.5,
                                          child: FlowchartCanvas(
                                            scene: _previous!,
                                          ),
                                        ),
                                ),
                        ),
                      ),
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

/// The diagram alone on the screen, to drag and zoom (#563).
class MermaidFullscreenPage extends StatefulWidget {
  const MermaidFullscreenPage({
    super.key,
    required this.code,
    this.onCopySource,
    this.flow,
    this.flowTheme,
    this.layoutWidth = double.infinity,
    this.codeFont = ConversationCodeFont.system,
    this.conversation = false,
  });

  final String code;
  final VoidCallback? onCopySource;
  final core.RenderScene? flow;
  final core.MermaidTheme? flowTheme;
  final double layoutWidth;
  final ConversationCodeFont codeFont;

  /// Whether it was opened from a conversation, whose text font the diagram
  /// keeps: this page stands outside it, on the root navigator.
  final bool conversation;

  @override
  State<MermaidFullscreenPage> createState() => _MermaidFullscreenPageState();
}

class _MermaidFullscreenPageState extends State<MermaidFullscreenPage> {
  /// Set once the diagram failed to draw: its source then reads as text,
  /// outside the pan and zoom view that would shrink it.
  bool _failed = false;
  (String, core.MermaidTheme, double)? _input;
  core.RenderScene? _flow;
  core.RenderScene? _current;

  @override
  Widget build(BuildContext context) {
    final code = widget.code;
    final onCopySource = widget.onCopySource;
    final l10n = context.v2L10n;
    final colorScheme = Theme.of(context).colorScheme;
    final theme = mermaidThemeFor(
      context,
      textTheme: widget.conversation ? conversationTextTheme(context) : null,
    );
    final input = (code, theme, widget.layoutWidth);
    if (_input != input) {
      _input = input;
      _failed = !mermaidDrawable(code);
      _flow = _failed
          ? null
          : widget.flowTheme == theme
          ? widget.flow
          : flowchartScene(code, theme, availableWidth: widget.layoutWidth);
      _current = _flow;
    }
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.of(context).maybePop(),
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          key: const ValueKey('mermaid-fullscreen'),
          // The surface the diagram's colors were chosen for (#624).
          backgroundColor: colorScheme.surface,
          appBar: AppBar(
            leading: IconButton(
              key: const ValueKey('mermaid-fullscreen-exit'),
              icon: const Icon(Symbols.close),
              tooltip: l10n.mermaidExitFullscreen,
              onPressed: () => Navigator.of(context).maybePop(),
            ),
            title: Text(l10n.mermaidDiagramLabel),
            actions: [
              if (!_failed && _current != null)
                MermaidImageButton(scene: _current!),
              IconButton(
                icon: const Icon(Symbols.content_copy),
                tooltip: l10n.mermaidCopySourceTooltip,
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: code));
                  onCopySource?.call();
                },
              ),
            ],
          ),
          body: SafeArea(
            child: _failed
                ? SingleChildScrollView(
                    padding: const EdgeInsets.all(16),
                    child: MermaidSourceView(
                      code: code,
                      codeFont: widget.codeFont,
                    ),
                  )
                : _flow != null
                ? MermaidFlowchartView(scene: _flow!)
                : MermaidView(
                    source: code,
                    theme: theme,
                    keepLastGoodSceneOnError: false,
                    onSceneChanged: (scene) {
                      if (mounted && _input == input) {
                        setState(() => _current = scene);
                      }
                    },
                    // This page is already the full screen.
                    allowFullscreen: false,
                    backgroundColor: colorScheme.surface,
                    errorBuilder: (_, _) {
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        if (mounted && _input == input) {
                          setState(() => _failed = true);
                        }
                      });
                      return const SizedBox.shrink();
                    },
                  ),
          ),
        ),
      ),
    );
  }
}

class _MermaidHeader extends StatelessWidget {
  const _MermaidHeader({
    required this.code,
    required this.scene,
    required this.onCopySource,
    required this.onFullscreen,
  });

  final String code;
  final core.RenderScene? scene;
  final VoidCallback? onCopySource;
  final VoidCallback? onFullscreen;

  @override
  Widget build(BuildContext context) {
    final l10n = context.v2L10n;
    final colorScheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 8, 4),
      child: Row(
        children: [
          Icon(Symbols.account_tree, size: 18, color: colorScheme.primary),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              l10n.mermaidDiagramLabel,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                color: colorScheme.primary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          if (onFullscreen != null)
            IconButton(
              key: const ValueKey('mermaid-fullscreen-open'),
              icon: Icon(
                Symbols.fullscreen,
                size: 18,
                color: colorScheme.onSurfaceVariant,
              ),
              onPressed: onFullscreen,
              tooltip: l10n.mermaidFullscreen,
              visualDensity: VisualDensity.compact,
            ),
          if (scene != null) MermaidImageButton(scene: scene!, compact: true),
          IconButton(
            icon: Icon(
              Symbols.content_copy,
              size: 18,
              color: colorScheme.onSurfaceVariant,
            ),
            onPressed: () {
              Clipboard.setData(ClipboardData(text: code));
              onCopySource?.call();
            },
            tooltip: l10n.mermaidCopySourceTooltip,
            visualDensity: VisualDensity.compact,
          ),
        ],
      ),
    );
  }
}

/// The source in the card, as tall as a long code block at most.
class _CappedSource extends StatelessWidget {
  const _CappedSource({required this.code, required this.codeFont});
  final String code;
  final ConversationCodeFont codeFont;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(
      maxHeight: MessageRenderBudget.maxCodeBlockHeight,
    ),
    // Not the route's primary scroller, like a code block.
    child: SingleChildScrollView(
      primary: false,
      child: MermaidSourceView(code: code, codeFont: codeFont),
    ),
  );
}

/// The diagram's source, selectable, when it cannot be drawn.
class MermaidSourceView extends StatelessWidget {
  const MermaidSourceView({
    super.key,
    required this.code,
    this.codeFont = ConversationCodeFont.system,
  });
  final String code;
  final ConversationCodeFont codeFont;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerLowest,
        borderRadius: AppShapes.borderSmall,
        border: Border.all(
          color: colorScheme.outlineVariant.withValues(alpha: 0.3),
        ),
      ),
      child: SelectableText(
        code,
        style: codeFont
            .apply(Theme.of(context).textTheme.bodySmall!)
            .copyWith(color: colorScheme.onSurfaceVariant, height: 1.5),
      ),
    );
  }
}

/// The app theme as a Mermaid theme: each fill pairs with its Material
/// "on" color, so labels keep Material's contrast, over the card's surface.
/// [textTheme] gives the labels' font instead of the theme's.
core.MermaidTheme mermaidThemeFor(
  BuildContext context, {
  TextTheme? textTheme,
}) {
  final theme = Theme.of(context);
  final scheme = theme.colorScheme;
  // The diagram sits on the message's own surface (#624).
  final surface = scheme.surface;
  // Labels sit on node fills and on the message; edges on the message. Some
  // presets leave the Material roles below 4.5:1 for text and 3:1 for
  // strokes there, so the stronger role is taken when needed.
  final text = _readable(
    [scheme.onSurface, scheme.onPrimaryContainer],
    on: [scheme.primaryContainer, surface],
  );
  final line = _contrast(scheme.onSurfaceVariant, surface) >= 3
      ? scheme.onSurfaceVariant
      : scheme.onSurface;
  // A node's outline must stand out from its fill and from the card.
  final border = _readable(
    [scheme.outline, scheme.primary, scheme.onPrimaryContainer],
    on: [scheme.primaryContainer, surface],
  );
  core.Color c(Color value) => core.Color(value.toARGB32());
  return MaterialMermaidTheme.fromColorScheme(
    scheme,
    textTheme: textTheme ?? theme.textTheme,
  ).copyWith(
    background: c(surface),
    textColor: c(text),
    lineColor: c(line),
    arrowheadColor: c(line),
    nodeBorder: c(border),
    primaryBorderColor: c(border),
  );
}

/// The candidate whose worst contrast over [on] is the highest.
Color _readable(List<Color> candidates, {required List<Color> on}) {
  double worst(Color color) =>
      on.map((bg) => _contrast(color, bg)).reduce((a, b) => a < b ? a : b);
  return candidates.reduce((a, b) => worst(b) > worst(a) ? b : a);
}

double _contrast(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  return (la > lb ? la + 0.05 : lb + 0.05) / (la > lb ? lb + 0.05 : la + 0.05);
}

/// Whether [code] is small enough to lay out within a frame: its length,
/// and for flowcharts the links that `A & B --> C & D` lists expand to.
bool mermaidDrawable(String code) {
  if (code.runes.length > MessageRenderBudget.codeHighlightMaxChars) {
    return false;
  }
  // Whatever the link syntax, m ampersands on a line expand to at most
  // ((m + 2) / 2)^2 links, so the bound needs no Mermaid grammar.
  var links = 0;
  for (final line in code.split('\n')) {
    final m = '&'.allMatches(line).length;
    if (m == 0) continue;
    links += (m + 2) * (m + 2) ~/ 4;
    if (links > _maxExpandedLinks) return false;
  }
  return true;
}

const _maxExpandedLinks = 2000;
