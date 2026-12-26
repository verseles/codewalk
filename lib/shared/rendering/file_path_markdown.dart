import 'dart:async';

import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter/gestures.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:markdown/markdown.dart' as md;

import '../l10n/l10n_context.dart';
import '../sessions/session_project_files.dart';
import 'file_path_detector.dart';

/// Detects paths in ordinary Markdown prose, outside fenced and inline code.
/// With [canOpen] (#289), POSIX absolute paths count too, and only the paths
/// it accepts become links; the others stay text.
class FilePathSyntax extends md.InlineSyntax {
  FilePathSyntax({this.canOpen})
    : super(
        r'(?<![/\w.:])(?:(?:\.{1,2}/|~/'
        '${canOpen != null ? '|/' : ''}'
        r')?(?:[\w.\-]+/)+[\w.\-]+\.(?:'
        '${FilePathDetector.extensionPattern}'
        r'))(?::(\d+))?(?::(\d+))?(?![/\w])',
      );

  final bool Function(String path)? canOpen;

  @override
  bool onMatch(md.InlineParser parser, Match match) {
    final detected = FilePathDetector().detect(
      match[0]!,
      absolute: canOpen != null,
    );
    final file = detected.length == 1 ? detected.single : null;
    if (file == null ||
        file.fullText != match[0] ||
        !(canOpen?.call(file.path) ?? true)) {
      // Kept as text: returning false here would leave the parser where it
      // is, and it would try this match again forever.
      parser.addNode(md.Text(match[0]!));
      return true;
    }
    parser.addNode(
      md.Element('filepath', <md.Node>[md.Text(file.fullText)])
        ..attributes['path'] = file.path
        ..attributes['line'] = file.lineNumber?.toString() ?? ''
        ..attributes['col'] = file.columnNumber?.toString() ?? '',
    );
    return true;
  }
}

/// The project whose files the paths below open (#289): only a path it can
/// open is a link, POSIX absolute ones included, and a body with no file
/// handler shows none. Without a scope every relative path is a link and
/// absolute ones are text, as before.
class FileLinkScope extends InheritedWidget {
  const FileLinkScope({
    super.key,
    required this.root,
    this.folder,
    this.onMenu,
    this.onPlay,
    this.handsOver = const {},
    required super.child,
  });

  /// This scope for a [child] outside it, as a window opened from its text.
  FileLinkScope around(Widget child) => FileLinkScope(
    root: root,
    folder: folder,
    onMenu: onMenu,
    onPlay: onPlay,
    handsOver: handsOver,
    child: child,
  );

  /// The project root, or null when no file can open.
  final String? root;

  /// The project folder of the document below (#689), where its `./` and
  /// `../` paths start; null outside a project document.
  final String? folder;

  /// Offers what can be done with the file a link names, at a place of the
  /// window (#692); null when nothing can.
  final void Function(BuildContext context, String path, Offset at)? onMenu;

  /// Hands a video of one of the extensions of [handsOver] to the device's
  /// own player (#736).
  final void Function(BuildContext context, String path)? onPlay;
  final Set<String> handsOver;

  bool canOpen(String path) {
    final root = this.root;
    return root != null && projectTextPath(root, path, folder: folder) != null;
  }

  static FileLinkScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<FileLinkScope>();

  @override
  bool updateShouldNotify(FileLinkScope oldWidget) =>
      oldWidget.root != root ||
      oldWidget.folder != folder ||
      (oldWidget.onMenu == null) != (onMenu == null) ||
      !setEquals(oldWidget.handsOver, handsOver);
}

/// A link whose label names a file goes where the link says: the path in the
/// label is text there, not a file link of its own (#689).
class FileLabelLinkSyntax extends md.LinkSyntax {
  FileLabelLinkSyntax();

  @override
  md.Node createNode(
    String destination,
    String? title, {
    required List<md.Node> Function() getChildren,
  }) => super.createNode(
    destination,
    title,
    getChildren: () => [for (final node in getChildren()) _plain(node)],
  );

  static md.Node _plain(md.Node node) {
    if (node is! md.Element) return node;
    if (node.tag == 'filepath') {
      final text = md.Text(node.textContent);
      return node.attributes['inlineCode'] == 'true'
          ? md.Element('code', [text])
          : text;
    }
    final children = node.children;
    if (children == null) return node;
    return md.Element(node.tag, [for (final child in children) _plain(child)])
      ..attributes.addAll(node.attributes);
  }
}

/// Builds clickable file spans without retaining gesture resources itself.
class FilePathBuilder extends MarkdownElementBuilder {
  FilePathBuilder({required this.onFile, this.inlineCodeStyle});

  final ValueChanged<FilePathMatch> onFile;

