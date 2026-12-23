import 'dart:convert';
import 'dart:typed_data';

/// How a project file shows in the viewer (#289) or micro editor (#290).
enum ProjectFileTextKind { text, empty, binary, unknownEncoding }

/// Line-ending convention preserved when saving an edited file (#290).
enum ProjectFileLineEnding {
  lf,
  crlf,
  cr;

  String get separator => switch (this) {
    ProjectFileLineEnding.lf => '\n',
    ProjectFileLineEnding.crlf => '\r\n',
    ProjectFileLineEnding.cr => '\r',
  };
}

/// A project file decoded for reading (and editing when within [maxEditableBytes]):
/// viewer text holds at most [maxLines] lines of at most [maxLineLength]
/// characters each; [truncated] says so when cut.
final class ProjectFileText {
  ProjectFileText._(
    this.kind, {
    this.text = '',
    this.editableText = '',
    this.lineCount = 0,
    this.truncated = false,
    this.language,
    this.originalByteLength = 0,
    this.hasBom = false,
    this.lineEnding = ProjectFileLineEnding.lf,
    Uint8List? rawBytes,
  }) : rawBytes = rawBytes == null ? null : Uint8List.fromList(rawBytes);

  /// Decodes [bytes] of the file named [path]: strict UTF-8 (a BOM is noted
  /// and stripped for display); bytes with NUL or a known binary signature are
  /// binary, anything else that does not decode has an unknown encoding.
  factory ProjectFileText.decode(String path, Uint8List bytes) {
    final language = projectFileLanguage(path);
    if (bytes.isEmpty) {
      return ProjectFileText._(
        ProjectFileTextKind.empty,
        language: language,
        originalByteLength: 0,
        rawBytes: Uint8List(0),
      );
    }
    if (_binary(bytes)) {
      return ProjectFileText._(
        ProjectFileTextKind.binary,
        originalByteLength: bytes.length,
      );
    }
    var start = 0;
    var hasBom = false;
    if (bytes.length >= 3 &&
        bytes[0] == 0xef &&
        bytes[1] == 0xbb &&
        bytes[2] == 0xbf) {
      start = 3;
      hasBom = true;
    }
    final String decoded;
    try {
      decoded = utf8.decode(Uint8List.sublistView(bytes, start));
    } on FormatException {
      return ProjectFileText._(
        ProjectFileTextKind.unknownEncoding,
        originalByteLength: bytes.length,
      );
    }
    if (decoded.isEmpty) {
      return ProjectFileText._(
        ProjectFileTextKind.empty,
        language: language,
        originalByteLength: bytes.length,
        hasBom: hasBom,
        rawBytes: bytes.length <= maxEditableBytes ? bytes : null,
      );
    }
    final lineEnding = detectProjectFileLineEnding(decoded);
    final normalized = decoded.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    final lines = const LineSplitter().convert(decoded);
    var truncated = lines.length > maxLines;
    final kept = <String>[];
    for (final line in lines.take(maxLines)) {
      if (line.length > maxLineLength) {
        truncated = true;
        // Never keep half of a surrogate pair: a lone one cannot be drawn.
        final high = (line.codeUnitAt(maxLineLength - 1) & 0xFC00) == 0xD800;
        kept.add(line.substring(0, high ? maxLineLength - 1 : maxLineLength));
      } else {
        kept.add(line);
      }
    }
    // Any complete valid UTF-8 file within maxEditableBytes is editable; the
    // viewer line/line-length caps only bound the read-only viewer text (#290).
    final canEdit = bytes.length <= maxEditableBytes;
    return ProjectFileText._(
      ProjectFileTextKind.text,
      text: kept.join('\n'),
      editableText: canEdit ? normalized : kept.join('\n'),
      lineCount: kept.length,
      truncated: truncated,
      language: language,
      originalByteLength: bytes.length,
      hasBom: hasBom,
      lineEnding: lineEnding,
      rawBytes: canEdit ? bytes : null,
    );
  }

  final ProjectFileTextKind kind;
  final String text;

  /// Full `\n`-normalized text preserving trailing newlines when editable.
  final String editableText;
  final int lineCount;
  final bool truncated;

  /// The highlight language its name suggests, when one does.
  final String? language;

  /// Original UTF-8 byte count read from the server.
  final int originalByteLength;

  /// Whether the original bytes started with a UTF-8 BOM (`EF BB BF`).
  final bool hasBom;

  /// Detected line-ending style preserved on save.
  final ProjectFileLineEnding lineEnding;

  /// Exact original server bytes when this file is an editable candidate
  /// (used as the baseline for conflict detection on save).
  final Uint8List? rawBytes;

