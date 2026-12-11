import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

/// A composer draft that paints the mentions picked from the `@` list with
/// a tinted background (#603), so a reference reads as one. Typed text that
/// was never picked stays plain: only what is sent as a reference shows.
///
/// [ComposerCompletionController] keeps [mentions] in step with the text;
/// a span edited until it no longer reads `@<label>` is not painted.
class ComposerTextController extends TextEditingController {
  ComposerTextController({super.text});

  /// The picked mentions and their spans; setting them repaints nothing by
  /// itself, as the composer rebuilds whenever they change.
  List<MentionRef> mentions = const [];

  /// Whether the field shows a picked mention now.
  bool get hasMentions => _painted(text).isNotEmpty;

  /// The spans to paint in [text]: in range, still reading `@<label>`, and
  /// not overlapping one another.
  List<(int, int)> _painted(String text) {
    final spans = <(int, int)>[
      for (final mention in mentions)
        if (mention.start case final start?)
          if (mention.end case final end?)
            if (end <= text.length &&
                start < end &&
                text.substring(start, end) == '@${mention.label}')
              (start, end),
    ]..sort((a, b) => a.$1.compareTo(b.$1));
    final kept = <(int, int)>[];
    for (final span in spans) {
      if (kept.isEmpty || span.$1 >= kept.last.$2) kept.add(span);
    }
    return kept;
  }

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final text = this.text;
    final spans = _painted(text);
    if (spans.isEmpty) {
      return super.buildTextSpan(
        context: context,
        style: style,
        withComposing: withComposing,
      );
    }
    final scheme = Theme.of(context).colorScheme;
    final highlight = TextStyle(
      backgroundColor: scheme.secondaryContainer,
      color: scheme.onSecondaryContainer,
    );
    const underline = TextStyle(decoration: TextDecoration.underline);
    final composing = withComposing && value.isComposingRangeValid
        ? value.composing
        : TextRange.empty;
    final cuts = <int>{
      0,
      text.length,
      for (final (start, end) in spans) ...[start, end],
      if (composing.isValid) ...[composing.start, composing.end],
    }.toList()..sort();
    return TextSpan(
      style: style,
      children: [
        for (var i = 0; i + 1 < cuts.length; i++)
          if (cuts[i] < cuts[i + 1])
            TextSpan(
              text: text.substring(cuts[i], cuts[i + 1]),
              style: _segmentStyle(
                spans.any((s) => s.$1 <= cuts[i] && cuts[i + 1] <= s.$2)
                    ? highlight
                    : null,
                composing.isValid &&
                        composing.start <= cuts[i] &&
                        cuts[i + 1] <= composing.end
                    ? underline
                    : null,
              ),
            ),
      ],
    );
  }

  static TextStyle? _segmentStyle(TextStyle? mention, TextStyle? composing) =>
      mention == null ? composing : mention.merge(composing);
}
