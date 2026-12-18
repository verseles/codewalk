import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_codex/harness_codex.dart';

/// Runs one mutation and says how it ended. It is never sent again.
Future<CommandReceipt> codexReceipt(
  CommandId id,
  DomainOwner owner,
  Future<Json> Function() run,
) async {
  try {
    await run();
    return CommandReceipt.accepted(id: id, owner: owner);
  } on CodexCallException catch (error) {
    return switch (error.failure) {
      CodexCallFailure.unanswered => CommandReceipt.uncertain(
        id: id,
        owner: owner,
        reason: 'timeout',
      ),
      CodexCallFailure.disconnected => CommandReceipt.unavailable(
        id: id,
        owner: owner,
        unavailable: CapabilityUnavailable(
          error.method,
          reason: 'disconnected',
        ),
      ),
      _ => CommandReceipt.rejected(
        id: id,
        owner: owner,
        error: ErrorInfo(
          kind: const OpenValue.known(ErrorKind.protocol),
          rawType: 'Refused',
          rawMessage: safeText(error.message ?? '', 1000),
        ),
      ),
    };
  }
}
