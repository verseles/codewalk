import 'dart:async';

import 'package:flutter/gestures.dart'
    show PointerDeviceKind, kDoubleTapTimeout;
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:material_symbols_icons/symbols.dart';

import '../l10n/l10n_context.dart';
import '../media/attachment_sniff.dart';
import '../theme/app_shapes.dart';
import '../widgets/app_indeterminate_progress.dart';
import '../widgets/image_bytes_lightbox.dart';
import 'markdown_image_loader.dart';
import 'markdown_image_scope.dart';
import 'markdown_image_source.dart';
import 'markdown_link_opener.dart';

/// Maximum inline preview width and height for standalone timeline images.
const _maxStandaloneWidth = 420.0;
const _maxStandaloneHeight = 320.0;

/// Maximum decoded edge dimension for inline timeline previews.
const _maxInlineDecodeDimension = 840;

/// Intercepts GFM `<img>` elements in rich timeline Markdown (#561).
///
/// Standalone images (alone on their own line) load directly in the timeline
/// once [autoLoadStandalone] is true and expand to fullscreen on tap. Inline
/// images render as compact chips and load + expand to fullscreen on tap.
class RenderMarkdownImageBuilder extends MarkdownElementBuilder {
  RenderMarkdownImageBuilder({
    required this.layouts,
    required this.autoLoadStandalone,
    this.onOpenExternalHref,
  });

  final List<MarkdownImageLayout> layouts;
  final bool autoLoadStandalone;
  final void Function(String text, String href, String? title)?
  onOpenExternalHref;
  var _next = 0;

  @override
  Widget? visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) {
    final src = element.attributes['src'] ?? '';
    final alt = element.attributes['alt'];
    final title = element.attributes['title'];
    final layout = layouts.isNotEmpty
        ? layouts[_next % layouts.length]
        : MarkdownImageLayout.inline;
    _next++;
    return MarkdownTimelineImage(
      rawSrc: src,
      alt: alt,
      title: title,
      layout: layout,
      autoLoadStandalone: autoLoadStandalone,
      onOpenExternalHref: onOpenExternalHref,
    );
  }
}

/// Renders one Markdown image in the timeline according to its [layout] (#561).
class MarkdownTimelineImage extends StatefulWidget {
  const MarkdownTimelineImage({
    super.key,
    required this.rawSrc,
    this.alt,
    this.title,
    required this.layout,
    this.autoLoadStandalone = true,
    this.onOpenExternalHref,
    this.selected = false,
    this.onSelect,
    this.onOpenFullscreen,
  });

  final String rawSrc;
  final String? alt;
  final String? title;
  final MarkdownImageLayout layout;
  final bool autoLoadStandalone;
  final void Function(String text, String href, String? title)?
  onOpenExternalHref;

  /// A thumbnail's: whether it is the gallery's main image, and what a tap
  /// on it does.
  final bool selected;
  final VoidCallback? onSelect;

  /// Opens the gallery this image belongs to, in place of the image alone.
  final VoidCallback? onOpenFullscreen;

  @override
  State<MarkdownTimelineImage> createState() => _MarkdownTimelineImageState();
}

