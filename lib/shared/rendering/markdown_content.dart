import 'dart:async';
import 'dart:convert';

import 'package:flutter/gestures.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:markdown/markdown.dart' as md;

import '../theme/app_shapes.dart';
import '../theme/chat_appearance.dart';
import '../theme/codewalk_palettes.dart';
import '../theme/conversation_fonts.dart';
import '../theme/opencode_theme_presets.dart';
import 'dictation_icon.dart';
import 'file_path_detector.dart';
import 'file_path_markdown.dart';
import 'inline_code_copy.dart';
import 'link_favicons.dart';
import 'markdown_image_source.dart';
import 'markdown_media_player.dart';
import 'markdown_media_source.dart';
import 'markdown_table_blocks.dart';
import 'markdown_table_width.dart';
import 'message_render_budget.dart';
import 'project_document_link.dart';
import 'render_basic_html.dart';
import 'render_code_block.dart';
import 'render_markdown_image.dart';
import 'render_markdown_image_gallery.dart';
import 'render_math_syntax.dart';
import 'reply_code.dart';

typedef MarkdownLinkCallback =
    void Function(String text, String href, String? title);

/// Canonical rich Markdown bridge (V2-071A, no legacy imports).
///
/// Source content is never translated or edited. Links and file spans emit
/// callbacks; this bridge performs no navigation or file I/O. Images remain
/// text until the media-rendering port is available.
///
/// When all rich flags are false (default), behavior is byte-identical to
/// the minimal GFM bridge: GFM + file-path callbacks, images as text.
/// Enabling [allowBasicHtml], [enableMath], [enableMermaid] /
/// [enableCodeHighlight] ports the retained-legacy rendering patterns
/// without importing them (G4).
class MarkdownContent extends StatefulWidget {
  const MarkdownContent({
    super.key,
    required this.source,
    this.onLink,
    this.onFile,
    this.onCopyCode,
    this.allowBasicHtml = false,
    this.enableMath = false,
    this.enableMermaid = false,
    this.enableSvg = false,
    this.enableCodeHighlight = false,
    this.enableImages = false,
    this.autoLoadStandaloneImages = true,
    this.enableLinkFavicons = true,
    this.maxRichCharsForRender = MessageRenderBudget.richRenderMaxChars,
    this.bodyStyle,
    this.codeFont = ConversationCodeFont.system,
    this.onCopyInlineCode,
    this.onReply,
    this.trailingText,
    this.trailingStyle,
    this.onTapTrailing,
    this.trailingSemanticsLabel,
    this.dictationIcon = false,
  });

  final String source;
  final MarkdownLinkCallback? onLink;
  final ValueChanged<FilePathMatch>? onFile;
  final ValueChanged<String>? onCopyCode;
  final bool allowBasicHtml;
  final bool enableMath;
  final bool enableMermaid;

  /// Draws ```svg blocks as pictures (#619): in a message's own text and in a
  /// project's Markdown file (#689).
  final bool enableSvg;
  final bool enableCodeHighlight;
  final bool enableImages;
  final bool autoLoadStandaloneImages;

  /// Whether external links may show website favicons when provided by
  /// [ChatAppearance] (#748). Disabled for formatted project files.
  final bool enableLinkFavicons;
  final int maxRichCharsForRender;

  /// The style of running text (paragraphs, lists, quotes, tables and inline
  /// code, which keeps its smaller ratio, file paths included); the theme's
  /// `bodyMedium` when null. Fenced code blocks keep the theme's body size,
  /// and headings their own.
  final TextStyle? bodyStyle;

  /// The font of inline and fenced code (#714); the platform's outside the
  /// conversation.
  final ConversationCodeFont codeFont;

  /// Copies an inline code span on a tap; inline code is plain when null.
  final ValueChanged<String>? onCopyInlineCode;

  /// Sends a reply the agent offered (#635); null where no reply is a
  /// button and such code copies like any other.
  final ValueChanged<String>? onReply;

