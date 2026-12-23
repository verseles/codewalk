import 'dart:async';
import 'dart:math' as math;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../shared/l10n/l10n_context.dart';
import '../../shared/rendering/file_path_markdown.dart';
import '../../shared/rendering/markdown_content.dart';
import '../../shared/rendering/markdown_image_loader.dart';
import '../../shared/rendering/markdown_image_scope.dart';
import '../../shared/rendering/markdown_image_source.dart';
import '../../shared/rendering/markdown_link_opener.dart';
import '../../shared/sessions/session_project_files.dart';
import '../../shared/theme/chat_appearance.dart';
import '../../shared/widgets/app_snack_bar.dart';

/// Opens a project file a document links to.
typedef ProjectFileOpener = void Function(String path, int? line, int? column);

/// [source] with its leading YAML frontmatter as a `yaml` code block, so it
/// reads as data; an empty one is dropped and an unclosed one is ordinary
/// text (#689).
String markdownWithFrontmatter(String source) {
  bool closes(String line) => line == '---' || line == '...';
  final first = source.indexOf('\n');
  if (first < 0 || source.substring(0, first).trimRight() != '---') {
    return source;
  }
  var start = first + 1;
  while (start < source.length) {
    final end = source.indexOf('\n', start);
    final stop = end < 0 ? source.length : end;
    if (!closes(source.substring(start, stop).trimRight())) {
      if (end < 0) return source;
      start = end + 1;
      continue;
    }
    final data = source.substring(first + 1, start).trimRight();
    final rest = end < 0 ? '' : source.substring(end + 1);
    if (data.trim().isEmpty) return rest;
    // A fence longer than any run of backticks in the data keeps it whole.
    var longest = 2;
    for (final run in RegExp('`+').allMatches(data)) {
      longest = math.max(longest, run.end - run.start);
    }
    final fence = '`' * (longest + 1);
    return '${fence}yaml\n$data\n$fence\n\n$rest';
  }
  return source;
}

/// Where a link of the document in [folder] goes inside the project at
/// [root]: a file, with the line its `#L12` or `:12:3` names, or a folder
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

/// The folder of the project file at [path]; empty at the root.
String projectFileFolder(String path, {bool windows = false}) {
  final cut = path.lastIndexOf(windows ? RegExp(r'[\\/]') : '/');
  return cut < 0 ? '' : path.substring(0, cut);
}

/// A project's Markdown file drawn as an answer is (#689). The file is
/// untrusted: drawing it reads only this project's files, never a host it
/// names.
class ProjectFileMarkdownView extends StatefulWidget {
  const ProjectFileMarkdownView({
    super.key,
    required this.files,
    required this.path,
    required this.source,
    required this.images,
    required this.onOpenFile,
    required this.onOpenFolder,
    this.onFileMenu,
  });

  final ProjectFiles files;
  final String path;

  /// The draft, its frontmatter already a code block.
  final String source;
  final MarkdownImageCache images;
  final ProjectFileOpener onOpenFile;
  final ValueChanged<String> onOpenFolder;

  /// Offers what can be done with a file named in the text (#692).
  final void Function(BuildContext context, String path, Offset at)? onFileMenu;

  @override
  State<ProjectFileMarkdownView> createState() =>
      _ProjectFileMarkdownViewState();
}

class _ProjectFileMarkdownViewState extends State<ProjectFileMarkdownView> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  String get _folder => projectFileFolder(
    widget.path,
    windows: !widget.files.root.startsWith('/'),
  );

  void _open(String href) {
    // A place in this same document: there is nowhere to go yet (#689).
    if (href.trimLeft().startsWith('#')) return;
    final link = projectDocumentLink(widget.files.root, _folder, href);
    if (link == null) {
      // A web or mail address opens outside; anything else is refused there.
      unawaited(openExternalMarkdownLink(context, href));
    } else if (link.folder) {
      widget.onOpenFolder(link.path);
    } else {
      widget.onOpenFile(link.path, link.line, link.column);
    }
  }

  void _copied(String _) => showAppSnackBar(
    ScaffoldMessenger.maybeOf(context),
    context.v2L10n.commonCopiedToClipboard,
  );

  @override
  Widget build(BuildContext context) {
    final folder = _folder;
    return ConversationTextScale(
      child: SelectionArea(
        child: SingleChildScrollView(
          key: PageStorageKey('files-markdown-${widget.path}'),
          controller: _scroll,
          padding: const EdgeInsets.all(16),
          child: FileLinkScope(
            root: widget.files.root,
            folder: folder,
            onMenu: widget.onFileMenu == null
                ? null
                : (context, path, at) {
                    final file = projectTextPath(
                      widget.files.root,
                      path,
                      folder: folder,
                    );
                    if (file != null) widget.onFileMenu!(context, file, at);
                  },
            child: MarkdownImageScope(
              projectFiles: widget.files,
              folder: folder,
              cache: widget.images,
              // No fetcher: opening a file contacts no host it names, and a
              // remote image offers the browser instead.
              onOpenExternal: (uri) =>
                  openExternalMarkdownLink(context, '$uri'),
              child: MarkdownContent(
                key: ValueKey('files-markdown-body-${widget.path}'),
                source: widget.source,
                allowBasicHtml: true,
                enableMath: ChatAppearance.mathRenderingOf(context),
                enableMermaid: true,
                enableSvg: true,
                enableCodeHighlight: true,
                enableImages: true,
                bodyStyle: Theme.of(context).textTheme.bodyLarge,
                onLink: (_, href, _) => _open(href),
                onFile: (file) {
                  final path = projectTextPath(
                    widget.files.root,
                    file.path,
                    folder: folder,
                  );
                  if (path != null) {
                    widget.onOpenFile(path, file.lineNumber, file.columnNumber);
                  }
                },
                onCopyCode: _copied,
                onCopyInlineCode: (code) {
                  unawaited(Clipboard.setData(ClipboardData(text: code)));
                  _copied(code);
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}
