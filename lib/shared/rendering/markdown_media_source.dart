import 'dart:convert';

import 'package:flutter/foundation.dart' show setEquals;
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:provider/provider.dart';

import '../media/audio_file.dart';
import '../media/audio_playback.dart';
import '../media/video_file.dart';
import '../media/video_playback.dart';
import '../sessions/session_project_files.dart';
import 'file_path_markdown.dart';
import 'markdown_image_scope.dart';
import 'markdown_image_source.dart';
import 'markdown_media_player.dart';

final _mediaHint = RegExp(
  '\\.(?:${[...audioFileExtensions, ...videoFileExtensions].join('|')})'
  '(?![a-z0-9])',
  caseSensitive: false,
);

final _escaped = RegExp('%[0-9a-f]{2}|&[#a-z]', caseSensitive: false);

final _suffix = RegExp('[?#]');

/// Whether the words [text] of a link show the own name or address of an audio
/// or a video.
bool _showsMediaName(String text) => _mediaHint.hasMatch(text);

/// Whether [source] may name an audio or video at all, also one whose
/// extension is written in escapes, which spares the rest of the work for most messages.
bool mayNameMedia(String source) =>
    _showsMediaName(source) || _escaped.hasMatch(source);

final _entity = RegExp(r'&#?\w+;');

/// As [mayNameMedia] for one [line], without most of those that only hold
/// some other escape: what follows costs a parse, or holds a line back.
bool _namesMediaDecoded(String line) {
  if (_showsMediaName(line) || _entity.hasMatch(line)) return true;
  if (!line.contains('%')) return false;
  try {
    return _showsMediaName(Uri.decodeComponent(line));
  } on Object {
    return true;
  }
}

/// The words of a link worth a title: not an address or path.
String mediaLinkLabel(String text) => _showsMediaName(text) ? '' : text;

bool _isMediaName(String name) =>
    isAudioFileName(name) || isVideoFileName(name);

/// Whether the destination [src] of a link or image is an audio or a video by
/// its extension, as it reads once decoded and without query and fragment, and
/// whether or not it can be read or played here (#732, #736).
bool namesMedia(String src) {
  // Any root serves to normalize a path.
  final target = classifyMarkdownImageSource(src, projectRoot: '/', folder: '');
  return switch (target) {
    ExternalMarkdownImage(:final uri) => _isMediaName(uri.path),
    LocalMarkdownImage(:final relativePath) => _isMediaName(relativePath),
    UnavailableMarkdownImage() => _isMediaName(_decoded(src)),
  };
}

/// A path no root here can place, such as one that starts above its folder.
String _decoded(String src) {
  final path = src.split(_suffix).first.trim();
  try {
    return Uri.decodeComponent(path);
  } on Object {
    return path;
  }
}

/// What audio and video links do where a Markdown body is (#732, #736). What
/// has no player leaves its links as they are.
final class MarkdownMediaAccess {
  const MarkdownMediaAccess({
    this.root,
    this.folder,
    this.files = const {},
    this.links = const {},
    this.plays = const {},
  });

  /// The project whose files show players, and the folder of the document that
  /// names them.
  final String? root;
  final String? folder;

  /// The extensions that show a player: of the project's files, and of web
  /// addresses.
  final Set<String> files;
  final Set<String> links;

  /// Those that play here. A video whose format is not one of them shows a
  /// card that hands it to the device's own player.
  final Set<String> plays;

  bool playsHere(MarkdownImageTarget target) =>
      _has(plays, markdownMediaName(target));

  static bool _has(Set<String> extensions, String name) =>
      name.contains('.') && extensions.contains(fileExtension(name));

  @override
  bool operator ==(Object other) =>
      other is MarkdownMediaAccess &&
      other.root == root &&
      other.folder == folder &&
      setEquals(other.files, files) &&
      setEquals(other.links, links) &&
      setEquals(other.plays, plays);

  @override
  int get hashCode =>
      Object.hash(root, folder, files.length, links.length, plays.length);
}

/// The name by which [target] is an audio or a video.
String markdownMediaName(MarkdownImageTarget target) => switch (target) {
  ExternalMarkdownImage(:final uri) => uri.path,
  LocalMarkdownImage(:final relativePath) => relativePath,
  UnavailableMarkdownImage() => '',
};

