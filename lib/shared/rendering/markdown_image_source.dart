import 'dart:convert';

import 'package:markdown/markdown.dart' as md;

import '../sessions/session_project_files.dart';

/// Maximum byte size accepted for a Markdown timeline image (8 MiB, #561).
const maxMarkdownImageBytes = 8 * 1024 * 1024;

/// Maximum decoded pixel area accepted for a Markdown timeline image (25 MP).
const maxMarkdownImagePixels = 25000000;

/// How a Markdown image sits inside its surrounding block (#561).
enum MarkdownImageLayout {
  /// Alone on its own line (own paragraph, or bounded by line breaks);
  /// loads directly in the timeline and expands to fullscreen on tap.
  standalone,

  /// Shares a line with text, links, headings, tables, or sibling images;
  /// renders as a compact chip that loads and expands on tap.
  inline,

  /// One of a gallery's thumbnails (#623): a small square that loads like a
  /// standalone image and decodes small; a tap chooses it, a double tap
  /// opens it full screen.
  thumbnail,
}

/// Why a Markdown image destination cannot be fetched.
enum MarkdownImageUnavailableReason {
  /// A project-local path in a context without project file access.
  noProjectAccess,

  /// A local path or `file:` URI that escapes the session's project root.
  outsideProject,

  /// A disallowed or unsupported scheme (`data:`, `javascript:`, `file://host`,
  /// unknown schemes, or embedded URL credentials).
  unsupportedScheme,

  /// Empty or syntactically invalid destination.
  invalidUrl,
}

/// Classified destination of a GFM `<img>` element (#561).
sealed class MarkdownImageTarget {
  const MarkdownImageTarget();

  /// Short human-readable fallback label when alt text is missing.
  String get fallbackLabel;
}

/// An uncredentialed external `http`/`https` image URL.
final class ExternalMarkdownImage extends MarkdownImageTarget {
  const ExternalMarkdownImage(this.uri);

  final Uri uri;

  /// URI sent over the wire (without fragment, which never leaves the client).
  Uri get fetchUri => uri.hasFragment ? uri.removeFragment() : uri;

  @override
  String get fallbackLabel => uri.host;
}

/// A project-relative file inside the session's root, read via `ProjectFiles`.
final class LocalMarkdownImage extends MarkdownImageTarget {
  const LocalMarkdownImage(this.relativePath);

  final String relativePath;

  @override
  String get fallbackLabel {
    final slash = relativePath.lastIndexOf('/');
    return slash >= 0 && slash + 1 < relativePath.length
        ? relativePath.substring(slash + 1)
        : relativePath;
  }
}

/// A destination that will never trigger network or server file reads.
final class UnavailableMarkdownImage extends MarkdownImageTarget {
  const UnavailableMarkdownImage(this.rawSrc, {required this.reason});

  final String rawSrc;
  final MarkdownImageUnavailableReason reason;

  @override
  String get fallbackLabel => rawSrc.trim();
}

final _explicitSchemePattern = RegExp('^[a-zA-Z][a-zA-Z0-9+.-]*:');
final _windowsDrivePattern = RegExp(r'^[a-zA-Z]:[\\/]');
final _percentRunPattern = RegExp('(?:%[0-9A-Fa-f]{2})+');

bool _hasControlChars(String value) =>
    value.codeUnits.any((unit) => unit < 0x20 || unit == 0x7f);

/// Decodes valid percent-escapes while preserving literal `%` characters
/// (for example `charts/100%-done.png`) and invalid UTF-8 byte escapes (for
/// example `%FF`). Valid escapes such as `%2e` or `%2f` still decode before
/// confinement checks run.
String _decodePercentBestEffort(String value) {
  if (!value.contains('%')) return value;
  try {
    return Uri.decodeComponent(value);
  } on Object catch (error) {
    if (error is! ArgumentError && error is! FormatException) rethrow;
    return value.replaceAllMapped(_percentRunPattern, (match) {
      final segment = match[0]!;
      try {
        return Uri.decodeComponent(segment);
      } on Object catch (inner) {
        if (inner is! ArgumentError && inner is! FormatException) rethrow;
        return segment;
      }
    });
  }
}

