import 'dart:math';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../shared/l10n/l10n_context.dart';
import '../../shared/rendering/reading_place.dart';
import 'message_image_share.dart';
import 'session_timeline_projection.dart';

/// Folds a long prompt (#674): drawn taller than [_maxLines] lines of its own
/// text it shows the first [_foldedLines], the last two fading out, with a
/// button under them that opens it in place.
///
/// The text is always laid out whole and only clipped, so its Markdown, its
/// selection and its search are those of the whole message.
class SessionPromptFold extends StatefulWidget {
  const SessionPromptFold({
    super.key,
    required this.storageKey,
    required this.style,
    required this.child,
    this.autoExpand = false,
  });

  static const int _maxLines = 12;
  static const int _foldedLines = 8;

  /// Names what the reader opened in the [PageStorage] around it.
  final Object storageKey;

  /// The running text's style, whose line is the measure.
  final TextStyle? style;

  /// Opens it, as when a search finds it.
  final bool autoExpand;
  final Widget child;

  @override
  State<SessionPromptFold> createState() => _SessionPromptFoldState();
}

class _SessionPromptFoldState extends State<SessionPromptFold> {
  final _fold = GlobalKey();
  bool _open = false;
  bool _restored = false;

  /// Whether the text is long enough to fold, known once it is laid out.
  bool _tall = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_restored) return;
    _restored = true;
    final saved = PageStorage.maybeOf(
      context,
    )?.readState(context, identifier: widget.storageKey);
    _open = saved == true;
    if (widget.autoExpand && !_open) _setOpen(true);
  }

  @override
  void didUpdateWidget(covariant SessionPromptFold old) {
    super.didUpdateWidget(old);
    if (widget.autoExpand && !old.autoExpand && !_open) _setOpen(true);
  }

  void _setOpen(bool value) {
    _open = value;
    PageStorage.maybeOf(
      context,
    )?.writeState(context, value, identifier: widget.storageKey);
  }

  void _toggle() {
    final fold = _fold.currentContext!;
    // The first line stays where it is, except when closing takes it from
    // above the list: then the button does.
    final by = _open && startsAboveList(fold)
        ? -(fold.findRenderObject()! as _RenderFold).hidden
        : 0.0;
    if (SessionTimelineScope.maybeOf(context) case final timeline?) {
      timeline.onReaderResize(context, by);
    } else {
      scrollListBy(context, by);
    }
    setState(() => _setOpen(!_open));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.v2L10n;
    final scaler = MediaQuery.textScalerOf(context);
    final label = Theme.of(context).textTheme.labelLarge;
    final whole = MessageImageScope.of(context);
    final room = whole
        ? 0.0
        : max(
            kMinInteractiveDimension,
            scaler.scale(label?.fontSize ?? 14) * (label?.height ?? 1.5) + 16,
          );
    final folded = !_open && !whole;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        _Fold(
          key: _fold,
          line:
              scaler.scale(widget.style?.fontSize ?? 16) *
              (widget.style?.height ?? 1.5),
          folded: folded,
          room: room,
          minWidth: scaler.scale(160),
          onTall: (tall) {
            if (mounted && tall != _tall) setState(() => _tall = tall);
          },
          child: ExcludeFocus(excluding: _tall && folded, child: widget.child),
        ),
        if (_tall && !whole)
          PositionedDirectional(
            start: 0,
            end: 0,
            bottom: 0,
            height: room,
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              // Its label is no part of the message.
              child: SelectionContainer.disabled(
                child: MergeSemantics(
                  child: Semantics(
                    expanded: _open,
                    child: TextButton(
                      key: const ValueKey('prompt-fold'),
                      onPressed: _toggle,
                      child: Text(
                        _open
                            ? l10n.chatMessageShowLess
                            : l10n.chatMessageShowMore,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _Fold extends SingleChildRenderObjectWidget {
  const _Fold({
    super.key,
    required this.line,
    required this.folded,
    required this.room,
    required this.minWidth,
    required this.onTall,
    required super.child,
  });

  /// The height of a line of the text.
  final double line;
  final bool folded;

  /// The height kept under a long text for the button.
  final double room;

  /// The least width of a long text, for the button's label.
  final double minWidth;

  /// Told after the frame in which the text became, or stopped being, long.
  final ValueChanged<bool> onTall;

  @override
  _RenderFold createRenderObject(BuildContext context) => _RenderFold(this);

  @override
  void updateRenderObject(BuildContext context, _RenderFold renderObject) =>
      renderObject.config = this;
}

class _RenderFold extends RenderProxyBox {
  _RenderFold(this._config);

  _Fold _config;
  set config(_Fold value) {
    final old = _config;
    _config = value;
    if (old.line != value.line ||
        old.folded != value.folded ||
        old.room != value.room ||
        old.minWidth != value.minWidth) {
      markNeedsLayout();
    }
  }

  bool _tall = false;
  bool _reported = false;
  bool _clipped = false;
  final _clip = LayerHandle<ClipRectLayer>();

  double get _foldedHeight => SessionPromptFold._foldedLines * _config.line;

  /// How much of the text folding hides.
  double get hidden => _tall ? child!.size.height - _foldedHeight : 0;

  @override
  void performLayout() {
    final child = this.child!;
    final loose = constraints.copyWith(
      minHeight: 0,
      maxHeight: double.infinity,
    );
    child.layout(loose, parentUsesSize: true);
    // Half a pixel for the rounding of the lines.
    _tall =
        child.size.height > SessionPromptFold._maxLines * _config.line + 0.5;
    final minWidth = min(_config.minWidth, constraints.maxWidth);
    if (_tall && child.size.width < minWidth) {
      child.layout(loose.copyWith(minWidth: minWidth), parentUsesSize: true);
    }
    final clipped = _tall && _config.folded;
    if (clipped != _clipped) {
      _clipped = clipped;
      markNeedsCompositingBitsUpdate();
      markNeedsSemanticsUpdate();
    }
    size = constraints.constrain(
      Size(
        child.size.width,
        (clipped ? _foldedHeight : child.size.height) +
            (_tall ? _config.room : 0),
      ),
    );
    if (_tall != _reported) {
      _reported = _tall;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (attached) _config.onTall(_reported);
      });
    }
  }

  @override
  Size computeDryLayout(BoxConstraints constraints) {
    final text = child!.getDryLayout(
      constraints.copyWith(minHeight: 0, maxHeight: double.infinity),
    );
    final tall = text.height > SessionPromptFold._maxLines * _config.line + 0.5;
    return constraints.constrain(
      !tall
          ? text
          : Size(
              max(text.width, _config.minWidth),
              (_config.folded ? _foldedHeight : text.height) + _config.room,
            ),
    );
  }

  Rect get _shown => Rect.fromLTWH(0, 0, size.width, _foldedHeight);

  @override
  bool get alwaysNeedsCompositing => _clipped;

  @override
  void paint(PaintingContext context, Offset offset) {
    if (!_clipped) {
      layer = null;
      _clip.layer = null;
      super.paint(context, offset);
      return;
    }
    final shown = _shown;
    final fade = (layer as ShaderMaskLayer?) ?? ShaderMaskLayer();
    fade
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Colors.white, Colors.transparent],
        stops: [1 - 2 / SessionPromptFold._foldedLines, 1],
      ).createShader(shown)
      ..maskRect = shown.shift(offset)
      ..blendMode = BlendMode.dstIn;
    layer = fade;
    context.pushLayer(fade, (context, offset) {
      _clip.layer = context.pushClipRect(
        needsCompositing,
        offset,
        shown,
        super.paint,
        oldLayer: _clip.layer,
      );
    }, offset);
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      !(_clipped && position.dy >= _foldedHeight) &&
      super.hitTestChildren(result, position: position);

  @override
  Rect? describeApproximatePaintClip(RenderObject child) =>
      _clipped ? _shown : null;

  @override
  void dispose() {
    _clip.layer = null;
    super.dispose();
  }
}
