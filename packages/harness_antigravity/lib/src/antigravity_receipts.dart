import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';

import 'antigravity_runs.dart';

enum AntigravityListChange { sessions, runs, activity }

typedef AntigravityCreateResult = ({
  SessionRef ref,
  CommandReceipt receipt,
  ProjectRef? project,
});
typedef AntigravitySweepResult = ({
  List<String> stoppedRunIds,
  List<String> pruned,
});

/// Antigravity has no ACP rename or delete method.
enum AntigravityMutationOutcome {
  applied,
  notFound,
  inUse,
  unavailable,
  refused,
}

/// Why something was refused before anything of it was written.
final class Unavailable implements Exception {
  const Unavailable(this.reason);
  final String reason;
}

CommandReceipt acceptedReceipt(
  SessionRef ref,
  CommandId id, [
  String? nativeRef,
]) => CommandReceipt.accepted(
  id: id,
  owner: SessionOwner(ref),
  nativeRef: nativeRef,
);

CommandReceipt failedReceipt(SessionRef ref, CommandId id, Object error) {
  if (error is Unavailable) {
    return CommandReceipt.unavailable(
      id: id,
      owner: SessionOwner(ref),
      unavailable: CapabilityUnavailable('session.live', reason: error.reason),
    );
  }
  if (error == AntigravitySendOutcome.uncertain || error is TimeoutException) {
    return CommandReceipt.uncertain(
      id: id,
      owner: SessionOwner(ref),
      reason: 'channelDropped',
    );
  }
  return CommandReceipt.rejected(
    id: id,
    owner: SessionOwner(ref),
    error: ErrorInfo(
      kind: const OpenValue.known(ErrorKind.protocol),
      rawType: error is AntigravitySendOutcome ? error.name : 'requestRejected',
      rawMessage: 'Antigravity could not complete the request',
    ),
  );
}