class _MarkdownTimelineImageState extends State<MarkdownTimelineImage> {
  MarkdownImageScope? _scope;
  MarkdownImageTarget? _target;
  MarkdownImageRead<MarkdownImageData>? _activeRead;
  MarkdownImageData? _data;
  MarkdownImageFailure? _failure;
  bool _loading = false;
  Object? _stateKey;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncScopeAndTarget();
  }

  @override
  void didUpdateWidget(covariant MarkdownTimelineImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncScopeAndTarget();
  }

  @override
  void dispose() {
    _cancelActive();
    super.dispose();
  }

  void _syncScopeAndTarget() {
    final scope = MarkdownImageScope.maybeOf(context);
    final files = scope?.projectFiles;
    final cache = scope?.cache;
    final fetcher = scope?.externalFetcher;
    final key = (
      widget.rawSrc,
      widget.layout,
      widget.autoLoadStandalone,
      files,
      files?.root,
      scope?.folder,
      cache,
      fetcher,
    );
    if (_stateKey == key) return;
    _stateKey = key;
    _scope = scope;
    final target = _target = classifyMarkdownImageSource(
      widget.rawSrc,
      projectRoot: files?.root,
      folder: scope?.folder,
    );
    _cancelActive();
    _data = null;
    _failure = null;
    _loading = false;

    final cached = _peek(target, scope);
    if (cached != null) {
      _data = cached;
      return;
    }
    if (widget.layout != MarkdownImageLayout.inline &&
        widget.autoLoadStandalone &&
        _canFetch(target, scope)) {
      _startLoad(forceReload: false);
    }
  }

  void _cancelActive() {
    final read = _activeRead;
    _activeRead = null;
    read?.cancel();
  }

  void _startLoad({required bool forceReload}) {
    final scope = _scope;
    final target = _target;
    if (scope == null || target == null) return;
    final read = _beginLoad(target, scope, forceReload: forceReload);
    if (read == null) {
      _failure = MarkdownImageFailure.unavailable;
      _loading = false;
      return;
    }
    _cancelActive();
    _activeRead = read;
    _failure = null;
    _loading = true;
    unawaited(
      read.result.then(
        (data) {
          if (!mounted || !identical(_activeRead, read)) return;
          setState(() {
            _activeRead = null;
            _loading = false;
            _failure = null;
            _data = data;
          });
        },
        onError: (Object error) {
          if (!mounted || !identical(_activeRead, read)) return;
          final failure = error is MarkdownImageException
              ? error.failure
              : MarkdownImageFailure.unavailable;
          if (failure == MarkdownImageFailure.cancelled) return;
          setState(() {
            _activeRead = null;
            _loading = false;
            _failure = failure;
          });
        },
      ),
    );
  }

  String _displayLabel(BuildContext context, MarkdownImageTarget target) =>
      _imageLabel(context, target, alt: widget.alt, title: widget.title);

  Future<void> _openExternal(BuildContext context, Uri uri) =>
      _openImageExternal(
        context,
        uri,
        scope: _scope,
        alt: widget.alt,
        title: widget.title,
        onOpenExternalHref: widget.onOpenExternalHref,
      );

  void _openLoadedLightbox(
    BuildContext context,
    MarkdownImageData data,
    MarkdownImageTarget target,
  ) {
    if (widget.onOpenFullscreen case final open?) return open();
    final label = _displayLabel(context, target);
    final l10n = context.v2L10n;
    final externalUri = target is ExternalMarkdownImage ? target.uri : null;
    unawaited(
      Navigator.of(context, rootNavigator: true).push<void>(
        MaterialPageRoute<void>(
          fullscreenDialog: true,
          builder: (routeContext) => ImageBytesLightbox(
            key: const ValueKey('markdown-image-lightbox'),
            title: label,
            bytes: data.bytes,
            mimeType: data.mimeType,
            sizeBytes: data.bytes.length,
            probedDimensions: (width: data.width, height: data.height),
            openExternalTooltip: l10n.markdownImageOpenExternal,
            onOpenExternal: externalUri == null
                ? null
                : () => _openExternal(routeContext, externalUri),
          ),
        ),
      ),
    );
  }

  void _openAsyncLightbox(BuildContext context, MarkdownImageTarget target) {
    if (widget.onOpenFullscreen case final open?) return open();
    final label = _displayLabel(context, target);
    final scope = _scope;
    final externalUri = target is ExternalMarkdownImage ? target.uri : null;
    unawaited(
      Navigator.of(context, rootNavigator: true).push<void>(
        MaterialPageRoute<void>(
          fullscreenDialog: true,
          builder: (_) => _MarkdownImageLightbox(
            scope: scope,
            images: [
              (
                title: label,
                target: target,
                initialData: _data ?? _peek(target, scope),
                onOpenExternal: externalUri == null
                    ? null
                    : (context) => _openExternal(context, externalUri),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final target =
        _target ??
        classifyMarkdownImageSource(
          widget.rawSrc,
          projectRoot: _scope?.projectFiles?.root,
          folder: _scope?.folder,
        );
    final label = _displayLabel(context, target);
    if (widget.layout == MarkdownImageLayout.inline) {
      return _buildInlineChip(context, target, label);
    }
    if (widget.layout == MarkdownImageLayout.thumbnail) {
      return _buildThumbnail(context, target, label);
    }
    return _wrapStandalone(
      context,
      _buildStandaloneContent(context, target, label),
    );
  }

  /// When the last tap on this thumbnail came, to tell a double tap without
  /// delaying a single one.
  DateTime? _lastTap;

  Widget _buildThumbnail(
    BuildContext context,
    MarkdownImageTarget target,
    String label,
  ) {
    final scheme = Theme.of(context).colorScheme;
    const edge = 64.0;
    final data = _data;
    void tap() {
      final now = DateTime.now();
      final last = _lastTap;
      _lastTap = now;
      if (last != null && now.difference(last) < kDoubleTapTimeout) {
        _lastTap = null;
        if (data != null) {
          _openLoadedLightbox(context, data, target);
        } else if (target is! UnavailableMarkdownImage) {
          _openAsyncLightbox(context, target);
        }
        return;
      }
      widget.onSelect?.call();
    }

    final Widget picture;
    if (data != null) {
      final bounds = imageDecodeBounds((
        width: data.width,
        height: data.height,
      ), maxDimension: 128);
      picture = Image.memory(
        data.bytes,
        cacheWidth: bounds.cacheWidth,
        cacheHeight: bounds.cacheHeight,
        fit: BoxFit.cover,
        width: edge,
        height: edge,
        errorBuilder: (_, _, _) =>
            Icon(Symbols.broken_image, color: scheme.onSurfaceVariant),
      );
    } else if (_loading) {
      picture = const Center(
        child: AppIndeterminateRing(size: 16, strokeWidth: 2),
      );
    } else {
      picture = Icon(
        _failure == null && target is! UnavailableMarkdownImage
            ? Symbols.image
            : Symbols.broken_image,
        color: scheme.onSurfaceVariant,
      );
    }
    return Semantics(
      button: true,
      selected: widget.selected,
      image: true,
      label: label,
      // One key whatever the selection, so choosing keeps its focus.
      child: Material(
        key: ValueKey('markdown-image-thumbnail-${widget.rawSrc}'),
        color: scheme.surfaceContainerHighest,
        shape: RoundedRectangleBorder(
          borderRadius: AppShapes.borderSmall,
          side: BorderSide(
            color: widget.selected ? scheme.primary : scheme.outlineVariant,
            width: widget.selected ? 2 : 1,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: tap,
          child: SizedBox.square(
            key: widget.selected
                ? ValueKey('markdown-image-thumbnail-selected-${widget.rawSrc}')
                : null,
            dimension: edge,
            child: Center(child: picture),
          ),
        ),
      ),
    );
  }

  Widget _wrapStandalone(BuildContext context, Widget child) => LayoutBuilder(
    builder: (context, constraints) => SizedBox(
      width: constraints.hasBoundedWidth ? constraints.maxWidth : null,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        // An image alone on its line is centered in every state (#622).
        child: Align(child: child),
      ),
    ),
  );

  Widget _buildInlineChip(
    BuildContext context,
    MarkdownImageTarget target,
    String label,
  ) {
    final scheme = Theme.of(context).colorScheme;
    final l10n = context.v2L10n;
    final canOpen =
        _data != null ||
        _peek(target, _scope) != null ||
        _canFetch(target, _scope);
    final externalUri = target is ExternalMarkdownImage ? target.uri : null;
    final VoidCallback? onTap;
    if (canOpen) {
      onTap = () {
        final ready = _data ?? _peek(target, _scope);
        if (ready != null) {
          _openLoadedLightbox(context, ready, target);
        } else {
          _openAsyncLightbox(context, target);
        }
      };
    } else if (externalUri != null) {
      onTap = () => unawaited(_openExternal(context, externalUri));
    } else {
      onTap = null;
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 1),
      child: Semantics(
        button: onTap != null,
        label: onTap != null
            ? '${l10n.attachmentImagePreview}: $label'
            : '${l10n.markdownImageUnavailable}: $label',
        child: Material(
          key: ValueKey('markdown-image-inline-${widget.rawSrc}'),
          color: scheme.surfaceContainerHigh,
          shape: RoundedRectangleBorder(
            borderRadius: AppShapes.borderSmall,
            side: BorderSide(
              color: scheme.outlineVariant.withValues(alpha: 0.6),
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 240),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      onTap != null ? Symbols.image : Symbols.broken_image,
                      size: 16,
                      color: onTap != null
                          ? scheme.primary
                          : scheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.labelMedium
                            ?.copyWith(
                              color: onTap != null
                                  ? scheme.onSurface
                                  : scheme.onSurfaceVariant,
                            ),
                      ),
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

  Widget _buildStandaloneContent(
    BuildContext context,
    MarkdownImageTarget target,
    String label,
  ) {
    final scheme = Theme.of(context).colorScheme;
    final l10n = context.v2L10n;

    if (target is UnavailableMarkdownImage) {
      return _StandaloneFallbackCard(
        key: ValueKey('markdown-image-unavailable-${widget.rawSrc}'),
        icon: Symbols.broken_image,
        title: label,
        subtitle:
            target.reason == MarkdownImageUnavailableReason.noProjectAccess
            ? l10n.attachmentPreviewUnavailable
            : l10n.markdownImageUnavailable,
      );
    }

    final data = _data;
    if (data != null) {
      final bounds = imageDecodeBounds((
        width: data.width,
        height: data.height,
      ), maxDimension: _maxInlineDecodeDimension);
      return Semantics(
        button: true,
        image: true,
        label: '${l10n.attachmentImagePreview}: $label',
        child: Material(
          key: ValueKey('markdown-image-loaded-${widget.rawSrc}'),
          color: scheme.surfaceContainerHighest,
          shape: RoundedRectangleBorder(
            borderRadius: AppShapes.borderMedium,
            side: BorderSide(
              color: scheme.outlineVariant.withValues(alpha: 0.5),
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => _openLoadedLightbox(context, data, target),
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                minWidth: 96,
                maxWidth: _maxStandaloneWidth,
                minHeight: 72,
                maxHeight: _maxStandaloneHeight,
              ),
              child: Image.memory(
                data.bytes,
                cacheWidth: bounds.cacheWidth,
                cacheHeight: bounds.cacheHeight,
                fit: BoxFit.contain,
                errorBuilder: (_, _, _) => SizedBox(
                  width: 160,
                  height: 112,
                  child: Center(
                    child: Icon(
                      Symbols.broken_image,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    if (_loading) {
      return Semantics(
        label: label,
        child: Container(
          key: ValueKey('markdown-image-loading-${widget.rawSrc}'),
          width: 200,
          height: 120,
          decoration: BoxDecoration(
            color: scheme.surfaceContainerHighest,
            borderRadius: AppShapes.borderMedium,
            border: Border.all(
              color: scheme.outlineVariant.withValues(alpha: 0.4),
            ),
          ),
          alignment: Alignment.center,
          child: const AppIndeterminateRing(size: 20, strokeWidth: 2),
        ),
      );
    }

    // While a message is still streaming, wait for completion before fetching.
    if (!widget.autoLoadStandalone && _failure == null) {
      return _StandaloneFallbackCard(
        key: ValueKey('markdown-image-pending-${widget.rawSrc}'),
        icon: Symbols.image,
        title: label,
      );
    }

    final failure = _failure ?? MarkdownImageFailure.unavailable;
    final externalUri = target is ExternalMarkdownImage ? target.uri : null;
    final canRetry = _canFetch(target, _scope) && _retryable(failure);
    return _StandaloneFallbackCard(
      key: ValueKey('markdown-image-failed-${widget.rawSrc}'),
      icon: Symbols.broken_image,
      title: label,
      subtitle: _failureMessage(context, failure),
      onRetry: canRetry
          ? () => setState(() => _startLoad(forceReload: true))
          : null,
      onOpenExternal: externalUri == null
          ? null
          : () => unawaited(_openExternal(context, externalUri)),
    );
  }
}

class _StandaloneFallbackCard extends StatelessWidget {
  const _StandaloneFallbackCard({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.onRetry,
    this.onOpenExternal,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final VoidCallback? onRetry;
  final VoidCallback? onOpenExternal;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final l10n = context.v2L10n;
    return Material(
      color: scheme.surfaceContainerHigh,
      shape: RoundedRectangleBorder(
        borderRadius: AppShapes.borderMedium,
        side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.5)),
      ),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 360),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: 20, color: scheme.onSurfaceVariant),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelMedium,
                        ),
                        if (subtitle case final sub? when sub.isNotEmpty)
                          Text(
                            sub,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
              if (onRetry != null || onOpenExternal != null) ...[
                const SizedBox(height: 6),
                Wrap(
                  spacing: 4,
                  children: [
                    if (onRetry != null)
                      TextButton(
                        key: const ValueKey('markdown-image-retry'),
                        onPressed: onRetry,
                        child: Text(l10n.attachmentRetry),
                      ),
                    if (onOpenExternal != null)
                      TextButton(
                        key: const ValueKey('markdown-image-open-external'),
                        onPressed: onOpenExternal,
                        child: Text(l10n.markdownImageOpenExternal),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// One image of a gallery, as its Markdown wrote it.
typedef GalleryImage = ({String src, String? alt, String? title});

/// Opens [images] full screen at [index]. A swipe, the arrow keys or, on a
/// wide window, the side buttons go to the next one (#637).
Future<void> openMarkdownImageGallery(
  BuildContext context, {
  required List<GalleryImage> images,
  required int index,
  required ValueChanged<int> onChanged,
  void Function(String text, String href, String? title)? onOpenExternalHref,
}) {
  final scope = MarkdownImageScope.maybeOf(context);
  final items = [
    for (final image in images)
      if (classifyMarkdownImageSource(
            image.src,
            projectRoot: scope?.projectFiles?.root,
            folder: scope?.folder,
          )
          case final target)
        (
          target: target,
          title: _imageLabel(
            context,
            target,
            alt: image.alt,
            title: image.title,
          ),
          initialData: _peek(target, scope),
          onOpenExternal: target is ExternalMarkdownImage
              ? (context) => _openImageExternal(
                  context,
                  target.uri,
                  scope: scope,
                  alt: image.alt,
                  title: image.title,
                  onOpenExternalHref: onOpenExternalHref,
                )
              : null,
        ),
  ];
  return Navigator.of(context, rootNavigator: true).push<void>(
    MaterialPageRoute<void>(
      fullscreenDialog: true,
      builder: (_) => _MarkdownImageLightbox(
        images: items,
        initialIndex: index,
        scope: scope,
        onChanged: onChanged,
      ),
    ),
  );
}

String _imageLabel(
  BuildContext context,
  MarkdownImageTarget target, {
  String? alt,
  String? title,
}) {
  for (final text in [alt?.trim(), title?.trim(), target.fallbackLabel]) {
    if (text != null && text.isNotEmpty) return text;
  }
  return context.v2L10n.composerAttachImage;
}

Future<void> _openImageExternal(
  BuildContext context,
  Uri uri, {
  MarkdownImageScope? scope,
  String? alt,
  String? title,
  void Function(String text, String href, String? title)? onOpenExternalHref,
}) async {
  if (!context.mounted) return;
  final scopeOpener =
      MarkdownImageScope.maybeOf(context)?.onOpenExternal ??
      scope?.onOpenExternal;
  if (scopeOpener != null) return scopeOpener(uri);
  if (onOpenExternalHref != null) {
    return onOpenExternalHref(alt ?? '', uri.toString(), title);
  }
  await openExternalMarkdownLink(context, uri.toString());
}

typedef _LightboxImage = ({
  String title,
  MarkdownImageTarget target,
  MarkdownImageData? initialData,
  Future<void> Function(BuildContext context)? onOpenExternal,
});

/// Fullscreen lightbox for one image or a gallery. An image not loaded yet
/// loads when its page shows.
class _MarkdownImageLightbox extends StatefulWidget {
  const _MarkdownImageLightbox({
    required this.images,
    required this.scope,
    this.initialIndex = 0,
    this.onChanged,
  });

  final List<_LightboxImage> images;
  final MarkdownImageScope? scope;
  final int initialIndex;
  final ValueChanged<int>? onChanged;

  @override
  State<_MarkdownImageLightbox> createState() => _MarkdownImageLightboxState();
}

class _MarkdownImageLightboxState extends State<_MarkdownImageLightbox> {
  late int _index = widget.initialIndex;
  late final _pages = PageController(initialPage: _index);
  final _sizes = <int, int>{};

  /// The pages zoomed now. A zoomed image takes the drag, and so does a
  /// pinch from its second finger on.
  final _zoomed = <int>{};
  int _fingers = 0;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  void _move(int by) {
    final next = _index + by;
    if (next < 0 || next >= widget.images.length) return;
    unawaited(
      _pages.animateToPage(
        next,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
      ),
    );
  }

  void _touch(int by) {
    final before = _fingers > 1;
    _fingers = (_fingers + by).clamp(0, 10);
    if ((_fingers > 1) != before) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.v2L10n;
    final material = MaterialLocalizations.of(context);
    final images = widget.images;
    final image = images[_index];
    final size = _sizes[_index] ?? image.initialData?.bytes.length;
    final many = images.length > 1;
    final sides = many && MediaQuery.sizeOf(context).width >= 600;
    final right = Directionality.of(context) == TextDirection.ltr ? 1 : -1;
    final pages = Listener(
      onPointerDown: (_) => _touch(1),
      onPointerUp: (_) => _touch(-1),
      onPointerCancel: (_) => _touch(-1),
      child: PageView.builder(
        controller: _pages,
        physics: !many || _zoomed.contains(_index) || _fingers > 1
            ? const NeverScrollableScrollPhysics()
            : null,
        scrollBehavior: ScrollConfiguration.of(
          context,
        ).copyWith(dragDevices: PointerDeviceKind.values.toSet()),
        itemCount: images.length,
        onPageChanged: (index) {
          setState(() => _index = index);
          widget.onChanged?.call(index);
        },
        itemBuilder: (context, index) => _LightboxPage(
          key: ValueKey(index),
          image: images[index],
          scope: widget.scope,
          onLoaded: (size) => setState(() => _sizes[index] = size),
          onZoomChanged: (zoomed) => setState(
            () => zoomed ? _zoomed.add(index) : _zoomed.remove(index),
          ),
          // A page built again starts fitted.
          onGone: () => _zoomed.remove(index),
        ),
      ),
    );
    Widget side(int by, IconData icon, String tooltip) => PositionedDirectional(
      start: by < 0 ? 8 : null,
      end: by > 0 ? 8 : null,
      top: 0,
      bottom: 0,
      child: Center(
        child: IconButton.filledTonal(
          tooltip: tooltip,
          icon: Icon(icon),
          onPressed: () => _move(by),
        ),
      ),
    );
    return CallbackShortcuts(
      bindings: {
        if (many) ...{
          const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
              _move(-right),
          const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
              _move(right),
        },
      },
      child: ImageLightboxScaffold(
        key: const ValueKey('markdown-image-lightbox'),
        title: image.title,
        subtitle: [
          if (many) '${_index + 1}/${images.length}',
          if (size != null) formatAttachmentBytes(size),
        ].join(' · '),
        openExternalTooltip: l10n.markdownImageOpenExternal,
        onOpenExternal: image.onOpenExternal == null
            ? null
            : () => unawaited(image.onOpenExternal!(context)),
        // One tree at any width, so a resize keeps the page and its zoom.
        body: Stack(
          children: [
            Positioned.fill(child: pages),
            if (sides && _index > 0)
              side(
                -1,
                right > 0 ? Symbols.chevron_left : Symbols.chevron_right,
                material.previousPageTooltip,
              ),
            if (sides && _index < images.length - 1)
              side(
                1,
                right > 0 ? Symbols.chevron_right : Symbols.chevron_left,
                material.nextPageTooltip,
              ),
          ],
        ),
      ),
    );
  }
}

/// One image of the lightbox: its pixels, its loading or its failure.
class _LightboxPage extends StatefulWidget {
  const _LightboxPage({
    super.key,
    required this.image,
    required this.scope,
    required this.onLoaded,
    required this.onZoomChanged,
    required this.onGone,
  });

  final _LightboxImage image;
  final MarkdownImageScope? scope;
  final ValueChanged<int> onLoaded;
  final ValueChanged<bool> onZoomChanged;

  /// Called as the page leaves the tree; it must not rebuild anything.
  final VoidCallback onGone;

  @override
  State<_LightboxPage> createState() => _LightboxPageState();
}

class _LightboxPageState extends State<_LightboxPage> {
  MarkdownImageRead<MarkdownImageData>? _activeRead;
  MarkdownImageData? _data;
  MarkdownImageFailure? _failure;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _data =
        widget.image.initialData ?? _peek(widget.image.target, widget.scope);
    if (_data == null) {
      _startLoad(forceReload: false);
    }
  }

  @override
  void dispose() {
    widget.onGone();
    _activeRead?.cancel();
    _activeRead = null;
    super.dispose();
  }

  void _startLoad({required bool forceReload}) {
    final read = _beginLoad(
      widget.image.target,
      widget.scope,
      forceReload: forceReload,
    );
    if (read == null) {
      _failure = MarkdownImageFailure.unavailable;
      _loading = false;
      return;
    }
    _activeRead?.cancel();
    _activeRead = read;
    _failure = null;
    _loading = true;
    unawaited(
      read.result.then(
        (data) {
          if (!mounted || !identical(_activeRead, read)) return;
          setState(() {
            _activeRead = null;
            _loading = false;
            _failure = null;
            _data = data;
          });
          widget.onLoaded(data.bytes.length);
        },
        onError: (Object error) {
          if (!mounted || !identical(_activeRead, read)) return;
          final failure = error is MarkdownImageException
              ? error.failure
              : MarkdownImageFailure.unavailable;
          if (failure == MarkdownImageFailure.cancelled) return;
          setState(() {
            _activeRead = null;
            _loading = false;
            _failure = failure;
          });
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.v2L10n;
    final onOpenExternal = widget.image.onOpenExternal;
    return switch ((_data, _loading)) {
      (final ready?, _) => ImageBytesZoomView(
        bytes: ready.bytes,
        mimeType: ready.mimeType,
        probedDimensions: (width: ready.width, height: ready.height),
        onZoomChanged: widget.onZoomChanged,
      ),
      (null, true) => const Center(
        child: AppIndeterminateRing(size: 28, strokeWidth: 2.5),
      ),
      (null, false) => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Symbols.broken_image, color: Colors.white70, size: 48),
              const SizedBox(height: 12),
              Text(
                _failureMessage(
                  context,
                  _failure ?? MarkdownImageFailure.unavailable,
                ),
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white70),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                children: [
                  if (_canFetch(widget.image.target, widget.scope) &&
                      _retryable(_failure ?? MarkdownImageFailure.unavailable))
                    FilledButton.tonal(
                      key: const ValueKey('markdown-image-lightbox-retry'),
                      onPressed: () =>
                          setState(() => _startLoad(forceReload: true)),
                      child: Text(l10n.attachmentRetry),
                    ),
                  if (onOpenExternal != null)
                    OutlinedButton(
                      key: const ValueKey(
                        'markdown-image-lightbox-open-external',
                      ),
                      onPressed: () => unawaited(onOpenExternal(context)),
                      child: Text(l10n.markdownImageOpenExternal),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    };
  }
}

bool _canFetch(MarkdownImageTarget target, MarkdownImageScope? scope) {
  if (scope == null || scope.cache == null) return false;
  return switch (target) {
    LocalMarkdownImage() => scope.projectFiles != null,
    ExternalMarkdownImage() => scope.externalFetcher != null,
    UnavailableMarkdownImage() => false,
  };
}

MarkdownImageData? _peek(
  MarkdownImageTarget target,
  MarkdownImageScope? scope,
) {
  final cache = scope?.cache;
  if (cache == null) return null;
  return switch (target) {
    LocalMarkdownImage(:final relativePath) when scope?.projectFiles != null =>
      cache.peekLocal(scope!.projectFiles!, relativePath),
    ExternalMarkdownImage(:final fetchUri) => cache.peekExternal(fetchUri),
    _ => null,
  };
}

MarkdownImageRead<MarkdownImageData>? _beginLoad(
  MarkdownImageTarget target,
  MarkdownImageScope? scope, {
  required bool forceReload,
}) {
  final cache = scope?.cache;
  if (cache == null) return null;
  return switch (target) {
    LocalMarkdownImage(:final relativePath) when scope?.projectFiles != null =>
      cache.loadLocal(
        scope!.projectFiles!,
        relativePath,
        forceReload: forceReload,
      ),
    ExternalMarkdownImage(:final fetchUri)
        when scope?.externalFetcher != null =>
      cache.loadExternal(
        scope!.externalFetcher!,
        fetchUri,
        forceReload: forceReload,
      ),
    _ => null,
  };
}

bool _retryable(MarkdownImageFailure failure) => switch (failure) {
  MarkdownImageFailure.unsupported ||
  MarkdownImageFailure.tooLarge ||
  MarkdownImageFailure.tooManyPixels ||
  MarkdownImageFailure.invalidImage => false,
  _ => true,
};

String _failureMessage(BuildContext context, MarkdownImageFailure failure) {
  final l10n = context.v2L10n;
  return switch (failure) {
    MarkdownImageFailure.tooLarge => l10n.markdownImageTooLarge,
    MarkdownImageFailure.tooManyPixels => l10n.attachmentPreviewUnavailable,
    MarkdownImageFailure.unsupported ||
    MarkdownImageFailure.invalidImage => l10n.markdownImageUnavailable,
    _ => l10n.markdownImageLoadFailed,
  };
}
