import 'dart:convert';

import 'package:flutter/gestures.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:markdown/markdown.dart' as md;

import '../l10n/l10n_context.dart';
import '../theme/app_shapes.dart';
import '../theme/conversation_fonts.dart';

/// Inline code (`like this`) that copies itself on a tap (#492). It returns
/// a plain `Text.rich`, which the Markdown builder merges into the paragraph
/// so the code flows with the words around it. Fenced blocks keep their own
/// copy button: their `pre` builder draws them from the element's text.
class InlineCodeCopyBuilder extends MarkdownElementBuilder {
  InlineCodeCopyBuilder({
    this.recognizerFor,
    required this.linked,
    this.onReply,
  });

  /// The tap recognizer for one code text, owned by the caller.
  /// Copies a code span on a tap; code stays plain when null.
  final GestureRecognizer Function(String code)? recognizerFor;

  /// For each `code` element of the parsed body, in document order, whether
  /// it sits inside a link's text; such code keeps the link's tap.
  final List<bool> linked;

  /// Sends an offered reply (#635); null where replies copy like any other
  /// code.
  final ValueChanged<String>? onReply;
  var _next = 0;

  @override
  Widget? visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) {
    // Every parse visits the same code elements in the same order, and the
    // body may parse more than once with one builder (a theme change does),
    // so the flags wrap around.
    final inLink = linked.isNotEmpty && linked[_next % linked.length];
    _next++;
    final code = element.textContent;
    if (code.isEmpty || inLink) return null;
    final reply = onReply;
    if (reply != null && element.attributes['reply'] == '1') {
      final base = parentStyle?.merge(preferredStyle) ?? preferredStyle;
      // A widget of its own beside the text, not a span in it: the paragraph
      // forces every line to one height, which a button would overflow.
      return _ReplyButton(
        text: code,
        // The words around it, not the code's font.
        style: base == null
            ? null
            : withOpticalSize(
                context,
                base.copyWith(
                  fontFamily: parentStyle?.fontFamily,
                  fontFamilyFallback:
                      parentStyle?.fontFamilyFallback ?? const [],
                  fontFeatures: parentStyle?.fontFeatures ?? const [],
                  backgroundColor: Colors.transparent,
                ),
              ),
        onTap: () => reply(code),
      );
    }
    final copy = recognizerFor;
    if (copy == null) return null;
    return Text.rich(
      TextSpan(
        text: code,
        style: parentStyle?.merge(preferredStyle) ?? preferredStyle,
        recognizer: copy(code),
        mouseCursor: SystemMouseCursors.click,
      ),
    );
  }
}

/// An offered reply as a compact 3D button that flows with the text (#637,
/// #755): a solid edge under it, into which it sinks while pressed. A long
/// one wraps inside itself.
class _ReplyButton extends StatefulWidget {
  const _ReplyButton({required this.text, this.style, required this.onTap});

  final String text;
  final TextStyle? style;
  final VoidCallback onTap;

  @override
  State<_ReplyButton> createState() => _ReplyButtonState();
}

class _ReplyButtonState extends State<_ReplyButton> {
  static const _edge = 3.0;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = widget.text;
    return Padding(
      // With the edge, as much above as below.
      padding: const EdgeInsets.fromLTRB(2, 2, 2, 1),
      child: Semantics(
        container: true,
        button: true,
        label: '${context.v2L10n.replySendLabel}: $text',
        excludeSemantics: true,
        onTap: widget.onTap,
        // The edge is a part of the button too.
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          onTapDown: (_) => setState(() => _pressed = true),
          onTapUp: (_) => setState(() => _pressed = false),
          onTapCancel: () => setState(() => _pressed = false),
          child: Stack(
            children: [
              Positioned.fill(
                top: _edge,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    // Darker than the button in a light theme, lighter in a
                    // dark one.
                    color: Color.lerp(
                      scheme.secondaryContainer,
                      scheme.brightness == Brightness.light
                          ? Colors.black
                          : Colors.white,
                      0.28,
                    ),
                    borderRadius: AppShapes.borderSmall,
                  ),
                ),
              ),
              AnimatedPadding(
                duration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : const Duration(milliseconds: 60),
                padding: _pressed
                    ? const EdgeInsets.only(top: _edge)
                    : const EdgeInsets.only(bottom: _edge),
                child: Material(
                  color: scheme.secondaryContainer,
                  borderRadius: AppShapes.borderSmall,
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    key: ValueKey('reply-button-$text'),
                    onTap: widget.onTap,
                    onHighlightChanged: (pressed) =>
                        setState(() => _pressed = pressed),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      child: Text(
                        text,
                        style: (widget.style ?? const TextStyle()).copyWith(
                          color: scheme.onSecondaryContainer,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// For each `code` element of [source] parsed as the Markdown body parses it
/// ([extensionSet], lines split the same way), in document order, whether it
/// sits inside a link's text, as in [`name`](url) or a reference link.
List<bool> inlineCodeInLinks(String source, md.ExtensionSet extensionSet) {
  if (!source.contains('`') || !source.contains('[')) return const [];
  final nodes = md.Document(
    extensionSet: extensionSet,
    encodeHtml: false,
  ).parseLines(const LineSplitter().convert(source));
  final flags = <bool>[];
  void visit(List<md.Node>? nodes, bool inLink) {
    for (final node in nodes ?? const <md.Node>[]) {
      if (node is! md.Element) continue;
      if (node.tag == 'code') flags.add(inLink);
      visit(node.children, inLink || node.tag == 'a');
    }
  }

  visit(nodes, false);
  return flags;
}