  /// Whether this decoded file meets the local content/size requirements for
  /// editing (before checking capability and Settings toggle).
  bool get isEditableCandidate =>
      (kind == ProjectFileTextKind.text || kind == ProjectFileTextKind.empty) &&
      originalByteLength <= maxEditableBytes;

  /// The most bytes the viewer reads from a file.
  static const maxBytes = 256 * 1024;

  /// Maximum UTF-8 byte size for editing and saving a file (#290).
  static const maxEditableBytes = 64 * 1024;
  static const maxLines = 2000;
  static const maxLineLength = 8000;

  static bool _binary(Uint8List bytes) {
    bool starts(List<int> signature) =>
        bytes.length >= signature.length &&
        Iterable<int>.generate(
          signature.length,
        ).every((i) => bytes[i] == signature[i]);
    if (starts(const [0x89, 0x50, 0x4e, 0x47]) || // PNG
        starts(const [0xff, 0xd8, 0xff]) || // JPEG
        starts(const [0x47, 0x49, 0x46, 0x38]) || // GIF
        starts(const [0x25, 0x50, 0x44, 0x46]) || // PDF
        starts(const [0x50, 0x4b, 0x03, 0x04]) || // ZIP
        starts(const [0x7f, 0x45, 0x4c, 0x46])) {
      // ELF
      return true;
    }
    // The read is capped at [maxBytes], so all of it is scanned.
    return bytes.contains(0);
  }
}

/// Detects the first line-ending style present in [decoded] text; defaults to
/// LF when the file has no line breaks.
ProjectFileLineEnding detectProjectFileLineEnding(String decoded) {
  for (var i = 0; i < decoded.length; i++) {
    final unit = decoded.codeUnitAt(i);
    if (unit == 0x0d) {
      if (i + 1 < decoded.length && decoded.codeUnitAt(i + 1) == 0x0a) {
        return ProjectFileLineEnding.crlf;
      }
      return ProjectFileLineEnding.cr;
    }
    if (unit == 0x0a) return ProjectFileLineEnding.lf;
  }
  return ProjectFileLineEnding.lf;
}

/// Encodes `\n`-normalized editor text back into UTF-8 bytes preserving
/// [lineEnding] and optional UTF-8 BOM.
Uint8List encodeProjectFileBytes(
  String normalizedText, {
  required ProjectFileLineEnding lineEnding,
  bool hasBom = false,
}) {
  final normalized = normalizedText
      .replaceAll('\r\n', '\n')
      .replaceAll('\r', '\n');
  final withEndings = lineEnding == ProjectFileLineEnding.lf
      ? normalized
      : normalized.replaceAll('\n', lineEnding.separator);
  final encoded = utf8.encode(withEndings);
  if (!hasBom) return Uint8List.fromList(encoded);
  final out = Uint8List(3 + encoded.length);
  out[0] = 0xef;
  out[1] = 0xbb;
  out[2] = 0xbf;
  out.setRange(3, out.length, encoded);
  return out;
}

/// The highlight language of a file name, by extension; null when unknown.
String? projectFileLanguage(String path) {
  final name = path.split('/').last.toLowerCase();
  const byName = {
    'dockerfile': 'dockerfile',
    'makefile': 'makefile',
    'cmakelists.txt': 'cmake',
  };
  if (byName[name] case final language?) return language;
  final dot = name.lastIndexOf('.');
  if (dot <= 0) return null;
  const byExtension = {
    'dart': 'dart',
    'js': 'javascript',
    'mjs': 'javascript',
    'cjs': 'javascript',
    'jsx': 'javascript',
    'ts': 'typescript',
    'tsx': 'typescript',
    'json': 'json',
    'jsonc': 'json',
    'yaml': 'yaml',
    'yml': 'yaml',
    'md': 'markdown',
    'markdown': 'markdown',
    'py': 'python',
    'rb': 'ruby',
    'go': 'go',
    'rs': 'rust',
    'java': 'java',
    'kt': 'kotlin',
    'kts': 'kotlin',
    'swift': 'swift',
    'c': 'c',
    'h': 'c',
    'cc': 'cpp',
    'cpp': 'cpp',
    'hpp': 'cpp',
    'cs': 'cs',
    'php': 'php',
    'sh': 'bash',
    'bash': 'bash',
    'zsh': 'bash',
    'html': 'xml',
    'xml': 'xml',
    'svg': 'xml',
    'css': 'css',
    'scss': 'scss',
    'sql': 'sql',
    'toml': 'ini',
    'ini': 'ini',
    'gradle': 'gradle',
    'lua': 'lua',
    'pl': 'perl',
    'r': 'r',
    'scala': 'scala',
    'vue': 'xml',
  };
  return byExtension[name.substring(dot + 1)];
}
