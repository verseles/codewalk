import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:markdown/markdown.dart' as md;

import 'markdown_audio_source.dart';
import 'markdown_image_source.dart';
import 'render_markdown_image.dart';

/// The element two or more images on consecutive lines become (#623).
const imageGalleryTag = 'cwImageGallery';

/// An image alone on its line: `![alt](src)` or `![alt](src "title")`.
final _imageLine = RegExp(r'^ {0,3}!\[[^\n]*\)\s*$');

/// The image [line] holds alone, as the Markdown parser itself reads it:
/// the quick pattern only spares the parser the lines that cannot be one.
GalleryImage? _image(String line) {
  if (!_imageLine.hasMatch(line)) return null;
  final nodes = md.Document(encodeHtml: false).parseInline(line.trim());
  if (nodes case [md.Element(tag: 'img', :final attributes)]) {
    final src = attributes['src'];
    // An audio is no picture of a gallery (#732).
    if (src == null || src.isEmpty || namesAudio(src)) return null;
    final alt = attributes['alt']?.trim();
    return (
      src: src,
      alt: alt == null || alt.isEmpty ? null : alt,
      title: attributes['title'],
    );
  }
  return null;
}

/// The most images one gallery holds; more start another one.
const _maxGallery = 30;

/// Two or more images alone on consecutive lines, blank lines between them
/// allowed, in the same container, become one gallery (#623): a main image
/// and a strip of thumbnails. An image alone stays as it was.
class ImageGallerySyntax extends md.BlockSyntax {
  const ImageGallerySyntax();

  static final _places = Expando<int>('gallery places');

  @override
  RegExp get pattern => _imageLine;

  @override
  bool canParse(md.BlockParser parser) {
    if (_image(parser.current.content) == null) return false;
    for (var i = 1; i <= 50; i++) {
      final line = parser.peek(i);
      if (line == null) return false;
      if (line.content.trim().isEmpty) continue;
      return _image(line.content) != null;
    }
    return false;
  }

  @override
  md.Node? parse(md.BlockParser parser) {
    final images = <GalleryImage>[];
    while (!parser.isDone && images.length < _maxGallery) {
      final image = _image(parser.current.content);
      if (image != null) {
        images.add(image);
        parser.advance();
        continue;
      }
      // Blank lines stay inside only when another image follows them.
      if (parser.current.content.trim().isNotEmpty) break;
      var next = 1;
      while (parser.peek(next)?.content.trim().isEmpty ?? false) {
        next++;
      }
      final after = parser.peek(next);
      if (after == null || _image(after.content) == null) break;
      for (var i = 0; i < next; i++) {
        parser.advance();
      }
    }
    // Numbered per parse, so a body parsed again (a theme change) gives
    // each gallery the same place and it keeps its choice.
    final place = _places[parser.document] ?? 0;
    _places[parser.document] = place + 1;
    return md.Element.empty(imageGalleryTag)
      ..attributes['place'] = '$place'
      ..attributes['images'] = jsonEncode([
        for (final image in images)
          {'src': image.src, 'alt': image.alt, 'title': image.title},
      ]);
  }
}

/// Builds a gallery from its element.
class ImageGalleryBuilder extends MarkdownElementBuilder {
  ImageGalleryBuilder({
    required this.autoLoad,
    this.onOpenExternalHref,
    this.partId = '',
  });

  final bool autoLoad;

  /// The message part, so each gallery keeps its own choice.
  final String partId;
  final void Function(String text, String href, String? title)?
  onOpenExternalHref;

  @override
  bool isBlockElement() => true;

  @override
  Widget? visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) {
    final raw = jsonDecode(element.attributes['images'] ?? '[]');
    final images = <GalleryImage>[
      if (raw is List)
        for (final entry in raw)
          if (entry case {'src': final String src})
            (
              src: src,
              alt: entry['alt'] as String?,
              title: entry['title'] as String?,
            ),
    ];
    if (images.isEmpty) return null;
    return MarkdownImageGallery(
      storageId: '$partId#${element.attributes['place'] ?? ''}',
      images: images,
      autoLoad: autoLoad,
      onOpenExternalHref: onOpenExternalHref,
    );
  }
}

/// A main image above a strip of thumbnails (#623). A tap on a thumbnail
/// makes it the main one; a tap on the main image, or a double tap on a
/// thumbnail, opens it full screen. The chosen image stays while the group
/// grows during streaming. On a keyboard, the arrows move the choice.
class MarkdownImageGallery extends StatefulWidget {
  const MarkdownImageGallery({
    super.key,
    required this.images,
    this.storageId = '',
    this.autoLoad = true,
    this.onOpenExternalHref,
  });

