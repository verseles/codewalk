import 'dart:async';
import 'dart:ui';

import 'attachment_picker.dart';

/// Why something that came with the files is not among them.
enum IncomingRefusal {
  folder,
  unreadable,
  notAFile,

  /// The composer takes no files at the moment.
  notNow,

  /// The conversation it was for is no longer shown.
  left,
}

/// Files another app handed over, readable until [release].
final class IncomingBatch {
  IncomingBatch({
    this.files = const [],
    this.refused = const {},
    Future<void> Function()? release,
  }) : _release = release;

  /// In the order the other app gave them.
  final List<PickedAttachmentFile> files;
  final Set<IncomingRefusal> refused;
  Future<void> Function()? _release;

  /// Gives back the permission to read them and any temporary copy, once.
  Future<void> release() async {
    final release = _release;
    _release = null;
    await release?.call();
  }
}

/// What files dragged over the app's window do; positions are logical, from
/// the view's top left.
sealed class IncomingDragEvent {
  const IncomingDragEvent();
}

final class IncomingDragOver extends IncomingDragEvent {
  const IncomingDragOver(this.position, {this.mayBeText = false});
  final Offset position;

  /// The system does not tell files from dragged words before the drop, and
  /// these may be words: they are taken if they are files, but not invited.
  final bool mayBeText;
}

/// The files left the window, or the drag ended.
final class IncomingDragLeft extends IncomingDragEvent {
  const IncomingDragLeft();
}

final class IncomingDropped extends IncomingDragEvent {
  IncomingDropped(this.position, Future<IncomingBatch> batch) : _batch = batch;
  final Offset position;
  Future<IncomingBatch>? _batch;

  /// The files, for the first to ask, who then releases them. They may take a
  /// while: the other app may only write them now.
  Future<IncomingBatch>? take() {
    final batch = _batch;
    _batch = null;
    return batch;
  }

  /// Releases files nobody took.
  void close() {
    final batch = take();
    if (batch == null) return;
    unawaited(batch.then((batch) => batch.release()).catchError((_) {}));
  }
}

/// What the clipboard holds besides text, looked at for one paste (#739).
final class IncomingClipboard {
  IncomingClipboard({
    this.text,
    this.names = const [],
    this.files = false,
    this.image = false,
    required Future<IncomingBatch> Function() open,
    void Function()? close,
  }) : _open = open,
       _close = close;

  /// What to paste where the files are not wanted.
  final String? text;

  /// The paths or names of the [files], to tell them from real text; they go
  /// no further.
  final List<String> names;
  final bool files;

  /// All there is besides text is a picture.
  final bool image;
  final Future<IncomingBatch> Function() _open;
  final void Function()? _close;

  /// A picture is in memory, whole, until its batch is released: there is one
  /// at a time in the app.
  static bool _pictureHeld = false;

  /// Reads the files. A picture without a name has an empty one; one asked for
  /// while another is still held is refused, and not read.
  Future<IncomingBatch> open() async {
    if (!image) return _open();
    if (_pictureHeld) {
      close();
      return IncomingBatch(refused: const {IncomingRefusal.notNow});
    }
    _pictureHeld = true;
    try {
      final batch = await _open();
      return IncomingBatch(
        files: batch.files,
        refused: batch.refused,
        release: () => batch.release().whenComplete(() => _pictureHeld = false),
      );
    } on Object {
      _pictureHeld = false;
      rethrow;
    }
  }

  /// They are not wanted.
  void close() => _close?.call();
}

/// A paste of the browser's own, which goes on unless it is [taken] while
/// the event is told.
final class IncomingPaste {
  IncomingPaste(this.clipboard);
  final IncomingClipboard clipboard;
  bool taken = false;
}

/// Files that come from other apps, dragged into the window (#738) or pasted
/// (#739).
abstract interface class IncomingFilesPort {
  /// Told at once, so what a listener [accept]s answers that same event.
  Stream<IncomingDragEvent> get drags;

  /// Whether [target] would take the files if they were dropped now.
  void accept(Object target, bool accepts);

  /// Looks at the clipboard, for a paste the user asked for; null where it
  /// holds nothing but text, or the browser pastes by [pastes].
  Future<IncomingClipboard?> readClipboard();

  /// How long [readClipboard] may take; then the paste is one of text.
  Duration get clipboardWithin;

  /// The browser's pastes that hold files, told at once.
  Stream<IncomingPaste> get pastes;
}

/// The [IncomingFilesPort] part every platform shares.
abstract base class IncomingFilesBase implements IncomingFilesPort {
  late final _drags = StreamController<IncomingDragEvent>.broadcast(
    sync: true,
    onListen: listening,
  );
  final _pastes = StreamController<IncomingPaste>.broadcast(sync: true);
  final _targets = <Object>{};

  @override
  Stream<IncomingPaste> get pastes => _pastes.stream;

  @override
  Future<IncomingClipboard?> readClipboard() async => null;

  @override
  Duration get clipboardWithin => const Duration(seconds: 1);

  void tellPaste(IncomingPaste paste) => _pastes.add(paste);

  @override
  Stream<IncomingDragEvent> get drags => _drags.stream;

  bool get accepted => _targets.isNotEmpty;

  @override
  void accept(Object target, bool accepts) {
    final before = accepted;
    accepts ? _targets.add(target) : _targets.remove(target);
    if (accepted != before) acceptedChanged();
  }

  void tell(IncomingDragEvent event) {
    _drags.add(event);
    if (event is IncomingDropped) event.close();
  }

  /// Someone listens to [drags] for the first time, or again.
  void listening() {}

  void acceptedChanged() {}
}
