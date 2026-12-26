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
        if (_open && _target.contains(position)) {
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
    _over.value = open && _target.contains(position);
    _port?.accept(this, _over.value);
    final shown = open && !_mayBeText;
    if (shown != _portal.isShowing) shown ? _portal.show() : _portal.hide();
  }

  RenderBox? get _box {
    final box = context.findRenderObject();
    return box is RenderBox && box.attached && box.hasSize ? box : null;
  }

  /// Whether files would go in: they are taken, can be kept, and the composer
  /// is there to be touched. A hidden page or a dialog leaves no part of it;
  /// a passing message covers only some.
  bool get _open {
    if (!widget.accepts || context.read<AttachmentBlobRepository?>() == null) {
      return false;
    }
    final box = _box;
    if (box == null) return false;
    final view = View.of(context).viewId;
    final inside = (Offset.zero & box.size).deflate(6);
    return [
      inside.center,
      inside.centerLeft,
      inside.centerRight,
      inside.topCenter,
      inside.bottomCenter,
    ].any((point) {
      final result = HitTestResult();
      WidgetsBinding.instance.hitTestInView(
        result,
        box.localToGlobal(point),
        view,
      );
      return result.path.any((entry) => identical(entry.target, box));
    });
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
