import 'dart:async';
import 'dart:math';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:provider/provider.dart';

import '../../shared/l10n/l10n_context.dart';
import '../../shared/media/incoming_files.dart';
import '../../shared/sessions/session_attachments.dart';
import '../../shared/theme/app_surface_tokens.dart';
import 'composer_attachments_controller.dart';
import 'composer_incoming.dart';

/// Whether what [context] draws is there to be touched, at least in part: its
/// page is shown, and no dialog or panel covers it whole.
bool composerInReach(BuildContext context) {
  final box = _boxOf(context);
  if (box == null) return false;
  final view = View.of(context).viewId;
  final inside = (Offset.zero & box.size).deflate(6);
  return [
    inside.center,
    inside.centerLeft,
    inside.centerRight,
    inside.topCenter,
    inside.bottomCenter,
  ].any((point) => _under(box.localToGlobal(point), view).contains(box));
}

RenderBox? _boxOf(BuildContext context) {
  final box = context.findRenderObject();
  return box is RenderBox && box.attached && box.hasSize ? box : null;
}

List<RenderObject> _under(Offset position, int view) {
  final result = HitTestResult();
  WidgetsBinding.instance.hitTestInView(result, position, view);
  return [
    for (final entry in result.path)
      if (entry.target case final RenderObject target) target,
  ];
}

/// Takes files dragged from other apps over the composer, its [child] (#738).
///
/// While files are over the window it says where to drop them, over the
/// composer and as high as an easy target needs, without moving anything. It
/// offers nothing where they would not go in: [accepts] is off, or something
/// covers the composer.
class ComposerDropZone extends StatefulWidget {
  const ComposerDropZone({
    super.key,
    required this.attachments,
    required this.accepts,
    required this.child,
  });

  final ComposerAttachmentsController attachments;
  final bool accepts;
  final Widget child;

  /// What a [MetaData] says of a list open above the composer, in its own
  /// column: it takes no files, though the target reaches over it.
  static const closed = #composerDropClosed;

  /// The least height of the target.
  static const minTarget = 96.0;

  @override
  State<ComposerDropZone> createState() => _ComposerDropZoneState();
}

class _ComposerDropZoneState extends State<ComposerDropZone> {
  final _portal = OverlayPortalController();
  final _over = ValueNotifier(false);
  IncomingFilesPort? _port;
  StreamSubscription<IncomingDragEvent>? _drags;

  /// Where the files are, while they are over the window.
  Offset? _position;
  bool _mayBeText = false;

  @override
  void initState() {
    super.initState();
    _port = context.read<IncomingFilesPort?>();
    _drags = _port?.drags.listen(_told);
  }

  @override
  void didUpdateWidget(ComposerDropZone old) {
    super.didUpdateWidget(old);
    // Files held still while the composer stops, or starts, taking them.
    if (_position != null && old.accepts != widget.accepts) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _judge();
      });
    }
  }

  @override
  void dispose() {
    unawaited(_drags?.cancel());
    _port?.accept(this, false);
    _over.dispose();
    super.dispose();
  }

  void _told(IncomingDragEvent event) {
    switch (event) {
      case IncomingDragOver(:final position, :final mayBeText):
        _position = position;
        _mayBeText = mayBeText;
      case IncomingDragLeft():
        _position = null;
      case IncomingDropped(:final position):
        _position = null;
        if (_open && _takes(position)) {
          final batch = event.take();
          if (batch != null) {
            unawaited(stageIncoming(context, widget.attachments, batch));
          }
        }
    }
    _judge();
  }

  void _judge() {
    final position = _position;
    final open = position != null && _open;
    _over.value = open && _takes(position);
    _port?.accept(this, _over.value);
    final shown = open && !_mayBeText;
    if (shown != _portal.isShowing) shown ? _portal.show() : _portal.hide();
  }

  RenderBox? get _box => _boxOf(context);

  /// Whether files would go in: they are taken, can be kept, and the composer
  /// is there to be touched. A hidden page or a dialog leaves no part of it.
  bool get _open {
    if (!widget.accepts || context.read<AttachmentBlobRepository?>() == null) {
      return false;
    }
    return composerInReach(context);
  }

  /// Whether files let go at [position] go in: it is on the target, and what
  /// is there is the composer, or the page behind the target's strip above it.
  /// A panel, a list or a message there keeps its own place.
  bool _takes(Offset position) {
    final box = _box;
    if (box == null || !_target.contains(position)) return false;
    final under = _under(position, View.of(context).viewId);
    if (under.any(
      (at) => at is RenderMetaData && at.metaData == ComposerDropZone.closed,
    )) {
      return false;
    }
    return under.contains(box) ||
        under.isEmpty ||
        !_paintsOver(under.first, box);
  }

  /// Whether [other] comes after [box] where their ancestors part, as what is
  /// drawn on top does.
  static bool _paintsOver(RenderObject other, RenderObject box) {
    List<RenderObject> line(RenderObject object) => [
      for (RenderObject? at = object; at != null; at = at.parent) at,
    ].reversed.toList();
    final a = line(other);
    final b = line(box);
    var i = 0;
    while (i < a.length && i < b.length && identical(a[i], b[i])) {
      i++;
    }
    if (i == 0 || i == a.length || i == b.length) return false;
    RenderObject? last;
    a[i - 1].visitChildren((child) {
      if (identical(child, a[i]) || identical(child, b[i])) last = child;
    });
    return identical(last, a[i]);
  }

  Rect get _target {
    final box = _box;
    return box == null
        ? Rect.zero
        : _grown(box.localToGlobal(Offset.zero) & box.size);
  }

  static Rect _grown(Rect composer) => Rect.fromLTRB(
    composer.left,
    max(0, min(composer.top, composer.bottom - ComposerDropZone.minTarget)),
    composer.right,
    composer.bottom,
  );

  Widget _sign(BuildContext context, OverlayChildLayoutInfo info) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final sign = Positioned.fromRect(
      rect: _grown(
        MatrixUtils.transformRect(
          info.childPaintTransform,
          Offset.zero & info.childSize,
        ),
      ),
      child: IgnorePointer(
        child: ValueListenableBuilder(
          valueListenable: _over,
          builder: (context, over, label) => AnimatedContainer(
            key: const ValueKey('composer-drop-here'),
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 120),
            decoration: BoxDecoration(
              color: over ? scheme.primaryContainer : scheme.surfaceContainer,
              borderRadius: theme.surfaceTokens.cardRadius,
              border: Border.all(
                color: over ? scheme.primary : scheme.outline,
                width: 2,
              ),
            ),
            child: IconTheme.merge(
              data: IconThemeData(
                color: over ? scheme.onPrimaryContainer : scheme.onSurface,
              ),
              child: DefaultTextStyle.merge(
                style: theme.textTheme.titleSmall?.copyWith(
                  color: over ? scheme.onPrimaryContainer : scheme.onSurface,
                ),
                child: label!,
              ),
            ),
          ),
          child: Semantics(
            liveRegion: true,
            container: true,
            child: Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Symbols.place_item),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        context.v2L10n.composerDropHere,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    return Stack(children: [sign]);
  }

  @override
  Widget build(BuildContext context) => OverlayPortal.overlayChildLayoutBuilder(
    controller: _portal,
    overlayChildBuilder: _sign,
    child: widget.child,
  );
}
