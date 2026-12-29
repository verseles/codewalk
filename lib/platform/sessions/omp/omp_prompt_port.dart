import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_omp/harness_omp.dart';

import '../host/host_attachments.dart';
import '../host/host_outbox.dart';

final class OmpPromptPort implements HostPromptPort {
  const OmpPromptPort(this.sessions);

  final OmpSessions sessions;

  @override
  String get storageName => 'omp';

  @override
  HarnessRef get harness => sessions.harness;

  @override
  bool hasLiveRun(SessionRef ref) => sessions.liveRun(ref)?.alive == true;

  @override
  List<TimelineItem> timeline(SessionRef ref) =>
      sessions.store.peek(ref)?.timeline ?? const [];

  @override
  Future<CommandReceipt> submit(
    SessionRef ref,
    CommandId id, {
    required String text,
    required List<HostImage> images,
  }) async {
    final encoded = [
      for (final img in images)
        <String, Object?>{
          'type': 'image',
          'mimeType': img.mimeType,
          'data': base64Encode(img.bytes),
        },
    ];
    final owner = SessionOwner(ref);
    final preview = ompCommand('$ompPromptPrefix${id.value}', 'prompt', {
      'message': text,
      'streamingBehavior': 'steer',
      if (encoded.isNotEmpty) 'images': encoded,
    });
    if (utf8.encode(preview).length > ompMaxLineBytes) {
      return CommandReceipt.rejected(
        id: id,
        owner: owner,
        error: ErrorInfo(
          kind: const OpenValue.known(ErrorKind.protocol),
          rawType: 'attachmentTooLarge',
          rawMessage: 'attachmentTooLarge',
        ),
      );
    }
    final outcome = await sessions.sendPrompt(
      ref,
      id,
      text,
      images: encoded.isEmpty ? null : encoded,
    );
    return switch (outcome) {
      OmpSendOutcome.written => CommandReceipt.accepted(id: id, owner: owner),
      OmpSendOutcome.rejected ||
      OmpSendOutcome.withdrawn => CommandReceipt.rejected(
        id: id,
        owner: owner,
        error: ErrorInfo(
          kind: const OpenValue.known(ErrorKind.protocol),
          rawType: sessions.isHeldExternally(ref)
              ? 'heldExternally'
              : sessions.isDaemonUnavailable(ref)
              ? 'ompDaemonUnavailable'
              : 'rejected',
          rawMessage: sessions.isHeldExternally(ref)
              ? 'heldExternally'
              : sessions.isDaemonUnavailable(ref)
              ? 'ompDaemonUnavailable'
              : 'rejected',
        ),
      ),
      OmpSendOutcome.dead => CommandReceipt.unavailable(
        id: id,
        owner: owner,
        unavailable: CapabilityUnavailable('prompt', reason: 'runDead'),
      ),
      OmpSendOutcome.stale => CommandReceipt.unavailable(
        id: id,
        owner: owner,
        unavailable: CapabilityUnavailable('prompt', reason: 'stale'),
      ),
      OmpSendOutcome.approvalMismatch => CommandReceipt.unavailable(
        id: id,
        owner: owner,
        unavailable: CapabilityUnavailable(
          'prompt',
          reason: 'approvalMismatch',
        ),
      ),
      OmpSendOutcome.checkUnverifiable => CommandReceipt.unavailable(
        id: id,
        owner: owner,
        unavailable: CapabilityUnavailable(
          'prompt',
          reason: 'checkUnverifiable',
        ),
      ),
      OmpSendOutcome.alreadyAnswered || OmpSendOutcome.uncertain =>
        CommandReceipt.uncertain(id: id, owner: owner, reason: 'uncertain'),
    };
  }

  HostPromptFate? fate(SessionRef ref, CommandId id) =>
      switch (sessions.fate(ref, id)) {
        OmpPromptFate.delivered => HostPromptFate.delivered,
        OmpPromptFate.returned => HostPromptFate.returned,
        OmpPromptFate.refused => HostPromptFate.refused,
        null => null,
      };

  @override
  bool provesUnsent(String? reason) => const {
    'attachmentTooLarge',
    'unsupportedAttachment',
    'rejected',
    'runDead',
    'heldExternally',
    'ompDaemonUnavailable',
    'approvalMismatch',
    'checkUnverifiable',
    'stale',
  }.contains(reason);
}
