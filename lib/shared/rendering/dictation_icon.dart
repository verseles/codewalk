// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:material_symbols_icons/symbols.dart';

import '../l10n/l10n_context.dart';
import '../sessions/dictation_mark.dart';

/// The private-use character that stands for the dictation mark while a
/// message is parsed, so the icon takes the emoji's place (#659).
const _standIn = '\uE001';

/// [source] ready for [DictationIconSyntax] when it starts with the dictation
/// mark, else null: a studio microphone anywhere else stays an emoji.
String? dictationIconSource(String source) {
  final length = dictationMarkLength(source);
  if (length == 0 || source.contains(_standIn)) return null;
  return '$_standIn${source.substring(length)}';
}

class DictationIconSyntax extends md.InlineSyntax {
  /// Takes the space after the mark too: the icon keeps the gap, and a
  /// selection copies only the words.
  DictationIconSyntax() : super('$_standIn ?');

  static const tag = 'cwDictated';

  @override
  bool onMatch(md.InlineParser parser, Match match) {
    parser.addNode(md.Element.empty(tag));
    return true;
  }
}

class DictationIconBuilder extends MarkdownElementBuilder {
  @override
  Widget? visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) => Text.rich(TextSpan(children: [dictationIconSpan(parentStyle)]));
}

/// The app's microphone in the place of the dictation mark, in the size and
/// color of [style], or of the text around it.
InlineSpan dictationIconSpan([TextStyle? style]) => WidgetSpan(
  alignment: PlaceholderAlignment.middle,
  child: SelectionContainer.disabled(child: _DictationIcon(style)),
);

class _DictationIcon extends StatelessWidget {
  const _DictationIcon(this.style);

  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final text = DefaultTextStyle.of(context).style.merge(style);
    final size = text.fontSize ?? 14;
    return Padding(
      padding: EdgeInsetsDirectional.only(end: size * 0.25),
      child: Icon(
        Symbols.mic,
        size: size * 1.15,
        color: text.color,
        semanticLabel: context.v2L10n.messageDictated,
      ),
    );
  }
}
