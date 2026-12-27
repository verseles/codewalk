import 'package:codewalk_core/codewalk_core.dart';

import '../../shared/media/attachment_sniff.dart';
import '../../shared/sessions/session_attachments.dart';

/// Attachments ready for the target's existing outbox preparer, plus the
/// number that could not be carried honestly (#555).
final class ForwardAttachments {
  const ForwardAttachments(this.refs, this.omitted);

  final List<AttachmentRef> refs;
  final int omitted;
}

/// Re-stages source media as content-addressed local blobs. A server media ID
/// is never reused as a target path: the target's own attachment lane chooses
/// inline bytes or its own upload under its own project binding.
Future<ForwardAttachments> prepareForwardAttachments({
  required Iterable<TimelineItem> items,
  required AttachmentFacet? facet,
  required AttachmentBlobRepository? blobs,
  String? pinOwner,
}) async {
  final source = [
    for (final item in items)
      if (item is UserInput) ...item.attachments,
  ];
  if (source.isEmpty) return const ForwardAttachments([], 0);
  final refs = <AttachmentRef>[];
  final digests = <String>{};
  var omitted = 0;
  for (final ref in source) {
    if (refs.length >= maxComposerAttachments) {
      omitted++;
      continue;
    }
    if (ref.kind.known == AttachmentKind.location && ref.location != null) {
      refs.add(ref);
      continue;
    }
    AttachmentMedia? media;
    try {
      media = await facet?.read(ref);
    } on Object {
      media = null;
    }
    final store = blobs;
    if (media == null ||
        store == null ||
        media.bytes.isEmpty ||
        media.bytes.length > maxAttachmentFileBytes) {
      omitted++;
      continue;
    }
    try {
      final stored = await store.putBytes(media.bytes);
      if (stored.byteSize != media.bytes.length) {
        omitted++;
        continue;
      }
      if (pinOwner != null) {
        // Refused when another writer evicted it meanwhile: only this one is
        // left out then.
        await store.pin(pinOwner, {...digests, stored.sha256});
        digests.add(stored.sha256);
      }
      // putBytes and pin are separate cache operations; another writer may
      // evict between them. Never advertise a blob that no longer exists.
      if (await store.byteSizeOf(stored.sha256) != stored.byteSize) {
        omitted++;
        continue;
      }
      refs.add(
        StagedAttachment(
          id: ref.id,
          kind: ref.kind.known ?? attachmentKindForMime(ref.mimeType),
          name: ref.name,
          mimeType: media.mimeType,
          byteSize: stored.byteSize,
          sha256: stored.sha256,
          width: ref.width,
          height: ref.height,
        ).toAttachmentRef(),
      );
    } on Object {
      omitted++;
    }
  }
  return ForwardAttachments(refs, omitted);
}
