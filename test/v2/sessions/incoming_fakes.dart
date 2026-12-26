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
