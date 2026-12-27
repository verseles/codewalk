import 'dart:async';
import 'dart:ui';

import 'attachment_picker.dart';

/// Why something that came with the files is not among them.
enum IncomingRefusal { folder, unreadable, notAFile }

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

/// Files dragged into the window from other apps (#738).
abstract interface class IncomingFilesPort {
  /// Told at once, so what a listener [accept]s answers that same event.
  Stream<IncomingDragEvent> get drags;

  /// Whether [target] would take the files if they were dropped now.
  void accept(Object target, bool accepts);
}

/// The [IncomingFilesPort] part every platform shares.
abstract base class IncomingFilesBase implements IncomingFilesPort {
  late final _drags = StreamController<IncomingDragEvent>.broadcast(
    sync: true,
    onListen: listening,
  );
  final _targets = <Object>{};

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