  /// The style sheet's inline code style, so a backticked path matches the
  /// other inline code around it; the theme's when null.
  final TextStyle? inlineCodeStyle;

  @override
  Widget? visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) {
    final path = element.attributes['path'];
    if (path == null || path.isEmpty) return null;
    final style = element.attributes['inlineCode'] == 'true'
        ? inlineCodeStyle ??
              MarkdownStyleSheet.fromTheme(Theme.of(context)).code
        : parentStyle ?? preferredStyle;
    return FilePathLink(
      file: FilePathMatch(
        fullText: element.textContent,
        path: path,
        lineNumber: int.tryParse(element.attributes['line'] ?? ''),
        columnNumber: int.tryParse(element.attributes['col'] ?? ''),
      ),
      onFile: onFile,
      style: style,
    );
  }
}

/// Extends the parser's inline-code syntax so fenced code is never linkified.
class InlineFilePathSyntax extends md.CodeSyntax {
  InlineFilePathSyntax({this.canOpen});

  /// As in [FilePathSyntax]; a path it refuses stays ordinary inline code.
  final bool Function(String path)? canOpen;

  @override
  bool onMatch(md.InlineParser parser, Match match) {
    var text = match[2]!.replaceAll('\n', ' ');
    if (text.trim().isNotEmpty && text.startsWith(' ') && text.endsWith(' ')) {
      text = text.substring(1, text.length - 1);
    }
    final files = FilePathDetector().detect(text, absolute: canOpen != null);
    if (files.length != 1 ||
        files.single.fullText != text ||
        !(canOpen?.call(files.single.path) ?? true)) {
      return super.onMatch(parser, match);
    }
    final file = files.single;
    parser.addNode(
      md.Element('filepath', <md.Node>[md.Text(file.fullText)])
        ..attributes['path'] = file.path
        ..attributes['line'] = file.lineNumber?.toString() ?? ''
        ..attributes['col'] = file.columnNumber?.toString() ?? ''
        ..attributes['inlineCode'] = 'true',
    );
    return true;
  }
}

/// Owns its text recognizer for exactly the lifetime of this file span.
class FilePathLink extends StatefulWidget {
  const FilePathLink({
    super.key,
    required this.file,
    required this.onFile,
    this.style,
  });

  final FilePathMatch file;
  final ValueChanged<FilePathMatch> onFile;
  final TextStyle? style;

  @override
  State<FilePathLink> createState() => _FilePathLinkState();
}

class _FilePathLinkState extends State<FilePathLink> {
  late final TapGestureRecognizer _recognizer;

  @override
  void initState() {
    super.initState();
    _recognizer = TapGestureRecognizer()
      ..onTap = () => widget.onFile(widget.file);
  }

  @override
  void dispose() {
    _recognizer.onTap = null;
    _recognizer.dispose();
    super.dispose();
  }

  /// The latest scope's menu, with the place pressed or the link's own.
  void _menu([Offset? at]) {
    final box = context.findRenderObject()! as RenderBox;
    FileLinkScope.maybeOf(context)?.onMenu?.call(
      context,
      widget.file.path,
      at ?? box.localToGlobal(box.size.center(Offset.zero)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final link = _link(context);
    if (FileLinkScope.maybeOf(context)?.onMenu == null) return link;
    return MergeSemantics(
      child: Semantics(
        customSemanticsActions: {
          CustomSemanticsAction(label: context.v2L10n.filesMoreActions): _menu,
        },
        child: RawGestureDetector(
          gestures: {
            _RightClick: GestureRecognizerFactoryWithHandlers<_RightClick>(
              _RightClick.new,
              (recognizer) => recognizer.onPress = _menu,
            ),
          },
          child: GestureDetector(
            excludeFromSemantics: true,
            supportedDevices: const {
              PointerDeviceKind.touch,
              PointerDeviceKind.stylus,
            },
            onLongPressStart: (press) {
              unawaited(Feedback.forLongPress(context));
              _menu(press.globalPosition);
            },
            child: link,
          ),
        ),
      ),
    );
  }

  Widget _link(BuildContext context) {
    final color = Theme.of(context).colorScheme.primary;
    return Text.rich(
      TextSpan(
        text: widget.file.fullText,
        style: (widget.style ?? const TextStyle()).copyWith(
          color: color,
          decoration: TextDecoration.underline,
          decorationColor: color.withValues(alpha: 0.5),
        ),
        recognizer: _recognizer,
      ),
    );
  }
}

/// Takes a right click as it goes down, before the selection around the link
/// opens its own menu over it.
class _RightClick extends EagerGestureRecognizer {
  ValueChanged<Offset>? onPress;

  @override
  bool isPointerAllowed(PointerDownEvent event) =>
      event.buttons == kSecondaryButton && super.isPointerAllowed(event);

  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    onPress?.call(event.position);
  }
}
