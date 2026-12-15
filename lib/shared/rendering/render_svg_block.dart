import 'dart:math' as math;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../l10n/l10n_context.dart';
import 'svg_block_guard.dart';

/// A ```svg block drawn as its picture (#619), straight on the message like
/// a Mermaid diagram, with its actions on a thin row above it. A drawing is
/// made for a light page, so on a dark theme it sits on a light plate. A
/// block the guard refuses, or that fails to draw, shows [fallback]: the
/// code block it would otherwise be.
class RenderSvgBlock extends StatelessWidget {
  const RenderSvgBlock({
    super.key,
    required this.code,
    required this.size,
    required this.fallback,
    this.onCopySource,
  });

  final String code;
  final ({double width, double height}) size;
  final Widget fallback;
  final VoidCallback? onCopySource;

  /// The narrowest a small icon is drawn, so it stays visible.
  static const minWidth = 48.0;

  @override
  Widget build(BuildContext context) {
    final l10n = context.v2L10n;
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 8, 4),
            child: Row(
              children: [
                Icon(Symbols.image, size: 18, color: scheme.primary),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    l10n.svgImageLabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      color: scheme.primary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                IconButton(
                  key: const ValueKey('svg-fullscreen-open'),
                  icon: Icon(
                    Symbols.fullscreen,
                    size: 18,
                    color: scheme.onSurfaceVariant,
                  ),
                  tooltip: l10n.mermaidFullscreen,
                  visualDensity: VisualDensity.compact,
                  // Over the whole app, not inside the workspace shell.
                  onPressed: () =>
                      Navigator.of(context, rootNavigator: true).push(
                        MaterialPageRoute<void>(
                          builder: (_) => SvgFullscreenPage(
                            code: code,
                            fallback: fallback,
                            onCopySource: onCopySource,
                          ),
                        ),
                      ),
                ),
                IconButton(
                  icon: Icon(
                    Symbols.content_copy,
                    size: 18,
                    color: scheme.onSurfaceVariant,
                  ),
                  tooltip: l10n.mermaidCopySourceTooltip,
                  visualDensity: VisualDensity.compact,
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: code));
                    onCopySource?.call();
                  },
                ),
              ],
            ),
          ),
          LayoutBuilder(
            builder: (context, constraints) {
              final room = constraints.maxWidth.isFinite
                  ? constraints.maxWidth
                  : size.width;
              final width = math.min(room, math.max(size.width, minWidth));
              return Center(
                child: SvgPicture(
                  key: const ValueKey('svg-block-picture'),
                  SvgStringLoader(code),
                  width: width,
                  height: width * size.height / size.width,
                  semanticsLabel: l10n.svgImageLabel,
                  allowDrawingOutsideViewBox: false,
                  // A drawing that fails shows its code instead.
                  errorBuilder: (_, _, _) => fallback,
                ),
              ).withPlate(context);
            },
          ),
        ],
      ),
    );
  }
}

extension on Widget {
  /// On a dark theme the drawing sits on a light plate, as on the page it
  /// was made for.
  Widget withPlate(BuildContext context) {
    if (Theme.of(context).brightness != Brightness.dark) return this;
    return Center(
      child: DecoratedBox(
        key: const ValueKey('svg-block-plate'),
        decoration: BoxDecoration(
          color: const Color(0xfff7f7f7),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Padding(padding: const EdgeInsets.all(8), child: this),
      ),
    );
  }
}

/// The drawing over the whole app, to drag and zoom; closed by its button,
/// Esc or back.
class SvgFullscreenPage extends StatelessWidget {
  const SvgFullscreenPage({
    super.key,
    required this.code,
    required this.fallback,
    this.onCopySource,
  });

  final String code;
  final Widget fallback;
  final VoidCallback? onCopySource;

  @override
  Widget build(BuildContext context) {
    final l10n = context.v2L10n;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final size = svgBlockSize(code);
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.of(context).maybePop(),
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          key: const ValueKey('svg-fullscreen'),
          // The light page the drawing was made for, on any theme.
          backgroundColor: dark ? const Color(0xfff7f7f7) : null,
          appBar: AppBar(
            leading: IconButton(
              key: const ValueKey('svg-fullscreen-exit'),
              icon: const Icon(Symbols.close),
              tooltip: l10n.mermaidExitFullscreen,
              onPressed: () => Navigator.of(context).maybePop(),
            ),
            title: Text(l10n.svgImageLabel),
            actions: [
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
            child: size == null
                ? SingleChildScrollView(
                    padding: const EdgeInsets.all(16),
                    child: fallback,
                  )
                : InteractiveViewer(
                    maxScale: 8,
                    boundaryMargin: const EdgeInsets.all(64),
                    child: Center(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: SvgPicture(
                          SvgStringLoader(code),
                          fit: BoxFit.contain,
                          semanticsLabel: l10n.svgImageLabel,
                          allowDrawingOutsideViewBox: false,
                          errorBuilder: (_, _, _) => fallback,
                        ),
                      ),
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}
