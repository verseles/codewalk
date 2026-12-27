import 'markdown_image_source.dart';
import 'markdown_link_opener.dart';

/// Where a link of a document in [folder], or of a message with an empty one,
/// goes inside the project at [root]: a file, with the line its `#L12` or `:12:3` names, or a folder
/// (empty for the root). Null for anything outside the project, on the web or
/// inside the document itself.
({String path, bool folder, int? line, int? column})? projectDocumentLink(
  String root,
  String folder,
  String href,
) {
  var target = href.trim();
  if (parseExternalMarkdownLink(target) != null) return null;
  int? line;
  int? column;
  final hash = target.indexOf('#');
  if (hash >= 0) {
    final anchor = RegExp(r'^#L(\d+)').firstMatch(target.substring(hash));
    line = int.tryParse(anchor?[1] ?? '');
    target = target.substring(0, hash);
  }
  target = target.split('?').first;
  if (RegExp(r'^(.+?):(\d+)(?::(\d+))?$').firstMatch(target) case final suffix?
      when suffix[1]!.contains(RegExp(r'[./\\]'))) {
    target = suffix[1]!;
    line = int.tryParse(suffix[2]!);
    column = int.tryParse(suffix[3] ?? '');
  }
  if (target.isEmpty) return null;
  String? local(String source) => switch (classifyMarkdownImageSource(
    source,
    projectRoot: root,
    folder: folder,
  )) {
    LocalMarkdownImage(:final relativePath) => relativePath,
    _ => null,
  };
  final slash = root.startsWith('/') ? '/' : r'[/\\]';
  if (RegExp('(^|$slash)\\.{0,2}\$').hasMatch(target)) {
    // A folder is confined as the parent of a name put inside it.
    final open = RegExp('$slash\$').hasMatch(target);
    final inside = local(open ? '${target}_' : '$target/_');
    if (inside == null) return null;
    return (
      path: inside == '_' ? '' : inside.substring(0, inside.length - 2),
      folder: true,
      line: null,
      column: null,
    );
  }
  final path = local(target);
  if (path == null) return null;
  return (path: path, folder: false, line: line, column: column);
}
