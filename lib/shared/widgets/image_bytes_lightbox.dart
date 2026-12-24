import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../l10n/l10n_context.dart';
import '../media/attachment_sniff.dart';

/// Maximum decoded edge dimension for the fullscreen lightbox so images with
/// missing/untrusted dimensions can never cause unbounded RAM decode spikes.
const maxLightboxDecodeDimension = 2048;

/// Computes bounded decode dimensions capping the longest edge to
/// [maxDimension] so tall or wide images never decode at unbounded resolution.
({int? cacheWidth, int? cacheHeight}) imageDecodeBounds(
  ({int width, int height})? dims, {
  required int maxDimension,
}) {
  if (dims == null) {
    return (cacheWidth: maxDimension, cacheHeight: null);
  }
  if (dims.width > maxDimension || dims.height > maxDimension) {
    if (dims.width >= dims.height) {
      return (cacheWidth: maxDimension, cacheHeight: null);
    }
    return (cacheWidth: null, cacheHeight: maxDimension);
  }
  return (cacheWidth: null, cacheHeight: null);
}

/// Computes bounded decode dimensions for [Image.memory] inside a lightbox.
({int? cacheWidth, int? cacheHeight}) lightboxDecodeBounds(
  ({int width, int height})? dims,
) => imageDecodeBounds(dims, maxDimension: maxLightboxDecodeDimension);

/// Shared fullscreen zoomable lightbox chrome (Esc shortcut, dark canvas,
/// close button, title/subtitle, optional external action).
class ImageLightboxScaffold extends StatelessWidget {
  const ImageLightboxScaffold({
    super.key,
    required this.title,
    this.subtitle,
    this.onOpenExternal,
    this.openExternalTooltip,
    this.actions = const [],
    required this.body,
  });

  final String title;
  final String? subtitle;
  final VoidCallback? onOpenExternal;
  final String? openExternalTooltip;

  /// More actions, at the end of the bar.
  final List<Widget> actions;
  final Widget body;

  @override
  Widget build(BuildContext context) {
    final l10n = context.v2L10n;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.of(context).maybePop(),
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          backgroundColor: Colors.black,
          appBar: AppBar(
            backgroundColor: Colors.black87,
            foregroundColor: Colors.white,
            leading: CloseButton(
              onPressed: () => Navigator.of(context).maybePop(),
            ),
            title: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 15),
                ),
                if (subtitle case final sub? when sub.isNotEmpty)
                  Text(
                    sub,
                    style: const TextStyle(fontSize: 12, color: Colors.white70),
                  ),
              ],
            ),
            actions: [
              if (onOpenExternal != null)
                IconButton(
                  tooltip: openExternalTooltip ?? l10n.attachmentOpenFile,
                  icon: const Icon(Symbols.open_in_new),
                  onPressed: onOpenExternal,
                ),
              ...actions,
            ],
          ),
          body: SafeArea(child: body),
        ),
      ),
    );
  }
}

/// Interactive pan/zoom canvas for validated image [bytes].
class ImageBytesZoomView extends StatefulWidget {
  const ImageBytesZoomView({
    super.key,
    required this.bytes,
    required this.mimeType,
    this.probedDimensions,
    this.onZoomChanged,
  });

  final Uint8List bytes;
  final String mimeType;
  final ({int width, int height})? probedDimensions;

  /// Told when the image passes its fitted size, or returns to it: a drag
  /// then moves the image and not what is around it.
  final ValueChanged<bool>? onZoomChanged;

  @override
  State<ImageBytesZoomView> createState() => _ImageBytesZoomViewState();
}

class _ImageBytesZoomViewState extends State<ImageBytesZoomView> {
  final _transform = TransformationController();
  bool _zoomed = false;

  @override
  void initState() {
    super.initState();
    _transform.addListener(_changed);
  }

  @override
  void dispose() {
    _transform.dispose();
    super.dispose();
  }

  void _changed() {
    final zoomed = _transform.value.getMaxScaleOnAxis() > 1.01;
    if (zoomed == _zoomed) return;
    _zoomed = zoomed;
    widget.onZoomChanged?.call(zoomed);
  }

  @override
  Widget build(BuildContext context) {
    final bytes = widget.bytes;
    final dims =
        widget.probedDimensions ?? probeImageDimensions(bytes, widget.mimeType);
    final bounds = lightboxDecodeBounds(dims);
    return Center(
      child: InteractiveViewer(
        transformationController: _transform,
        minScale: 0.5,
        maxScale: 5.0,
        child: Image.memory(
          bytes,
          cacheWidth: bounds.cacheWidth,
          cacheHeight: bounds.cacheHeight,
          fit: BoxFit.contain,
          errorBuilder: (_, _, _) =>
              const Icon(Symbols.broken_image, color: Colors.white70, size: 48),
        ),
      ),
    );
  }
}

/// Fullscreen zoomable viewer for validated in-memory image [bytes], shared
/// between message attachments and Markdown timeline images (#561).
class ImageBytesLightbox extends StatelessWidget {
  const ImageBytesLightbox({
    super.key,
    required this.title,
    required this.bytes,
    required this.mimeType,
    this.sizeBytes,
    this.probedDimensions,
    this.onOpenExternal,
    this.openExternalTooltip,
    this.actions = const [],
  });

  final String title;
  final Uint8List bytes;
  final String mimeType;
  final int? sizeBytes;
  final ({int width, int height})? probedDimensions;
  final FutureOr<void> Function()? onOpenExternal;
  final String? openExternalTooltip;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => ImageLightboxScaffold(
    title: title,
    subtitle: formatAttachmentBytes(sizeBytes ?? bytes.length),
    openExternalTooltip: openExternalTooltip,
    actions: actions,
    onOpenExternal: onOpenExternal == null
        ? null
        : () => unawaited(Future.sync(onOpenExternal!)),
    body: ImageBytesZoomView(
      bytes: bytes,
      mimeType: mimeType,
      probedDimensions: probedDimensions,
    ),
  );
}
