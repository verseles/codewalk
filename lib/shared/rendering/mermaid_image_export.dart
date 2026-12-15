import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:mermaid_core/mermaid_core.dart' as core;
import 'package:mermaid_flutter/mermaid_flutter.dart';
import 'package:provider/provider.dart';

import '../l10n/l10n_context.dart';
import '../media/message_image.dart';
import '../widgets/app_snack_bar.dart';

/// How a diagram's image leaves the app (#593): saved through a file
/// dialog on desktop, shared on Android and iOS (DeX included); none where
/// there is no sink (the Web).
MessageImageMode _mode(MessageImageSink? sink) {
  if (kIsWeb || sink == null || sink.mode == MessageImageMode.none) {
    return MessageImageMode.none;
  }
  return switch (defaultTargetPlatform) {
    TargetPlatform.android || TargetPlatform.iOS => MessageImageMode.share,
    _ => MessageImageMode.save,
  };
}

/// Draws the whole [scene], not just its visible part, at [ratio] on
/// [background], with the #540 margin.
Future<Uint8List?> _rasterize(
  core.RenderScene scene, {
  required double ratio,
  required Color background,
}) async {
  final size = ui.Size(scene.size.width, scene.size.height);
  final width = ((size.width + 2 * messageImagePadding) * ratio).ceil();
  final height = ((size.height + 2 * messageImagePadding) * ratio).ceil();
  if (width > messageImageMaxWidth ||
      height > messageImageMaxHeight ||
      width * height > messageImageMaxPixels) {
    return null;
  }
  final recorder = ui.PictureRecorder();
  ui.Picture? picture;
  ui.Image? image;
  try {
    final canvas = Canvas(recorder)
      ..drawRect(
        Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
        Paint()..color = background,
      )
      ..scale(ratio)
      ..translate(messageImagePadding, messageImagePadding);
    ScenePainter(scene).paint(canvas, size);
    picture = recorder.endRecording();
    image = await picture.toImage(width, height);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    return data?.buffer.asUint8List();
  } finally {
    image?.dispose();
    picture?.dispose();
    if (recorder.isRecording) recorder.endRecording().dispose();
  }
}

class MermaidImageButton extends StatefulWidget {
  const MermaidImageButton({
    super.key,
    required this.scene,
    this.compact = false,
  });
  final core.RenderScene scene;
  final bool compact;

  @override
  State<MermaidImageButton> createState() => _MermaidImageButtonState();
}

class _MermaidImageButtonState extends State<MermaidImageButton> {
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    final sink = context.watch<MessageImageSink?>();
    final mode = _mode(sink);
    if (sink == null || mode == MessageImageMode.none) {
      return const SizedBox.shrink();
    }
    final save = mode == MessageImageMode.save;
    final l10n = context.v2L10n;
    return IconButton(
      key: const ValueKey('mermaid-export-image'),
      icon: Icon(
        save ? Symbols.download : Symbols.share,
        size: widget.compact ? 18 : null,
      ),
      tooltip: save ? l10n.mermaidSaveImage : l10n.mermaidShareImage,
      visualDensity: widget.compact ? VisualDensity.compact : null,
      onPressed: _busy ? null : () => _export(sink, save),
    );
  }

  Future<void> _export(MessageImageSink sink, bool save) async {
    if (_busy) return;
    final scene = widget.scene;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final l10n = context.v2L10n;
    final ratio = messageImageRatio(
      Size(scene.size.width, scene.size.height),
      devicePixelRatio: MediaQuery.devicePixelRatioOf(context),
    );
    if (ratio == null) {
      showAppSnackBar(messenger, l10n.messageImageTooLong);
      return;
    }
    final box = context.findRenderObject() as RenderBox;
    final origin = box.localToGlobal(Offset.zero) & box.size;
    // The surface the diagram's colors were chosen for (#624).
    final surface = Theme.of(context).colorScheme.surface;
    setState(() => _busy = true);
    var outcome = MessageImageOutcome.failed;
    try {
      final png = await _rasterize(
        scene,
        ratio: ratio,
        background: Color.alphaBlend(
          Color(scene.background?.value ?? 0),
          surface,
        ),
      );
      if (png != null) {
        outcome = await sink.deliver(
          png,
          fileName: messageImageFileName(DateTime.now(), diagram: true),
          origin: origin,
          save: save,
        );
      }
    } on Object {
      outcome = MessageImageOutcome.failed;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    switch (outcome) {
      case MessageImageOutcome.saved:
        showAppSnackBar(messenger, l10n.messageImageSaved);
      case MessageImageOutcome.failed:
        showAppSnackBar(messenger, l10n.messageImageFailed);
      case MessageImageOutcome.shared || MessageImageOutcome.cancelled:
        break;
    }
  }
}
