import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../shared/widgets/audio_player_card.dart';

/// Timeline card for an audio attachment with an inline play/pause button and
/// progress scrubber. Degrades honestly when bytes are unavailable on this
/// device or audio playback is unsupported.
class AudioAttachmentCard extends StatelessWidget {
  const AudioAttachmentCard({
    super.key,
    required this.attachment,
    required this.facet,
  });

  final AttachmentRef attachment;
  final AttachmentFacet? facet;

  @override
  Widget build(BuildContext context) {
    final facet = this.facet;
    return AudioPlayerCard(
      // Another audio, or another source of it, starts over.
      key: ValueKey((attachment.content.id, facet)),
      playerId: attachment.content.id,
      keyId: attachment.id.toString(),
      name: attachment.name,
      sizeBytes: attachment.content.sizeBytes,
      unavailable:
          facet == null ||
          attachment.availability.known == AttachmentAvailability.omitted ||
          attachment.availability.known == AttachmentAvailability.unavailable,
      load: () async {
        final media = await facet?.read(attachment);
        return media == null
            ? null
            : (bytes: media.bytes, mimeType: media.mimeType);
      },
    );
  }
}