/// The access below [context]; null where nothing plays.
MarkdownMediaAccess? markdownMediaAccessOf(BuildContext context) {
  final scope = MarkdownImageScope.maybeOf(context);
  if (scope == null) return null;
  final sounds = context.read<AudioPlaybackPort?>()?.supported ?? false
      ? audioFileExtensions
      : const <String>{};
  final port = context.read<VideoPlaybackPort?>();
  final videos = port?.extensions ?? const <String>{};
  final cards = port == null ? const <String>{} : videoFileExtensions;
  final root = scope.projectFiles?.root;
  final handsOver = FileLinkScope.maybeOf(context)?.handsOver ?? const {};
  final fetcher = scope.externalFetcher;
  final access = MarkdownMediaAccess(
    root: root,
    folder: scope.folder,
    files: root == null
        ? const {}
        : {...sounds, ...videos, ...cards.intersection(handsOver)},
    links: {
      if (fetcher is ExternalAudioFetcher) ...sounds,
      if (fetcher is ExternalVideoFetcher) ...cards,
    },
    plays: {...sounds, ...videos},
  );
  return access.files.isEmpty && access.links.isEmpty ? null : access;
}

/// The audio or video that [src] names and [access] shows; null otherwise.
MarkdownImageTarget? markdownMediaTarget(
  String src,
  MarkdownMediaAccess access,
) {
  final target = classifyMarkdownImageSource(
    src,
    projectRoot: access.root,
    folder: access.folder,
  );
  return switch (target) {
    LocalMarkdownImage(:final relativePath)
        when MarkdownMediaAccess._has(access.files, relativePath) =>
      target,
    // A path's `?query` and `#fragment` are no part of its name, as in a
    // web address.
    LocalMarkdownImage() when src.contains(_suffix) => markdownMediaTarget(
      src.split(_suffix).first,
      access,
    ),
    ExternalMarkdownImage(:final uri)
        when MarkdownMediaAccess._has(access.links, uri.path) =>
      target,
    _ => null,
  };
}

/// The audio or video at the project path [path], as running text names it.
MarkdownImageTarget? markdownMediaPath(
  String path,
  MarkdownMediaAccess access,
) {
  final root = access.root;
  if (root == null || !MarkdownMediaAccess._has(access.files, path)) {
    return null;
  }
  final file = projectTextPath(root, path, folder: access.folder);
  return file == null ? null : LocalMarkdownImage(file);
}

/// The address a link of [text] goes to. The parser encodes a bare address a
/// second time, so its own text is the true one.
String markdownLinkSource(String text, String href) {
  for (final bare in [text, 'http://$text']) {
    if (Uri.encodeFull(bare) == href) return bare;
  }
  return href;
}

/// An audio or video image is a link, never a picture, which would be read by itself:
/// one that plays, or does what a link there does.
class MediaImageSyntax extends md.ImageSyntax {
  @override
  md.Element createNode(
    String destination,
    String? title, {
    required List<md.Node> Function() getChildren,
  }) {
    final image = super.createNode(
      destination,
      title,
      getChildren: getChildren,
    );
    final src = image.attributes['src'] ?? '';
    if (!namesMedia(src)) return image;
    final alt = image.attributes['alt']?.trim() ?? '';
    return md.Element.text('a', alt.isEmpty ? src : alt)
      ..attributes['href'] = src;
  }
}

/// [source], still arriving, without a last line of only dashes or equals
/// signs under an audio or video: it may yet be a list item or a heading's underline,
/// and guessing would take the player above away and bring it back.
String withoutOpenUnderline(String source) {
  final cut = source.lastIndexOf('\n');
  // Nothing is above the first line, nor in an empty one before it.
  if (cut <= 0 || !_openUnderline.hasMatch(source.substring(cut + 1))) {
    return source;
  }
  final above = source.lastIndexOf('\n', cut - 1) + 1;
  return _namesMediaDecoded(source.substring(above, cut))
      ? source.substring(0, cut + 1)
      : source;
}

final _openUnderline = RegExp(r'^[ \t>]*(?:-+|=+)[ \t]*$');

/// The audio and video lines one parse met.
class _Lines {
  int count = 0;
  final seen = <String, int>{};
}

/// An audio or video alone on its line, `![alt](a.mp3)`, `[text](a.mp4)` or a
/// bare address or path, becomes a player (#732, #736); one underlined as a
/// heading stays a heading.
class MediaLineSyntax extends md.BlockSyntax {
  MediaLineSyntax(this.access);

  static const tag = 'cwMedia';
  static final _lines = Expando<_Lines>('media lines');
  static final _underline = RegExp(r'^ {0,3}(?:=+|-+)[ \t]*$');

  static final _start = RegExp(r'^ {0,3}\S');

  final MarkdownMediaAccess access;

  /// The place among the media lines of the one still being written, which
  /// stays as it is; null when all have ended.
  int? _open;

