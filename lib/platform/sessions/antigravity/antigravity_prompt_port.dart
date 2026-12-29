import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_antigravity/harness_antigravity.dart';

import '../host/host_outbox.dart';

final class AntigravityPromptPort implements HostPromptPort {
  const AntigravityPromptPort(this.sessions);
  final AntigravitySessions sessions;

  @override
  String get storageName => 'antigravity';
  @override
  HarnessRef get harness => sessions.harness;
  @override
  bool hasLiveRun(SessionRef ref) => sessions.liveRun(ref) != null;
  @override
  List<TimelineItem> timeline(SessionRef ref) =>
      sessions.store.peek(ref)?.timeline ?? const [];
  @override
  Future<CommandReceipt> submit(
    SessionRef ref,
    CommandId id, {
    required String text,
    required List<AntigravityImage> images,
  }) => sessions.send(ref, id, text: text, images: images);
  @override
  bool provesUnsent(String? reason) => const {
    'unsupportedAttachment',
    'ownershipUnavailable',
    'selectionUnanswered',
    'relaunchFailed',
    'permissionsUnsettled',
    'runDead',
    'runNotReady',
    'notAttached',
    'heldExternally',
  }.contains(reason);
}