  /// A short text right after the last word, in [trailingStyle], that runs
  /// [onTapTrailing] when tapped or activated from the keyboard: the turn's
  /// speed and time (#538). It joins the last paragraph only when the parsed
  /// source ends in running text; after anything else (code, a table, a
  /// rule, a setext heading, math, HTML) it takes a line of its own below,
  /// and the source is never changed.
  final String? trailingText;
  final TextStyle? trailingStyle;
  final VoidCallback? onTapTrailing;

  /// What a screen reader announces for [trailingText].
  final String? trailingSemanticsLabel;

  /// Whether a dictation mark at the start of [source] shows as the app's
  /// microphone (#659): a message of the user, without a [trailingText].
  final bool dictationIcon;

  @override
  State<MarkdownContent> createState() => _MarkdownContentState();
}

class _MarkdownContentState extends State<MarkdownContent> {
  void _onFile(FilePathMatch file) {
    final access = _media;
    if (access != null &&
        file.lineNumber == null &&
        _openMedia(markdownMediaPath(file.path, access))) {
      return;
    }
    widget.onFile?.call(file);
  }

  void _onLink(String text, String? href, String title) {
    if (href == null) return;
    final access = _media;
    if (access != null &&
        _openMedia(
          markdownMediaTarget(markdownLinkSource(text, href), access),
          label: mediaLinkLabel(text),
        )) {
      return;
    }
    if (_projectFile(href) case final file?) {
      widget.onFile!(file);
      return;
    }
    widget.onLink?.call(text, href, title);
  }

  /// The project file a message's link names (#747), which opens as the same
  /// path written in the text does. A project document resolves its own
  /// links, which start at its folder.
  FilePathMatch? _projectFile(String href) {
    final scope = context.getInheritedWidgetOfExactType<FileLinkScope>();
    final root = scope?.root;
    if (widget.onFile == null || root == null || scope!.folder != null) {
      return null;
    }
    final link = projectDocumentLink(root, '', href);
    if (link == null || link.folder) return null;
    return FilePathMatch(
      fullText: href,
      path: link.path,
      lineNumber: link.line,
      columnNumber: link.column,
    );
  }

  /// What audio and video links do here (#732, #736), as of the latest build;
  /// null where none plays.
  MarkdownMediaAccess? _media;

  /// Opens the player of an audio or video linked inside a sentence. In a
  /// project's document the link opens the file instead, which plays there.
  bool _openMedia(MarkdownImageTarget? target, {String label = ''}) {
    final access = _media;
    if (target == null || access == null || access.folder != null) return false;
    // One only the device plays does what its link does.
    if (!access.playsHere(target)) return false;
    unawaited(showMarkdownMedia(context, target, label: label));
    return true;
  }

  /// One tap recognizer per inline code text, kept across rebuilds because
  /// the Markdown body keeps its spans until the source changes.
  final _codeTaps = <String, TapGestureRecognizer>{};

  /// The code texts the latest parse of the body used; after the frame that
  /// parsed, the recognizers it no longer uses are let go.
  final _codesInUse = <String>{};
  bool _pruneScheduled = false;

  /// The link flags of the source last parsed for them, since the body
  /// itself parses again only when its source or style changes. The file
  /// link scope is part of the key: it decides which inline code stays code.
  Object? _linkedFor;
  List<bool> _linked = const [];

  /// Where the trailing text goes, for the source last parsed for it: the
  /// parse runs again only when the source or its syntax changes.
  Object? _inlineFor;
  bool _inline = false;

  /// Standalone vs inline layout of each `<img>` in document order.
  Object? _imageLayoutsFor;
  List<MarkdownImageLayout> _imageLayouts = const [];

  bool _fitsInline(md.ExtensionSet extensionSet, Object? paths) {
    final key = (
      widget.source,
      widget.allowBasicHtml,
      widget.enableMath,
      widget.enableImages,
      paths,
    );
    if (_inlineFor != key) {
      _inlineFor = key;
      _inline = trailingFitsInline(
        widget.source,
        extensionSet,
        imagesEnabled: widget.enableImages,
      );
    }
    return _inline;
  }

  List<MarkdownImageLayout> _resolvedImageLayouts(
    md.ExtensionSet extensionSet,
    Object? paths,
  ) {
    final key = (
      widget.source,
      widget.allowBasicHtml,
      widget.enableMath,
      paths,
    );
    if (_imageLayoutsFor != key) {
      _imageLayoutsFor = key;
      _imageLayouts = markdownImageLayouts(widget.source, extensionSet);
    }
    return _imageLayouts;
  }

