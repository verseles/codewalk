import 'dart:async';
import 'dart:ui';

import 'package:codewalk/shared/media/attachment_picker.dart';
import 'package:codewalk/shared/media/incoming_files.dart';

/// Another app's drag, by hand.
final class FakeIncomingFiles extends IncomingFilesBase {
  int released = 0;

  void over(Offset position, {bool mayBeText = false}) =>
      tell(IncomingDragOver(position, mayBeText: mayBeText));
  void leave() => tell(const IncomingDragLeft());

  IncomingBatch batch(
    List<PickedAttachmentFile> files, {
    Set<IncomingRefusal> refused = const {},
  }) => IncomingBatch(
    files: files,
    refused: refused,
    release: () async => released++,
  );

  void drop(
    Offset position,
    List<PickedAttachmentFile> files, {
    Set<IncomingRefusal> refused = const {},
  }) => tell(
    IncomingDropped(position, Future.value(batch(files, refused: refused))),
  );
}

PickedAttachmentFile textFile(
  String name, {
  int? size,
  Stream<List<int>> Function()? read,
}) => PickedAttachmentFile(
  name: name,
  byteSize: size,
  openRead: read ?? () => Stream.value('body of $name'.codeUnits),
);

/// Another app's copy, looked at by hand.
final class FakeClipboardFiles extends FakeIncomingFiles {
  int looks = 0;
  int closed = 0;

  /// What the next look answers with; it may wait, or throw.
  Future<IncomingClipboard?> Function() answer = () async => null;

  @override
  Future<IncomingClipboard?> readClipboard() {
    looks++;
    return answer();
  }

  IncomingClipboard holds(
    List<PickedAttachmentFile> files, {
    String? text,
    List<String> names = const [],
    bool image = false,
    Set<IncomingRefusal> refused = const {},
  }) => IncomingClipboard(
    text: text,
    names: names,
    files: !image,
    image: image,
    open: () async => batch(files, refused: refused),
    close: () => closed++,
  );
}
