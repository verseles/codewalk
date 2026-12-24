import 'package:codewalk_core/codewalk_core.dart';

import 'claude_protocol.dart';

/// Keeps an image block of a user message outside canonical state and returns
/// the opaque reference that stands for it in the timeline.
typedef ClaudeRememberImage =
    AttachmentRef? Function(String id, ClaudeImage image);

/// Names one image block of the user message [messageId].
String claudeImageAttachmentId(String messageId, int index) =>
    '$messageId:image:$index';

/// Names one image block of what the tool call [toolId] returned (#695).
String claudeToolImageAttachmentId(String toolId, int index) =>
    '$_toolPrefix$toolId:image:$index';

/// Whether [id] names a picture a tool returned, not one the person sent.
bool isClaudeToolImage(String id) => id.startsWith(_toolPrefix);

const _toolPrefix = 'tool:';

/// The most pictures shown of one tool call.
const claudeToolImageLimit = 8;

/// References to the pictures in the [content] of a tool's result.
List<AttachmentRef> claudeToolImages(
  Iterable<ClaudeBlock> content,
  String? toolId,
  ClaudeRememberImage? remember,
) {
  final references = <AttachmentRef>[];
  if (remember == null || toolId == null) return references;
  for (final image in content.map((block) => block.image).nonNulls) {
    if (references.length == claudeToolImageLimit) break;
    final id = claudeToolImageAttachmentId(toolId, references.length);
    if (remember(id, image) case final ref?) references.add(ref);
  }
  return references;
}

/// A non-storing projection of an image block: a stable opaque reference
/// without decoding or keeping its base64 payload.
AttachmentRef? claudeImagePlaceholder(String id, ClaudeImage image) =>
    AttachmentRef(
      id: id,
      mimeType: image.mediaType,
      kind: const OpenValue.known(AttachmentKind.image),
      availability: const OpenValue.known(AttachmentAvailability.ready),
      content: OutputRef(id: 'claude-image:$id', mimeType: image.mediaType),
    );

/// The timeline attachment references for the image blocks carried by [frame].
List<AttachmentRef> claudePromptImages(
  UserMessage frame,
  ClaudeRememberImage? remember,
) {
  if (remember == null) return const [];
  final references = <AttachmentRef>[];
  for (var index = 0; index < frame.blocks.length; index++) {
    final image = frame.blocks[index].image;
    if (image == null) continue;
    final ref = remember(claudeImageAttachmentId(frame.id, index), image);
    if (ref != null) references.add(ref);
  }
  return List<AttachmentRef>.unmodifiable(references);
}