  List<bool> _linkFlags(md.ExtensionSet extensionSet, Object? paths) {
    final key = (
      widget.source,
      widget.allowBasicHtml,
      widget.enableMath,
      paths,
    );
    if (_linkedFor != key) {
      _linkedFor = key;
      _linked = inlineCodeInLinks(widget.source, extensionSet);
    }
    return _linked;
  }

  void _schedulePrune() {
    if (_pruneScheduled) return;
    _pruneScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) => _pruneCodeTaps());
  }

  GestureRecognizer _codeTap(String code) {
    _codesInUse.add(code);
    _schedulePrune();
    return _codeTaps.putIfAbsent(
      code,
      () =>
          TapGestureRecognizer()
            ..onTap = () => widget.onCopyInlineCode?.call(code),
    );
  }

  void _pruneCodeTaps() {
    _pruneScheduled = false;
    if (!mounted) return;
    _codeTaps.removeWhere((code, recognizer) {
      if (_codesInUse.contains(code)) return false;
      recognizer.dispose();
      return true;
    });
    _codesInUse.clear();
  }

  /// The latest [MarkdownContent.onTapTrailing]: the trailing button built
  /// with an earlier parse still runs it.
  VoidCallback? _onTrailing;

  @override
  void dispose() {
    for (final recognizer in _codeTaps.values) {
      recognizer.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Only a source with a table needs the message's width (#633).
    if (!_tableRow.hasMatch(widget.source)) return _body(context, null);
    return LayoutBuilder(
      builder: (context, constraints) => _body(
        context,
        constraints.hasBoundedWidth
            // In steps of 16, so resizing a window parses again rarely.
            ? (constraints.maxWidth / 16).floorToDouble() * 16
            : null,
        narrow: constraints.maxWidth < tableBlocksWidth,
      ),
    );
  }

  /// Part of a table's block, with this body's own links, code and replies.
  Widget _cell(String source, {required bool strong}) => MarkdownContent(
    source: source,
    onLink: widget.onLink,
    onFile: widget.onFile,
    onCopyCode: widget.onCopyCode,
    allowBasicHtml: widget.allowBasicHtml,
    enableMath: widget.enableMath,
    enableImages: widget.enableImages,
    autoLoadStandaloneImages: widget.autoLoadStandaloneImages,
    enableLinkFavicons: widget.enableLinkFavicons,
    bodyStyle: strong
        ? (widget.bodyStyle ?? const TextStyle()).copyWith(
            fontWeight: FontWeight.bold,
          )
        : widget.bodyStyle,
    codeFont: widget.codeFont,
    onCopyInlineCode: widget.onCopyInlineCode,
    onReply: widget.onReply,
  );

  Widget _body(
    BuildContext context,
    double? tableWidth, {
    bool narrow = false,
  }) {
    final theme = Theme.of(context);
    final tokens =
        theme.extension<OpenCodeThemeTokens>() ??
        classicThemeTokensFrom(theme.colorScheme);
    final partId = widget.key is ValueKey
        ? '${(widget.key! as ValueKey).value}'
        : 'v2tile';

    // Over-budget sources fall back to plain text (same contract as
    // CanonicalMessageBody, defense in depth for direct consumers).
    if (widget.source.runes.length > widget.maxRichCharsForRender) {
      return Text(
        String.fromCharCodes(
          widget.source.runes.take(widget.maxRichCharsForRender),
        ),
        style: widget.bodyStyle ?? theme.textTheme.bodyMedium,
        maxLines: MessageRenderBudget.plainFallbackMaxLines,
        overflow: TextOverflow.ellipsis,
      );
    }

    // The style sheet derives running text from `bodyMedium`.
    final body = widget.bodyStyle;
    final sheet = body == null
        ? theme
        : theme.copyWith(
            textTheme: theme.textTheme.copyWith(
              bodyMedium: theme.textTheme.bodyMedium?.merge(body) ?? body,
            ),
          );
    // Tables match v1: a rounded themed border and a raised header row.
    final base = MarkdownStyleSheet.fromTheme(sheet);
    final styleSheet = base.copyWith(
      a: base.a?.copyWith(color: tokens.paletteLink),
      code: widget.codeFont.apply(base.code!),
      tableHead: sheet.textTheme.bodyMedium?.copyWith(
        color: tokens.textBase,
        fontWeight: FontWeight.bold,
      ),
      tableBody: sheet.textTheme.bodyMedium?.copyWith(color: tokens.textBase),
      tableHeadCellsDecoration: BoxDecoration(color: tokens.surfaceRaised),
      tableBorder: TableBorder.all(
        color: tokens.border.withValues(alpha: 0.7),
        borderRadius: AppShapes.borderSmall,
      ),
      // Text wraps inside the cells to fit the message; a table with too
      // many columns for that still scrolls, its bar showing while it
      // overflows (#633).
      tableColumnWidth: tableWidth == null
          ? const IntrinsicColumnWidth()
          : WrappingColumnWidth(available: tableWidth),
      tableScrollbarThumbVisibility: true,
      // Code draws its own box; a diagram or a drawing sits on the message
      // without one (#624, #619), so the package's card around `pre` stays
      // clear.
      codeblockDecoration: const BoxDecoration(),
      tablePadding: const EdgeInsets.only(bottom: 8),
    );

    final builders = <String, MarkdownElementBuilder>{
      'filepath': FilePathBuilder(
        onFile: _onFile,
        inlineCodeStyle: styleSheet.code,
      ),
    };
    final paddingBuilders = <String, MarkdownPaddingBuilder>{};
    // In a file link scope only the paths its project opens are links; a
    // body that cannot open files shows none (#289).
    final links = FileLinkScope.maybeOf(context);
    final opens = widget.onFile != null;
    final canOpen = links == null
        ? null
        : (String path) => opens && links.canOpen(path);
    // A project document's links decide where they go, even when their label
    // names a file (#689).
    final document = links?.folder != null;
    final paths = links == null ? null : (links.root, links.folder, opens);
    final inlineSyntaxes = <md.InlineSyntax>[
      if (document) FileLabelLinkSyntax(),
      // Before the usual link and code syntaxes, which would leave its brackets
      // in the text. A document offers none: there they are its author's.
      if (!document) ReplyCodeSyntax(),
      InlineFilePathSyntax(canOpen: canOpen),
      FilePathSyntax(canOpen: canOpen),
    ];
    final blockSyntaxes = <md.BlockSyntax>[];

    if (widget.allowBasicHtml) {
      blockSyntaxes.add(const BasicHtmlBlockSyntax());
      inlineSyntaxes.add(BasicHtmlInlineSyntax());
      builders['cwHtmlText'] = BasicHtmlTextBuilder();
      builders['cwHtmlProgress'] = BasicHtmlProgressBuilder();
    }
    if (widget.enableMath) {
      blockSyntaxes.add(const BlockMathSyntax());
      inlineSyntaxes.add(InlineMathSyntax());
      inlineSyntaxes.add(SingleLineBlockMathSyntax());
      builders['inlineMath'] = InlineMathBuilder(codeFont: widget.codeFont);
      builders['blockMath'] = BlockMathBuilder(codeFont: widget.codeFont);
      builders['cwHtmlMath'] = BasicHtmlMathBuilder(codeFont: widget.codeFont);
    }
    if (widget.enableCodeHighlight ||
        widget.enableMermaid ||
        widget.enableSvg) {
      builders['pre'] = RenderCodeBlockBuilder(
        themeTokens: tokens,
        partId: partId,
        codeFont: widget.codeFont,
        // A full-screen diagram may copy after this body is gone; the copy
        // itself is done, only the notice is skipped then.
        onCopyCode: (code) {
          if (mounted) widget.onCopyCode?.call(code);
        },
        enableMermaid: widget.enableMermaid,
        enableSvg: widget.enableSvg,
        enableHighlight: widget.enableCodeHighlight,
      );
    }

    // Whether the source names an audio or video, and what of it may play here.
    final named = widget.enableImages && mayNameMedia(widget.source);
    final media = _media = named ? markdownMediaAccessOf(context) : null;
    final mediaKey = named ? (media, widget.autoLoadStandaloneImages) : null;
    if (named) inlineSyntaxes.add(MediaImageSyntax());
    final mediaLines = media == null ? null : MediaLineSyntax(media);
    final favicons =
        widget.enableLinkFavicons && ChatAppearance.showLinkFaviconsOf(context)
        ? ChatAppearance.linkFaviconsOf(context)
        : null;
    if (favicons != null) {
      paddingBuilders['a'] = LinkFaviconPaddingBuilder(
        basicHtml: widget.allowBasicHtml,
      );
      builders[linkFaviconTag] = LinkFaviconBuilder(
        favicons: favicons,
        onTap: widget.onLink == null && widget.onFile == null && media == null
            ? null
            : _onLink,
      );
    } else if (widget.allowBasicHtml) {
      paddingBuilders['a'] = BasicHtmlLinkPaddingBuilder();
    }
    if (mediaLines != null) {
      // Before the galleries, which would take the images among them.
      blockSyntaxes.add(mediaLines);
      builders[MediaLineSyntax.tag] = MediaLineBuilder(
        // A body with a key keeps its players when it moves in its page, as
        // an answer that completes may; one without is only itself.
        owner: switch (widget.key) {
          ValueKey(:final value) => (PageStorage.maybeOf(context), value),
          _ => this,
        },
      );
    }
    if (widget.enableImages) {
      // Before the extension set, so the images' layouts count the same
      // images the builders see.
      blockSyntaxes.add(const ImageGallerySyntax());
      builders[imageGalleryTag] = ImageGalleryBuilder(
        autoLoad: widget.autoLoadStandaloneImages,
        onOpenExternalHref: widget.onLink,
        partId: partId,
      );
    }
    // On a narrow message a table that does not fit reads as one block per
    // row (#637), each drawn by a body like this one. It stands in the place
    // of the table syntax, so fenced code still comes first.
    final tableFont = tableWidth != null && narrow
        ? MediaQuery.textScalerOf(
            context,
          ).scale(sheet.textTheme.bodyMedium?.fontSize ?? 14)
        : null;
    if (tableFont != null) {
      builders[tableBlocksTag] = TableBlocksBuilder(
        border: tokens.border.withValues(alpha: 0.7),
        raised: tokens.surfaceRaised,
        body: _cell,
      );
    }
    // All that decides which elements the parse gives.
    final parseKey = (paths, tableWidth, tableFont, mediaKey);
    var extensionSet = md.ExtensionSet(
      [
        ...blockSyntaxes,
        for (final syntax in md.ExtensionSet.gitHubFlavored.blockSyntaxes)
          if (syntax is md.TableSyntax && tableFont != null)
            TableBlocksSyntax(available: tableWidth!, fontSize: tableFont)
          else
            syntax,
      ],
      [...inlineSyntaxes, ...md.ExtensionSet.gitHubFlavored.inlineSyntaxes],
    );
    if (!widget.autoLoadStandaloneImages) {
      mediaLines?.leaveUnfinished(widget.source, extensionSet);
    }
    if (widget.enableImages) {
      builders['img'] = RenderMarkdownImageBuilder(
        layouts: _resolvedImageLayouts(extensionSet, parseKey),
        autoLoadStandalone: widget.autoLoadStandaloneImages,
        onOpenExternalHref: widget.onLink,
      );
    }
    final trailing = widget.trailingText;
    _onTrailing = widget.onTapTrailing;
    Widget? trailingButton({bool semantics = true}) => trailing == null
        ? null
        : _TrailingButton(
            text: trailing,
            style: widget.trailingStyle,
            semanticsLabel: widget.trailingSemanticsLabel,
            semantics: semantics,
            onTap: widget.onTapTrailing == null
                ? null
                : () => _onTrailing?.call(),
          );
    final inline =
        trailing != null && _fitsInline(extensionSet, (paths, mediaKey));
    if (inline) {
      builders[_TrailingSyntax.tag] = _TrailingBuilder(
        trailingButton(semantics: false)!,
      );
      extensionSet = md.ExtensionSet(extensionSet.blockSyntaxes, [
        _TrailingSyntax(),
        ...extensionSet.inlineSyntaxes,
      ]);
    }
    final dictated = widget.dictationIcon && trailing == null
        ? dictationIconSource(widget.source)
        : null;
    if (dictated != null) {
      builders[DictationIconSyntax.tag] = DictationIconBuilder();
      extensionSet = md.ExtensionSet(extensionSet.blockSyntaxes, [
        DictationIconSyntax(),
        ...extensionSet.inlineSyntaxes,
      ]);
    }
    if (widget.onCopyInlineCode != null || widget.onReply != null) {
      builders['code'] = InlineCodeCopyBuilder(
        recognizerFor: widget.onCopyInlineCode == null ? null : _codeTap,
        linked: _linkFlags(extensionSet, parseKey),
        // Through the latest callback: the button outlives a rebuild.
        onReply: widget.onReply == null
            ? null
            : (text) => widget.onReply?.call(text),
      );
    }

    // Spans keep their taps until the body parses again: a message whose
    // replies turn into buttons, or back, parses again (#635), and so does
    // one whose tables turn into blocks (#637).
    final imagesKey = (
      widget.enableImages
          ? (widget.enableImages, widget.autoLoadStandaloneImages)
          : null,
      widget.onReply != null && hasReplyCode(widget.source),
      tableFont,
      mediaKey,
      favicons,
    );
    final markdown = MarkdownBody(
      // A new trailing text, image auto-load flag or link scope parses again:
      // the body keeps its spans until its data changes.
      key: trailing == null
          ? (paths == null && imagesKey == (null, false, null, null, null)
                ? null
                : ValueKey((paths, imagesKey)))
          : ValueKey((
              trailing,
              inline,
              widget.trailingSemanticsLabel,
              widget.trailingStyle,
              widget.onTapTrailing != null,
              paths,
              imagesKey,
            )),
      data: inline
          ? '${widget.source.trimRight()} $_trailingMark'
          : dictated ?? widget.source,
      extensionSet: extensionSet,
      styleSheet: styleSheet,
      builders: builders,
      paddingBuilders: paddingBuilders,
      onTapLink: widget.onLink == null && widget.onFile == null && media == null
          ? null
          : _onLink,
      imageBuilder: (uri, title, alt) =>
          Text('![${alt ?? ''}]($uri${title == null ? '' : ' "$title"'})'),
    );
    if (trailing == null || inline) return markdown;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        markdown,
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: trailingButton(),
        ),
      ],
    );
  }
}

