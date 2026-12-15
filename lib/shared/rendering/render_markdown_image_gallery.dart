import 'dart:convert';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:markdown/markdown.dart' as md;

import 'markdown_image_source.dart';
import 'render_markdown_image.dart';

/// The element two or more images on consecutive lines become (#623).
const imageGalleryTag = 'cwImageGallery';

/// One image of a gallery, as its Markdown wrote it.
typedef GalleryImage = ({String src, String? alt, String? title});

/// An image alone on its line: `![alt](src)` or `![alt](src "title")`.
final _imageLine = RegExp(
  r'''^ {0,3}!\[([^\]]*)\]\(\s*<?([^\s>)]+)>?(?:\s+(?:"([^"]*)"|'([^']*)'))?\s*\)\s*$''',
);

GalleryImage? _image(String line) {
  final match = _imageLine.firstMatch(line);
  if (match == null) return null;
  final alt = match[1]!.trim();
  return (
    src: match[2]!,
    alt: alt.isEmpty ? null : alt,
    title: match[3] ?? match[4],
  );
}

/// Two or more images alone on consecutive lines, blank lines between them
/// allowed, in the same container, become one gallery (#623): a main image
/// and a strip of thumbnails. An image alone stays as it was.
class ImageGallerySyntax extends md.BlockSyntax {
  const ImageGallerySyntax();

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
    while (!parser.isDone) {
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
    return md.Element.empty(imageGalleryTag)
      ..attributes['images'] = jsonEncode([
        for (final image in images)
          {'src': image.src, 'alt': image.alt, 'title': image.title},
      ]);
  }
}

/// Builds a gallery from its element.
class ImageGalleryBuilder extends MarkdownElementBuilder {
  ImageGalleryBuilder({required this.autoLoad, this.onOpenExternalHref});

  final bool autoLoad;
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
    this.autoLoad = true,
    this.onOpenExternalHref,
  });

  final List<GalleryImage> images;
  final bool autoLoad;
  final void Function(String text, String href, String? title)?
  onOpenExternalHref;

  /// A thumbnail's edge.
  static const thumbnail = 64.0;

  @override
  State<MarkdownImageGallery> createState() => _MarkdownImageGalleryState();
}

class _MarkdownImageGalleryState extends State<MarkdownImageGallery> {
  /// The main image, by its source, so a group that grows keeps it.
  String? _chosen;

  int get _index {
    final index = widget.images.indexWhere((image) => image.src == _chosen);
    return index < 0 ? 0 : index;
  }

  void _choose(int index) {
    if (index < 0 || index >= widget.images.length) return;
    setState(() => _chosen = widget.images[index].src);
  }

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
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: MarkdownImageGallery.thumbnail,
              child: Center(
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  shrinkWrap: true,
                  primary: false,
                  itemCount: widget.images.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (context, i) {
                    final image = widget.images[i];
                    return MarkdownTimelineImage(
                      key: ValueKey('markdown-gallery-thumb-$i-${image.src}'),
                      rawSrc: image.src,
                      alt: image.alt,
                      title: image.title,
                      layout: MarkdownImageLayout.thumbnail,
                      autoLoadStandalone: widget.autoLoad,
                      onOpenExternalHref: widget.onOpenExternalHref,
                      selected: i == index,
                      onSelect: () => _choose(i),
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
