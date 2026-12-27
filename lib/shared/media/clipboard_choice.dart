/// Whether an explicit paste attaches what the clipboard holds (#739), rather
/// than pasting its [text]. Real text wins, and doubt is text.
///
/// [names] are the copied files' paths, or their names where there is no path:
/// an app that copies files often leaves those as text too. [image] says that
/// all there is, besides text, is a picture; a browser may leave its address.
bool clipboardAttaches({
  String? text,
  List<String> names = const [],
  bool files = false,
  bool image = false,
}) {
  if (!files && !image) return false;
  final lines = [
    for (final line in (text ?? '').split(RegExp(r'[\r\n\x00]+')))
      if (line.trim().isNotEmpty) line.trim(),
  ];
  if (lines.isEmpty) return true;
  if (files) {
    final known = <String>{
      for (final name in names) ...{_path(name), _path(name).split('/').last},
    }..remove('');
    if (lines.every((line) => known.contains(_path(line)))) return true;
  }
  return image && lines.length == 1 && _isWebAddress(lines.single);
}

/// [line] as a path with `/`, also from a `file:` address.
String _path(String line) {
  if (line.startsWith('file:')) {
    try {
      final uri = Uri.parse(line);
      final path = Uri.decodeComponent(uri.path);
      // file:///C:/a is C:/a; file://host/a is //host/a.
      if (RegExp('^/[A-Za-z]:').hasMatch(path)) return path.substring(1);
      return const {'', 'localhost'}.contains(uri.host)
          ? path
          : '//${uri.host}$path';
    } on Object {
      return line;
    }
  }
  return RegExp(r'^([A-Za-z]:\\|\\\\)').hasMatch(line)
      ? line.replaceAll(r'\', '/')
      : line;
}

bool _isWebAddress(String line) {
  if (line.contains(RegExp(r'\s'))) return false;
  final uri = Uri.tryParse(line);
  return uri != null &&
      const {'http', 'https'}.contains(uri.scheme) &&
      uri.host.isNotEmpty;
}