/// A Markdown table's delimiter row, such as `| --- | :-: |`.
/// As the parser reads one: any quote prefix, cells of one or more dashes
/// with or without outer pipes, spaces after the last; each run of spaces
/// has one place to go, so a long one cannot make it backtrack. A lone `---`
/// matches too and only costs a layout pass.
final _tableRow = RegExp(
  r'^[ \t]*(?:>[ \t]*)*(?:\|[ \t]*)?:?-+:?(?:[ \t]*\|[ \t]*:?-+:?)*(?:[ \t]*\|)?[ \t\r]*$',
  multiLine: true,
);

/// The private-use character that marks where [MarkdownContent.trailingText]
/// goes; a model's answer has no business using it.
const _trailingMark = '\uE000';

/// Where a trailing text may never sit, even when the marker reaches it.
const _closedTags = {
  'pre',
  'code',
  'table',
  'thead',
  'tbody',
  'tr',
  'th',
  'td',
};

/// Whether [source] ends in running text that a trailing text can follow
/// on the same line (#538). The source is parsed twice, as it is and with
/// the marker after its last word: the marker must land as an inline element
/// of the last block (a paragraph, a heading, a list item or quote ending in
/// one) outside code and tables, while every block, and the text of the last
/// one, stays as it was. A rule, a setext underline, closing heading hashes,
/// a link reference definition (on one line or more), a fence (closed or
/// not), raw HTML and a table all fail that test; so does a source that
/// already uses the private marker.
@visibleForTesting
bool trailingFitsInline(
  String source,
  md.ExtensionSet extensionSet, {
  bool imagesEnabled = false,
}) {
  final trimmed = source.trimRight();
  if (trimmed.isEmpty || trimmed.contains(_trailingMark)) return false;
  List<md.Node> parse(String text, md.ExtensionSet set) => md.Document(
    extensionSet: set,
    encodeHtml: false,
  ).parseLines(const LineSplitter().convert(text));
  final plain = parse(trimmed, extensionSet);
  if (imagesEnabled && endsWithStandaloneImage(plain)) return false;
  final marked = parse(
    '$trimmed $_trailingMark',
    md.ExtensionSet(extensionSet.blockSyntaxes, [
      _TrailingSyntax(),
      ...extensionSet.inlineSyntaxes,
    ]),
  );
  if (plain.isEmpty || plain.length != marked.length) return false;
  String shape(md.Node node) => node is md.Element
      ? '<${node.tag}>${node.textContent}'
      : node.textContent;
  for (var i = 0; i < plain.length - 1; i++) {
    if (shape(plain[i]) != shape(marked[i])) return false;
  }
  final last = marked.last;
  if (last is! md.Element || plain.last is! md.Element) return false;
  if ((plain.last as md.Element).tag != last.tag ||
      plain.last.textContent.trimRight() != last.textContent.trimRight()) {
    return false;
  }
  // The element holding the marker, reached through block and inline
  // elements only; it must hold words too, or the stats would sit alone in
  // an empty list item.
  md.Element? holder(md.Element element) {
    if (_closedTags.contains(element.tag)) return null;
    for (final child in element.children ?? const <md.Node>[]) {
      if (child is! md.Element) continue;
      if (child.tag == _TrailingSyntax.tag) return element;
      if (holder(child) case final found?) return found;
    }
    return null;
  }

  return holder(last)?.textContent.trim().isNotEmpty ?? false;
}

