import 'dart:convert';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:provider/provider.dart';

import '../media/audio_file.dart';
import '../media/audio_playback.dart';
import '../sessions/session_project_files.dart';
import 'file_path_markdown.dart';
import 'markdown_audio_player.dart';
import 'markdown_image_scope.dart';
import 'markdown_image_source.dart';

final _audioHint = RegExp(
  '\\.(?:${audioFileExtensions.join('|')})(?![a-z0-9])',
  caseSensitive: false,
);

final _escaped = RegExp('%[0-9a-f]{2}|&[#a-z]', caseSensitive: false);

final _suffix = RegExp('[?#]');

/// Whether the words [text] of a link show an audio's own name or address.
bool _showsAudioName(String text) => _audioHint.hasMatch(text);

/// Whether [source] may name an audio at all, also one whose extension is
/// written in escapes, which spares the rest of the work for most messages.
bool mayNameAudio(String source) =>
    _showsAudioName(source) || _escaped.hasMatch(source);

final _entity = RegExp(r'&#?\w+;');

/// As [mayNameAudio] for one [line], without most of those that only hold
/// some other escape: what follows costs a parse, or holds a line back.
bool _namesAudioDecoded(String line) {
  if (_showsAudioName(line) || _entity.hasMatch(line)) return true;
  if (!line.contains('%')) return false;
  try {
    return _showsAudioName(Uri.decodeComponent(line));
  } on Object {
    return true;
  }
}

/// The words of a link worth a title: not an address or path.
String audioLinkLabel(String text) => _showsAudioName(text) ? '' : text;