/// Classifies a Markdown image `src` into external, project-local, or
/// unavailable without performing any I/O (#561). With a [folder], the one of
/// the document that names it (#689), a relative source starts there and
/// loses its `?query` and `#fragment`.
MarkdownImageTarget classifyMarkdownImageSource(
  String rawSrc, {
  String? projectRoot,
  String? folder,
}) {
  var trimmed = rawSrc.trim();
  if (trimmed.isEmpty || _hasControlChars(trimmed)) {
    return UnavailableMarkdownImage(
      rawSrc,
      reason: MarkdownImageUnavailableReason.invalidUrl,
    );
  }

  // Scheme-relative `//host/path` upgrades to https (matching link opener).
  if (trimmed.startsWith('//')) {
    return _classifyHttpUri(rawSrc, 'https:$trimmed');
  }

  final windowsRoot = projectRoot != null && !projectRoot.startsWith('/');

  // Check for explicit schemes, making room for Windows drive letters like
  // `C:\repo\a.png` when the session's project root is a Windows path.
  if (_explicitSchemePattern.hasMatch(trimmed) &&
      !(windowsRoot && _windowsDrivePattern.hasMatch(trimmed))) {
    final colon = trimmed.indexOf(':');
    final scheme = trimmed.substring(0, colon).toLowerCase();
    if (scheme == 'http' || scheme == 'https') {
      return _classifyHttpUri(rawSrc, trimmed);
    }
    if (scheme == 'file') {
      return _classifyFileUri(rawSrc, trimmed, projectRoot: projectRoot);
    }
    // `data:`, `javascript:`, `blob:`, `ftp:`, `mailto:`, Windows drive on a
    // POSIX root, or any unknown scheme stays unavailable.
    return UnavailableMarkdownImage(
      rawSrc,
      reason: MarkdownImageUnavailableReason.unsupportedScheme,
    );
  }

  // Fragment-only or query-only strings are never project paths.
  if (trimmed.startsWith('#') || trimmed.startsWith('?')) {
    return UnavailableMarkdownImage(
      rawSrc,
      reason: MarkdownImageUnavailableReason.invalidUrl,
    );
  }

  if (folder != null) trimmed = trimmed.split(RegExp('[?#]')).first;
  final decoded = _decodePercentBestEffort(trimmed);
  if (decoded.isEmpty || _hasControlChars(decoded)) {
    return UnavailableMarkdownImage(
      rawSrc,
      reason: MarkdownImageUnavailableReason.invalidUrl,
    );
  }

  if (projectRoot == null || projectRoot.isEmpty) {
    return UnavailableMarkdownImage(
      rawSrc,
      reason: MarkdownImageUnavailableReason.noProjectAccess,
    );
  }

  final relative = projectRelativePath(projectRoot, decoded, folder: folder);
  if (relative == null) {
    return UnavailableMarkdownImage(
      rawSrc,
      reason: MarkdownImageUnavailableReason.outsideProject,
    );
  }
  return LocalMarkdownImage(relative);
}

MarkdownImageTarget _classifyHttpUri(String rawSrc, String normalized) {
  final uri = Uri.tryParse(normalized);
  if (uri == null ||
      !uri.hasScheme ||
      !uri.hasAuthority ||
      uri.host.trim().isEmpty) {
    return UnavailableMarkdownImage(
      rawSrc,
      reason: MarkdownImageUnavailableReason.invalidUrl,
    );
  }
  if (uri.userInfo.isNotEmpty) {
    return UnavailableMarkdownImage(
      rawSrc,
      reason: MarkdownImageUnavailableReason.unsupportedScheme,
    );
  }
  return ExternalMarkdownImage(uri);
}

MarkdownImageTarget _classifyFileUri(
  String rawSrc,
  String trimmed, {
  required String? projectRoot,
}) {
  final uri = Uri.tryParse(trimmed);
  if (uri == null || !uri.isScheme('file')) {
    return UnavailableMarkdownImage(
      rawSrc,
      reason: MarkdownImageUnavailableReason.invalidUrl,
    );
  }
  // Reject `file://host/...` (including `file://localhost/...`), queries, and
  // fragments; only bare `file:///...` inside the project root is accepted.
  if (uri.host.isNotEmpty || uri.hasQuery || uri.hasFragment) {
    return UnavailableMarkdownImage(
      rawSrc,
      reason: MarkdownImageUnavailableReason.unsupportedScheme,
    );
  }
  if (projectRoot == null || projectRoot.isEmpty) {
    return UnavailableMarkdownImage(
      rawSrc,
      reason: MarkdownImageUnavailableReason.noProjectAccess,
    );
  }
  final windows = !projectRoot.startsWith('/');
  final String filePath;
  try {
    filePath = uri.toFilePath(windows: windows);
  } on Object {
    return UnavailableMarkdownImage(
      rawSrc,
      reason: MarkdownImageUnavailableReason.invalidUrl,
    );
  }
  if (filePath.isEmpty || _hasControlChars(filePath)) {
    return UnavailableMarkdownImage(
      rawSrc,
      reason: MarkdownImageUnavailableReason.invalidUrl,
    );
  }
  final relative = projectRelativePath(projectRoot, filePath);
  if (relative == null) {
    return UnavailableMarkdownImage(
      rawSrc,
      reason: MarkdownImageUnavailableReason.outsideProject,
    );
  }
  return LocalMarkdownImage(relative);
}

