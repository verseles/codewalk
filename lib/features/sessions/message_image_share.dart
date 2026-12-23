import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:provider/provider.dart';

import '../../shared/l10n/l10n_context.dart';
import '../../shared/media/message_image.dart';
import '../../shared/rendering/reading_place.dart';
import '../../shared/widgets/app_snack_bar.dart';

/// Draws [boundary] at [ratio] on [background], with the margin.
@visibleForTesting
Future<Uint8List?> captureMessageImage(
  RenderRepaintBoundary boundary, {
  required double ratio,
  required Color background,
}) async {
  final content = await boundary.toImage(pixelRatio: ratio);
  ui.Image? composed;
  ui.Picture? picture;
  try {
    // The capture rounds its own size up: the margin gives way so the
    // image never passes its limits.
    final margin = (2 * messageImagePadding * ratio).round();
    final width = min(content.width + margin, messageImageMaxWidth.toInt());
    final height = min(content.height + margin, messageImageMaxHeight.toInt());
    final recorder = ui.PictureRecorder();
    Canvas(recorder)
      ..drawRect(
        Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
        Paint()..color = background,
      )
      ..drawImage(
        content,
        Offset((width - content.width) / 2, (height - content.height) / 2),
        Paint(),
      );
    picture = recorder.endRecording();
    composed = await picture.toImage(width, height);
    final data = await composed.toByteData(format: ui.ImageByteFormat.png);
    return data?.buffer.asUint8List();
  } finally {
    picture?.dispose();
    content.dispose();
    composed?.dispose();
  }
}

/// Whether this platform shares or saves a message's image; none without
/// a way to.
MessageImageMode messageImageMode(BuildContext context) =>
    Provider.of<MessageImageSink?>(context, listen: false)?.mode ??
    MessageImageMode.none;

/// Tells what a message leaves out of sight, as a folded prompt, to draw it
/// whole while its image is taken.
class MessageImageScope extends InheritedNotifier<ValueNotifier<bool>> {
  const MessageImageScope({
    super.key,
    required ValueNotifier<bool> super.notifier,
    required super.child,
  });

  /// Whether the message of [context] is being drawn whole now.
  static bool of(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<MessageImageScope>()
          ?.notifier!
          .value ??
      false;
}

/// Shares, or saves, the image of the message [context] is in: the nearest
/// repaint boundary above it, which holds the message alone.
Future<void> shareMessageImage(BuildContext context) async {
  final sink = Provider.of<MessageImageSink?>(context, listen: false);
  final boundary = context
      .findAncestorRenderObjectOfType<RenderRepaintBoundary>();
  final messenger = ScaffoldMessenger.maybeOf(context);
  final l10n = context.v2L10n;
  var background = Theme.of(context).colorScheme.surface;
  var devicePixelRatio = MediaQuery.devicePixelRatioOf(context);
  var screen = Offset.zero & MediaQuery.sizeOf(context);
  final list = Scrollable.maybeOf(context)?.context;
  if (sink == null || boundary == null) {
    showAppSnackBar(messenger, l10n.messageImageFailed);
    return;
  }
  // The bar that ran this is gone from the next frame on, and the message is
  // whole in that one, a growth no list follows.
  const ReaderResizeNotification().dispatch(context);
  final whole = context
      .getInheritedWidgetOfExactType<MessageImageScope>()
      ?.notifier;
  whole?.value = true;
  await WidgetsBinding.instance.endOfFrame;
  if (!boundary.attached || !boundary.hasSize) {
    if (context.mounted) whole?.value = false;
    showAppSnackBar(messenger, l10n.messageImageFailed);
    return;
  }
  // The screen as it is now, after a rotation or a move to another display.
  if (context.mounted) {
    background = Theme.of(context).colorScheme.surface;
    devicePixelRatio = MediaQuery.devicePixelRatioOf(context);
    screen = Offset.zero & MediaQuery.sizeOf(context);
  }
  // The list's visible part, so the sheet never points at the header or
  // the composer.
  final listBox = list != null && list.mounted ? list.findRenderObject() : null;
  if (listBox is RenderBox && listBox.attached && listBox.hasSize) {
    screen = screen.intersect(
      listBox.localToGlobal(Offset.zero) & listBox.size,
    );
  }
  // The message as it is now drawn, after any change of size meanwhile.
  final ratio = messageImageRatio(
    boundary.size,
    devicePixelRatio: devicePixelRatio,
  );
  if (ratio == null) {
    if (context.mounted) whole?.value = false;
    showAppSnackBar(messenger, l10n.messageImageTooLong);
    return;
  }
  // Where the share sheet points: the message's visible part, read before
  // the capture, as the list may move it meanwhile.
  final shown = (boundary.localToGlobal(Offset.zero) & boundary.size).intersect(
    screen,
  );
  final origin = shown.width > 0 && shown.height > 0
      ? shown
      : Rect.fromCenter(center: screen.center, width: 1, height: 1);
  Uint8List? png;
  try {
    final capture = captureMessageImage(
      boundary,
      ratio: ratio,
      background: background,
    );
    // What it draws was taken from the last frame before it first waits.
    if (context.mounted) whole?.value = false;
    png = await capture;
  } on Object {
    png = null;
  }
  // A good image is shared even if the list let the message go meanwhile.
  if (png == null) {
    showAppSnackBar(messenger, l10n.messageImageFailed);
    return;
  }
  final outcome = await sink.deliver(
    png,
    fileName: messageImageFileName(DateTime.now()),
    origin: origin,
  );
  switch (outcome) {
    case MessageImageOutcome.saved:
      showAppSnackBar(messenger, l10n.messageImageSaved);
    case MessageImageOutcome.failed:
      showAppSnackBar(messenger, l10n.messageImageFailed);
    case MessageImageOutcome.shared || MessageImageOutcome.cancelled:
      break;
  }
}