/// Whether the destination [src] of a link or image is an audio by its
/// extension, as it reads once decoded and without query and fragment, and
/// whether or not it can be read or played here (#732).
bool namesAudio(String src) {
  // Any root serves to normalize a path.
  final target = classifyMarkdownImageSource(src, projectRoot: '/', folder: '');
  return switch (target) {
    ExternalMarkdownImage(:final uri) => isAudioFileName(uri.path),
    LocalMarkdownImage(:final relativePath) => isAudioFileName(relativePath),
    UnavailableMarkdownImage() => isAudioFileName(_decoded(src)),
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

/// What audio links may play where a Markdown body is (#732): files of the
/// project at [root], and web addresses when [external]. Null fields leave
/// their links as they are.
typedef MarkdownAudioAccess = ({String? root, String? folder, bool external});

/// The access below [context]; null where nothing plays.
MarkdownAudioAccess? markdownAudioAccessOf(BuildContext context) {
  final scope = MarkdownImageScope.maybeOf(context);
  final playback = context.read<AudioPlaybackPort?>();
  if (scope == null || playback == null || !playback.supported) return null;
  final root = scope.projectFiles?.root;
  final external = scope.externalFetcher is ExternalAudioFetcher;
  if (root == null && !external) return null;
  return (root: root, folder: scope.folder, external: external);
}

/// The audio that [src] names and [access] may play; null otherwise.
MarkdownImageTarget? markdownAudioTarget(
  String src,
  MarkdownAudioAccess access,
) {
  final target = classifyMarkdownImageSource(
    src,
    projectRoot: access.root,
    folder: access.folder,
  );
  return switch (target) {
    LocalMarkdownImage(:final relativePath)
        when isAudioFileName(relativePath) =>
      target,
    // A path's `?query` and `#fragment` are no part of its name, as in a
    // web address.
    LocalMarkdownImage() when src.contains(_suffix) => markdownAudioTarget(
      src.split(_suffix).first,
      access,
    ),
    ExternalMarkdownImage(:final uri)
        when access.external && isAudioFileName(uri.path) =>
      target,
    _ => null,
  };
}

/// The audio at the project path [path], as running text names it.
MarkdownImageTarget? markdownAudioPath(
  String path,
  MarkdownAudioAccess access,
) {
  final root = access.root;
  if (root == null || !isAudioFileName(path)) return null;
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

/// An audio image is a link, never a picture, which would be read by itself:
/// one that plays, or does what a link there does.
class AudioImageSyntax extends md.ImageSyntax {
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
    if (!namesAudio(src)) return image;
    final alt = image.attributes['alt']?.trim() ?? '';
    return md.Element.text('a', alt.isEmpty ? src : alt)
      ..attributes['href'] = src;
  }
}

/// [source], still arriving, without a last line of only dashes or equals
/// signs under an audio: it may yet be a list item or a heading's underline,
/// and guessing would take the player above away and bring it back.
String withoutOpenUnderline(String source) {
  final cut = source.lastIndexOf('\n');
  // Nothing is above the first line, nor in an empty one before it.
  if (cut <= 0 || !_openUnderline.hasMatch(source.substring(cut + 1))) {
    return source;
  }
  final above = source.lastIndexOf('\n', cut - 1) + 1;
  return _namesAudioDecoded(source.substring(above, cut))
      ? source.substring(0, cut + 1)
      : source;
}

final _openUnderline = RegExp(r'^[ \t>]*(?:-+|=+)[ \t]*$');

/// The audio lines one parse met.
class _Lines {
  int count = 0;
  final seen = <String, int>{};
}

/// An audio alone on its line, `![alt](a.mp3)`, `[text](a.mp3)` or a bare
/// address or path, becomes a player (#732); one underlined as a heading
/// stays a heading.
class AudioLineSyntax extends md.BlockSyntax {
  AudioLineSyntax(this.access);

  static const tag = 'cwAudio';
  static final _lines = Expando<_Lines>('audio lines');
  static final _underline = RegExp(r'^ {0,3}(?:=+|-+)[ \t]*$');

  static final _start = RegExp(r'^ {0,3}\S');

  final MarkdownAudioAccess access;

  /// The place among the audio lines of the one still being written, which
  /// stays as it is; null when all have ended.
  int? _open;

  /// Finds the audio line that [source], still arriving, ends in: the one
  /// that is there with the last line and not without it. Parsers of list
  /// items and quotes see only their own lines, so the whole source, parsed
  /// with [extensionSet], tells.
  void leaveUnfinished(String source, md.ExtensionSet extensionSet) {
    if (source.endsWith('\n') || source.endsWith('\r')) return;
    final last = source.lastIndexOf(RegExp('[\r\n]')) + 1;
    if (!_namesAudioDecoded(source.substring(last))) return;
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

  bool _plays(String path) => markdownAudioPath(path, access) != null;

  @override
  RegExp get pattern => _start;

  @override
  bool canParse(md.BlockParser parser) =>
      // Any line right under a table's rows is one of them.
      parser.currentSyntax is! md.TableSyntax &&
      _audio(parser.current.content) != null &&
      !_underline.hasMatch(parser.peek(1)?.content ?? '') &&
      (_open == null || (_lines[parser.document]?.count ?? 0) != _open);

  /// The one element of [nodes], out of any emphasis; null when there is more.
  static md.Element? _only(List<md.Node>? nodes) => switch (nodes) {
    [md.Element(tag: 'strong' || 'em', :final children)] => _only(children),
    [final md.Element node] => node,
    _ => null,
  };

  ({MarkdownImageTarget target, String label})? _audio(String line) {
    if (!mayNameAudio(line) || !_start.hasMatch(line)) return null;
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
          markdownAudioPath(attributes['path'] ?? '', access),
          '',
        ),
        'img' => (
          markdownAudioTarget(attributes['src'] ?? '', access),
          attributes['alt']?.trim() ?? '',
        ),
        // A linked picture stays a picture.
        'a' when text.isNotEmpty => (
          markdownAudioTarget(
            markdownLinkSource(text, attributes['href'] ?? ''),
            access,
          ),
          audioLinkLabel(text),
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
    final audio = _audio(parser.current.content)!;
    final lines = _lines[parser.document] ??= _Lines();
    lines.count++;
    parser.advance();
    final (kind, src) = switch (audio.target) {
      ExternalMarkdownImage(:final uri) => ('url', '$uri'),
      LocalMarkdownImage(:final relativePath) => ('path', relativePath),
      UnavailableMarkdownImage(:final rawSrc) => ('url', rawSrc),
    };
    // Counted among the lines of the same audio, so a line that becomes a
    // player before this one does not rename it.
    final place = lines.seen[src] = (lines.seen[src] ?? -1) + 1;
    return md.Element.empty(tag)
      ..attributes['place'] = '$place'
      ..attributes['label'] = audio.label
      ..attributes[kind] = src;
  }
}

/// Builds the player of an [AudioLineSyntax] line.
class AudioLineBuilder extends MarkdownElementBuilder {
  AudioLineBuilder({required this.owner});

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
    return MarkdownAudioPlayer(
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