const _standaloneContainers = {'p', 'li', 'blockquote'};

/// For every `<img>` element of [source] parsed with [extensionSet], in
/// document order, whether it sits alone on its own line ([standalone]) or
/// inline with other content ([inline]).
List<MarkdownImageLayout> markdownImageLayouts(
  String source,
  md.ExtensionSet extensionSet,
) {
  if (!source.contains('![')) return const [];
  final nodes = md.Document(
    extensionSet: extensionSet,
    encodeHtml: false,
  ).parseLines(const LineSplitter().convert(source));
  final layouts = <MarkdownImageLayout>[];

  void visit(List<md.Node>? children, String? parentTag) {
    if (children == null) return;
    final containerAllowsStandalone =
        parentTag != null && _standaloneContainers.contains(parentTag);
    for (var i = 0; i < children.length; i++) {
      final node = children[i];
      if (node is! md.Element) continue;
      if (node.tag == 'img') {
        final standalone =
            containerAllowsStandalone &&
            _precededByLineStart(children, i) &&
            _followedByLineEnd(children, i);
        layouts.add(
          standalone
              ? MarkdownImageLayout.standalone
              : MarkdownImageLayout.inline,
        );
      } else {
        visit(node.children, node.tag);
      }
    }
  }

  visit(nodes, null);
  return layouts;
}

/// Whether the last block of [nodes] ends with a standalone `<img>` element
/// (used so trailing turn stats sit cleanly on a line below it).
bool endsWithStandaloneImage(List<md.Node> nodes) {
  if (nodes.isEmpty) return false;
  var current = nodes.last;
  while (current is md.Element) {
    // A gallery is a block of images of its own (#623).
    if (current.tag == 'cwImageGallery') return true;
    final children = current.children;
    if (children == null || children.isEmpty) return false;
    var index = children.length - 1;
    while (index >= 0 &&
        children[index] is md.Text &&
        children[index].textContent.trim().isEmpty) {
      index--;
    }
    if (index < 0) return false;
    final tail = children[index];
    if (tail is md.Element && tail.tag == 'img') {
      return _standaloneContainers.contains(current.tag) &&
          _precededByLineStart(children, index) &&
          _followedByLineEnd(children, index);
    }
    if (tail is md.Element &&
        const {'blockquote', 'ul', 'ol', 'li', 'p'}.contains(tail.tag)) {
      current = tail;
      continue;
    }
    return false;
  }
  return false;
}

bool _precededByLineStart(List<md.Node> siblings, int index) {
  for (var i = index - 1; i >= 0; i--) {
    final sibling = siblings[i];
    if (sibling is md.Element && sibling.tag == 'br') return true;
    if (sibling is md.Text) {
      final trimmedRight = sibling.textContent.replaceFirst(
        RegExp(r'[ \t]+$'),
        '',
      );
      if (trimmedRight.isEmpty) continue;
      return trimmedRight.endsWith('\n');
    }
    return false;
  }
  return true;
}

bool _followedByLineEnd(List<md.Node> siblings, int index) {
  for (var i = index + 1; i < siblings.length; i++) {
    final sibling = siblings[i];
    if (sibling is md.Element && sibling.tag == 'br') return true;
    if (sibling is md.Text) {
      final trimmedLeft = sibling.textContent.replaceFirst(
        RegExp(r'^[ \t]+'),
        '',
      );
      if (trimmedLeft.isEmpty) continue;
      return trimmedLeft.startsWith('\n');
    }
    return false;
  }
  return true;
}
