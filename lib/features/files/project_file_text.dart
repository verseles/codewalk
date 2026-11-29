import 'dart:convert';
import 'dart:typed_data';

/// How a project file shows in the viewer (#289).
enum ProjectFileTextKind { text, empty, binary, unknownEncoding }

/// A project file decoded for reading: never more than [maxLines] lines of
/// at most [maxLineLength] characters each; [truncated] says so when cut.
final class ProjectFileText {
  const ProjectFileText._(
    this.kind, {
    this.text = '',
    this.lineCount = 0,
    this.truncated = false,
    this.language,
  });

  /// Decodes [bytes] of the file named [path]: strict UTF-8 (a BOM is dropped);
  /// bytes with NUL or a known binary signature are binary, anything else that
  /// does not decode has an unknown encoding.
  factory ProjectFileText.decode(String path, Uint8List bytes) {
    if (bytes.isEmpty) {
      return const ProjectFileText._(ProjectFileTextKind.empty);
    }
    if (_binary(bytes)) {
      return const ProjectFileText._(ProjectFileTextKind.binary);
    }
    var start = 0;
    if (bytes.length >= 3 &&
        bytes[0] == 0xef &&
        bytes[1] == 0xbb &&
        bytes[2] == 0xbf) {
      start = 3;
    }
    final String decoded;
    try {
      decoded = utf8.decode(Uint8List.sublistView(bytes, start));
    } on FormatException {
      return const ProjectFileText._(ProjectFileTextKind.unknownEncoding);
    }
    if (decoded.isEmpty) {
      return const ProjectFileText._(ProjectFileTextKind.empty);
    }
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
    return ProjectFileText._(
      ProjectFileTextKind.text,
      text: kept.join('\n'),
      lineCount: kept.length,
      truncated: truncated,
      language: projectFileLanguage(path),
    );
  }

  final ProjectFileTextKind kind;
  final String text;
  final int lineCount;
  final bool truncated;

  /// The highlight language its name suggests, when one does.
  final String? language;

  /// The most bytes the viewer reads from a file.
  static const maxBytes = 256 * 1024;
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
    'yaml': 'yaml',
    'yml': 'yaml',
    'md': 'markdown',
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