  /// Finds the media line that [source], still arriving, ends in: the one
  /// that is there with the last line and not without it. Parsers of list
  /// items and quotes see only their own lines, so the whole source, parsed
  /// with [extensionSet], tells.
  void leaveUnfinished(String source, md.ExtensionSet extensionSet) {
    if (source.endsWith('\n') || source.endsWith('\r')) return;
    final last = source.lastIndexOf(RegExp('[\r\n]')) + 1;
    if (!_namesMediaDecoded(source.substring(last))) return;
    int count(String text) {
      final document = md.Document(
        extensionSet: extensionSet,
        encodeHtml: false,
      )..parseLines(const LineSplitter().convert(text));
      return _lines[document]?.count ?? 0;
    }

    final all = count(source);
    if (all > 0 && all > count(source.substring(0, last))) _open = all - 1;
  }

  /// What a line alone parses as, with the paths the text itself links.
  late final _inline = md.ExtensionSet(const [], [
    InlineFilePathSyntax(canOpen: _plays),
    FilePathSyntax(canOpen: _plays),
    ...md.ExtensionSet.gitHubFlavored.inlineSyntaxes,
  ]);

  bool _plays(String path) => markdownMediaPath(path, access) != null;

  @override
  RegExp get pattern => _start;

  @override
  bool canParse(md.BlockParser parser) =>
      // Any line right under a table's rows is one of them.
      parser.currentSyntax is! md.TableSyntax &&
      _media(parser.current.content) != null &&
      !_underline.hasMatch(parser.peek(1)?.content ?? '') &&
      (_open == null || (_lines[parser.document]?.count ?? 0) != _open);

  /// The one element of [nodes], out of any emphasis; null when there is more.
  static md.Element? _only(List<md.Node>? nodes) => switch (nodes) {
    [md.Element(tag: 'strong' || 'em', :final children)] => _only(children),
    [final md.Element node] => node,
    _ => null,
  };

  ({MarkdownImageTarget target, String label})? _media(String line) {
    if (!mayNameMedia(line) || !_start.hasMatch(line)) return null;
    final node = _only(
      md.Document(
        extensionSet: _inline,
        encodeHtml: false,
      ).parseInline(line.trim()),
    );
    if (node != null) {
      final text = node.textContent.trim();
      final attributes = node.attributes;
      final (target, label) = switch (node.tag) {
        'filepath' when (attributes['line'] ?? '').isEmpty => (
          markdownMediaPath(attributes['path'] ?? '', access),
          '',
        ),
        'img' => (
          markdownMediaTarget(attributes['src'] ?? '', access),
          attributes['alt']?.trim() ?? '',
        ),
        // A linked picture stays a picture.
        'a' when text.isNotEmpty => (
          markdownMediaTarget(
            markdownLinkSource(text, attributes['href'] ?? ''),
            access,
          ),
          mediaLinkLabel(text),
        ),
        _ => (null, ''),
      };
      if (target == null) return null;
      final title = attributes['title']?.trim() ?? '';
      return (target: target, label: label.isEmpty ? title : label);
    }
    return null;
  }

  @override
  md.Node? parse(md.BlockParser parser) {
    final media = _media(parser.current.content)!;
    final lines = _lines[parser.document] ??= _Lines();
    lines.count++;
    parser.advance();
    final (kind, src) = switch (media.target) {
      ExternalMarkdownImage(:final uri) => ('url', '$uri'),
      LocalMarkdownImage(:final relativePath) => ('path', relativePath),
      UnavailableMarkdownImage(:final rawSrc) => ('url', rawSrc),
    };
    // Counted among the lines of the same source, so a line that becomes a
    // player before this one does not rename it.
    final place = lines.seen[src] = (lines.seen[src] ?? -1) + 1;
    return md.Element.empty(tag)
      ..attributes['place'] = '$place'
      ..attributes['label'] = media.label
      ..attributes[kind] = src;
  }
}

/// Builds the player of an [MediaLineSyntax] line.
class MediaLineBuilder extends MarkdownElementBuilder {
  MediaLineBuilder({required this.owner});

  /// The body the players are in, the same when it is built anew.
  final Object owner;

  @override
  bool isBlockElement() => true;

  @override
  Widget? visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) {
    final attributes = element.attributes;
    final path = attributes['path'];
    final place = int.parse(attributes['place'] ?? '0');
    return MarkdownMediaPlayer(
      key: ValueKey((owner, path ?? attributes['url'], place)),
      owner: owner,
      place: place,
      target: path != null
          ? LocalMarkdownImage(path)
          : ExternalMarkdownImage(Uri.parse(attributes['url'] ?? '')),
      label: attributes['label'] ?? '',
    );
  }
}