  final List<GalleryImage> images;

  /// The message part and the gallery's place in it.
  final String storageId;
  final bool autoLoad;
  final void Function(String text, String href, String? title)?
  onOpenExternalHref;

  /// A thumbnail's edge.
  static const thumbnail = 64.0;

  @override
  State<MarkdownImageGallery> createState() => _MarkdownImageGalleryState();
}

class _MarkdownImageGalleryState extends State<MarkdownImageGallery> {
  /// The main image, by its place: a group that grows keeps it, and so does
  /// the body built again when the answer completes (kept in the page's
  /// storage under the message part and the gallery's place in it).
  int _chosen = 0;
  final _strip = ScrollController();

  Object get _storageKey => ('markdown-gallery', widget.storageId);

  void _restore() {
    final kept = PageStorage.maybeOf(
      context,
    )?.readState(context, identifier: _storageKey);
    _chosen = kept is int ? kept : 0;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _restore();
  }

  @override
  void didUpdateWidget(MarkdownImageGallery old) {
    super.didUpdateWidget(old);
    if (old.storageId != widget.storageId) _restore();
  }

  @override
  void dispose() {
    _strip.dispose();
    super.dispose();
  }

  int get _index => _chosen < widget.images.length ? _chosen : 0;

  void _choose(int index) {
    if (index < 0 || index >= widget.images.length) return;
    setState(() => _chosen = index);
    PageStorage.maybeOf(
      context,
    )?.writeState(context, index, identifier: _storageKey);
    // The chosen thumbnail scrolls into view, as the arrows can move past.
    if (_strip.hasClients) {
      final position = _strip.position;
      const step = MarkdownImageGallery.thumbnail + 8;
      final target =
          index * step -
          (position.viewportDimension - MarkdownImageGallery.thumbnail) / 2;
      unawaited(
        _strip.animateTo(
          target.clamp(0.0, position.maxScrollExtent),
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
        ),
      );
    }
  }

  /// The image a swipe leaves full screen on is the main one on return.
  void _openFullscreen(int index) => unawaited(
    openMarkdownImageGallery(
      context,
      images: widget.images,
      index: index,
      onOpenExternalHref: widget.onOpenExternalHref,
      onChanged: (index) {
        if (mounted) _choose(index);
      },
    ),
  );

  @override
  Widget build(BuildContext context) {
    final index = _index;
    final main = widget.images[index];
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
            _choose(index - 1),
        const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
            _choose(index + 1),
      },
      child: Focus(
        child: Column(
          key: const ValueKey('markdown-image-gallery'),
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: MarkdownTimelineImage(
                key: ValueKey('markdown-gallery-main-${main.src}'),
                rawSrc: main.src,
                alt: main.alt,
                title: main.title,
                layout: MarkdownImageLayout.standalone,
                autoLoadStandalone: widget.autoLoad,
                onOpenExternalHref: widget.onOpenExternalHref,
                onOpenFullscreen: () => _openFullscreen(index),
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: MarkdownImageGallery.thumbnail,
              // As wide as the thumbnails, centered; a longer strip scrolls
              // and builds, so loads, only what shows.
              child: LayoutBuilder(
                builder: (context, constraints) => Center(
                  child: SizedBox(
                    width: math.min(
                      widget.images.length *
                              (MarkdownImageGallery.thumbnail + 8) -
                          8,
                      constraints.maxWidth,
                    ),
                    child: ListView.separated(
                      controller: _strip,
                      scrollDirection: Axis.horizontal,
                      primary: false,
                      itemCount: widget.images.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 8),
                      itemBuilder: (context, i) {
                        final image = widget.images[i];
                        return MarkdownTimelineImage(
                          key: ValueKey(
                            'markdown-gallery-thumb-$i-${image.src}',
                          ),
                          rawSrc: image.src,
                          alt: image.alt,
                          title: image.title,
                          layout: MarkdownImageLayout.thumbnail,
                          autoLoadStandalone: widget.autoLoad,
                          onOpenExternalHref: widget.onOpenExternalHref,
                          selected: i == index,
                          onSelect: () => _choose(i),
                          onOpenFullscreen: () => _openFullscreen(i),
                        );
                      },
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
