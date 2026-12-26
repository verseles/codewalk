import 'dart:math' as math;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../l10n/l10n_context.dart';
import 'svg_block_guard.dart';
import 'svg_dashes.dart';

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

  /// The tallest a drawing is in the message; full screen shows it larger.
  static const maxHeight = 480.0;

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
              final dark = Theme.of(context).brightness == Brightness.dark;
              // The plate's padding comes out of the room it has.
              final room =
                  (constraints.maxWidth.isFinite
                      ? constraints.maxWidth
                      : size.width) -
                  (dark ? 16 : 0);
              final ratio = size.height / size.width;
              var width = math.max(
                0.0,
                math.min(room, math.max(size.width, minWidth)),
              );
              // A tall drawing fits a screen's height, not more.
              if (width * ratio > maxHeight) width = maxHeight / ratio;
              return Center(
                child: _Drawing(
                  code: code,
                  width: width,
                  height: width * ratio,
                  label: l10n.svgImageLabel,
                  plate: dark,
                  fallback: fallback,
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}

/// The picture, on its plate on a dark theme; a drawing that fails to draw
/// shows its code instead, without the plate.
class _Drawing extends StatefulWidget {
  const _Drawing({
    required this.code,
    required this.width,
    required this.height,
    required this.label,
    required this.plate,
    required this.fallback,
  });

  final String code;
  final double width;
  final double height;
  final String label;
  final bool plate;
  final Widget fallback;

  @override
  State<_Drawing> createState() => _DrawingState();
}

class _DrawingState extends State<_Drawing> {
  bool _failed = false;

  @override
  void didUpdateWidget(_Drawing old) {
    super.didUpdateWidget(old);
    if (old.code != widget.code) _failed = false;
  }

  @override
  Widget build(BuildContext context) {
    if (_failed) return widget.fallback;
    final picture = SvgPicture(
      key: const ValueKey('svg-block-picture'),
      SafeSvgLoader(widget.code),
      width: widget.width,
      height: widget.height,
      semanticsLabel: widget.label,
      allowDrawingOutsideViewBox: false,
      errorBuilder: (_, _, _) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && !_failed) setState(() => _failed = true);
        });
        return const SizedBox.shrink();
      },
    );
    if (!widget.plate) return picture;
    // A drawing is made for a light page.
    return DecoratedBox(
      key: const ValueKey('svg-block-plate'),
      decoration: BoxDecoration(
        color: const Color(0xfff7f7f7),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Padding(padding: const EdgeInsets.all(8), child: picture),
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
                          SafeSvgLoader(code),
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