class _TrailingSyntax extends md.InlineSyntax {
  _TrailingSyntax() : super(_trailingMark);

  static const tag = 'cwTrailing';

  @override
  bool onMatch(md.InlineParser parser, Match match) {
    parser.addNode(md.Element.empty(tag));
    return true;
  }
}

/// The trailing button as a span of the paragraph it ends, so it flows right
/// after the last word, on the text's baseline.
class _TrailingBuilder extends MarkdownElementBuilder {
  _TrailingBuilder(this.button);

  final Widget button;

  @override
  Widget? visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) => Text.rich(
    TextSpan(
      children: [
        WidgetSpan(
          alignment: PlaceholderAlignment.baseline,
          baseline: TextBaseline.alphabetic,
          child: button,
        ),
      ],
    ),
  );
}

/// The trailing text as a quiet button: a tap, Enter or Space runs it, and a
/// screen reader names it. It stays out of a text selection.
class _TrailingButton extends StatelessWidget {
  const _TrailingButton({
    required this.text,
    this.style,
    this.semanticsLabel,
    this.onTap,
    this.semantics = true,
  });

  final String text;
  final TextStyle? style;
  final String? semanticsLabel;
  final VoidCallback? onTap;

  /// Off inside a paragraph, where it becomes a container node of its own,
  /// so the answer is not read as a button and touch exploration finds it.
  final bool semantics;

  @override
  Widget build(BuildContext context) {
    final label = Text(text, style: style, semanticsLabel: semanticsLabel);
    if (onTap == null) return SelectionContainer.disabled(child: label);
    if (!semantics) {
      return SelectionContainer.disabled(
        child: Semantics(
          container: true,
          explicitChildNodes: true,
          button: true,
          label: semanticsLabel ?? text,
          excludeSemantics: true,
          onTap: onTap,
          child: InkWell(
            key: const ValueKey('message-trailing-stats'),
            onTap: onTap,
            borderRadius: BorderRadius.circular(4),
            child: label,
          ),
        ),
      );
    }
    return SelectionContainer.disabled(
      child: Semantics(
        button: true,
        label: semanticsLabel ?? text,
        excludeSemantics: true,
        onTap: onTap,
        child: InkWell(
          key: const ValueKey('message-trailing-stats'),
          onTap: onTap,
          borderRadius: BorderRadius.circular(4),
          child: label,
        ),
      ),
    );
  }
}
