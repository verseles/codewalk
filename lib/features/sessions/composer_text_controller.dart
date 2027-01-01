import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart'
    show RenderEditable, RenderEditablePainter;

/// Takes a project file as an `@` mention from outside the field (#786).
abstract interface class ComposerFileMentions {
  bool get takesFiles;

  /// The field takes no writing now: a send runs, or the server is offline.
  bool get held;

  /// Whether the mention was added.
  bool mentionFile(String path);
}

/// A composer draft that paints the mentions picked from the `@` list with
/// a tinted, rounded background (#603), so a reference reads as one. Typed
/// text that was never picked stays plain: only what is sent as a reference
/// shows. The text takes the tint's color here; [ComposerMentionPaint]
/// draws the background beneath it.
///
/// [ComposerCompletionController] keeps [mentions] in step with the text;
/// a span edited until it no longer reads `@<label>` is not painted.
class ComposerTextController extends TextEditingController {
  ComposerTextController({super.text});

  /// The picked mentions and their spans; setting them repaints nothing by
  /// itself, as the composer rebuilds whenever they change.
  List<MentionRef> mentions = const [];

  /// The composer now showing this draft, if any.
  ComposerFileMentions? fileMentions;

  /// Adds a project file as an `@` mention; null while no composer shows this
  /// draft or it takes no files.
  bool Function(String path)? get mentionFile {
    final composer = fileMentions;
    return composer != null && composer.takesFiles && !composer.held
        ? composer.mentionFile
        : null;
  }

  /// Whether the mic wrote part of this draft (#659): its prompt is sent with
  /// the dictation mark, which the field never shows. Setting it notifies
  /// nobody, so it is set before the text it belongs to; a field left without
  /// words forgets it.
  bool dictated = false;

  @override
  set value(TextEditingValue newValue) {
    if (newValue.text.trim().isEmpty) dictated = false;
    super.value = newValue;
  }

  /// Whether the field shows a picked mention now.
  bool get hasMentions => _painted(text).isNotEmpty;

  /// The spans of [text] painted as mentions, in order.
  List<(int, int)> get paintedMentions => _painted(text);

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
    final highlight = TextStyle(color: scheme.onSecondaryContainer);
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

/// [ComposerTextController.dictated] for a field typed as a plain
/// controller, which holds no such record.
extension DictatedDraft on TextEditingController {
  bool get hasDictation => switch (this) {
    ComposerTextController(:final dictated) => dictated,
    _ => false,
  };

  set hasDictation(bool dictated) {
    if (this case final ComposerTextController field) field.dictated = dictated;
  }
}

/// Draws the rounded tint of the mentions [controller] paints beneath the
/// text of the field in [child] (#603): a background on the field's own
/// layout, so the text, caret and selection keep their places.
class ComposerMentionPaint extends StatefulWidget {
  const ComposerMentionPaint({
    super.key,
    required this.controller,
    required this.child,
  });

  final TextEditingController controller;
  final Widget child;

  @override
  State<ComposerMentionPaint> createState() => _ComposerMentionPaintState();
}

class _ComposerMentionPaintState extends State<ComposerMentionPaint> {
  final _painter = _MentionBackgroundPainter();
  RenderEditable? _target;

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    _painter.update(
      controller is ComposerTextController ? controller : null,
      Theme.of(context).colorScheme.secondaryContainer,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) => _attach());
    return widget.child;
  }

  /// Gives the field's text box the painter once it is laid out.
  void _attach() {
    if (!mounted) return;
    final current = _target;
    if (current != null && current.attached) return;
    RenderEditable? found;
    void visit(Element element) {
      if (found != null) return;
      if (element case StatefulElement(:final EditableTextState state)) {
        found = state.renderEditable;
        return;
      }
      element.visitChildElements(visit);
    }

    context.visitChildElements(visit);
    if (identical(found, current)) return;
    if (current != null && identical(current.painter, _painter)) {
      current.painter = null;
    }
    _target = found?..painter = _painter;
  }

  @override
  void dispose() {
    // The field usually goes first, its text box with it.
    final target = _target;
    if (target != null &&
        target.attached &&
        identical(target.painter, _painter)) {
      target.painter = null;
    }
    _painter.dispose();
    super.dispose();
  }
}

/// A rounded tint 1 logical pixel wider than each line of a mention.
final class _MentionBackgroundPainter extends RenderEditablePainter {
  static const _radius = Radius.circular(5);
  static const _side = 1.0;

  ComposerTextController? _controller;
  Color? _color;
  final _paint = Paint();

  /// Follows [controller], whose text and selection move the tint, and
  /// repaints, since its mentions change without notifying.
  void update(ComposerTextController? controller, Color color) {
    if (!identical(controller, _controller)) {
      _controller?.removeListener(notifyListeners);
      _controller = controller?..addListener(notifyListeners);
    }
    _color = color;
    notifyListeners();
  }

  @override
  void paint(Canvas canvas, Size size, RenderEditable renderEditable) {
    final controller = _controller;
    final color = _color;
    if (controller == null || color == null) return;
    final selection = controller.selection;
    _paint.color = color;
    for (final (start, end) in controller.paintedMentions) {
      // A selection across the mention shows instead of the tint.
      if (selection.isValid &&
          !selection.isCollapsed &&
          selection.start < end &&
          start < selection.end) {
        continue;
      }
      final boxes = renderEditable.getBoxesForSelection(
        TextSelection(baseOffset: start, extentOffset: end),
      );
      for (final box in boxes) {
        canvas.drawRRect(
          RRect.fromLTRBR(
            box.left - _side,
            box.top,
            box.right + _side,
            box.bottom,
            _radius,
          ),
          _paint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(RenderEditablePainter? oldDelegate) => true;

  @override
  void dispose() {
    _controller?.removeListener(notifyListeners);
    super.dispose();
  }
}
