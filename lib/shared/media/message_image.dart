import 'dart:math';
import 'dart:typed_data';
import 'dart:ui';

/// Shared by the message and diagram PNGs, in logical pixels.
const messageImagePadding = 16.0;
const messageImageMaxHeight = 8192.0;
const messageImageMaxWidth = 4096.0;
const messageImageMaxPixels = 12000000.0;

/// Screen density up to 3x, reduced to fit. Refuse rather than crop when
/// even half size is too big. Leave room for rounding up to whole pixels.
double? messageImageRatio(Size content, {required double devicePixelRatio}) {
  if (!content.isFinite || content.isEmpty || !devicePixelRatio.isFinite) {
    return null;
  }
  final width = content.width + 2 * messageImagePadding;
  final height = content.height + 2 * messageImagePadding;
  final ratio = [
    min(devicePixelRatio, 3.0),
    messageImageMaxHeight / height,
    messageImageMaxWidth / width,
    sqrt(0.99 * messageImageMaxPixels / (width * height)),
  ].reduce(min);
  return ratio < 0.5 ? null : ratio;
}

String messageImageFileName(DateTime at, {bool diagram = false}) {
  String two(int value) => value.toString().padLeft(2, '0');
  final local = at.toLocal();
  final kind = diagram ? 'diagram' : 'message';
  return 'codewalk-$kind-${local.year}${two(local.month)}${two(local.day)}'
      '-${two(local.hour)}${two(local.minute)}${two(local.second)}.png';
}

/// How this platform hands a message's image over (#540).
enum MessageImageMode {
  /// The system share sheet receives the PNG file.
  share,

  /// A save dialog writes the PNG where the user chooses (Linux, whose
  /// share sheet takes no files).
  save,

  /// Not offered here.
  none,
}

/// What became of a message's image.
enum MessageImageOutcome { shared, saved, cancelled, failed }

/// Hands a message's PNG to the platform: its share sheet or a save dialog.
abstract interface class MessageImageSink {
  MessageImageMode get mode;

  /// Delivers [png] as [fileName]; [origin] anchors the share sheet where
  /// the platform needs one (macOS), in global coordinates. [save] asks for
  /// the save dialog on any desktop, as a diagram's image does (#593).
  Future<MessageImageOutcome> deliver(
    Uint8List png, {
    required String fileName,
    Rect? origin,
    bool save = false,
  });
}
