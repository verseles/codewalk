import 'package:codewalk_core/codewalk_core.dart';

/// Why something a server keeps could not be read.
enum ManageFailure {
  /// The server has no such route.
  unsupported,

  /// The server refuses it for this project or this login.
  notAllowed,

  /// The project's folder is no longer there.
  folderMissing,
  authenticationRequired,
  offline,
  timeout,
  rateLimited,
  unavailable,

  /// The answer has another shape than the one known.
  unreadable,
}

final class ManageException implements Exception {
  const ManageException(this.failure);

  final ManageFailure failure;

  @override
  String toString() => 'ManageException(${failure.name})';
}

enum ManageOutcome {
  /// The server accepted it. What came of it is only known by reading again.
  done,
  refused,

  /// It is not known whether the server got it; it is never sent again.
  uncertain,

  /// Nothing was sent.
  notSent,
}

final class ManageResult {
  const ManageResult(this.outcome, {this.detail});

  final ManageOutcome outcome;

  /// The server's own words for a refusal, redacted.
  final String? detail;
}

/// The approvals saved for a project (#680).
abstract interface class SavedApprovalsPort {
  /// Every saved approval of the project of [directory]. Throws
  /// [ManageException].
  Future<List<SavedApproval>> read(String directory);

  Future<ManageResult> remove(SavedApproval approval);
}

/// The scheduled work of a server (#697).
abstract interface class AutomationsPort {
  /// Every automation of the server that it lists, those of a project
  /// together: the project of [directory] first, and in each the active ones,
  /// then the paused, then the finished. Without any, a project whose
  /// automations are off is [ManageFailure.notAllowed]. Throws
  /// [ManageException].
  Future<List<Automation>> read(String directory);

  Future<ManageResult> pause(Automation automation);

  Future<ManageResult> resume(Automation automation);

  /// Starts one run now. For [Automation.runHeld] the answer comes when the
  /// run ends, and [ServerManageSource.close] waits for it.
  Future<ManageResult> run(Automation automation);

  Future<ManageResult> remove(Automation automation);
}

/// A begun sign-in, or why there is none.
typedef McpSignInStart = ({ManageResult result, McpSignInAttempt? attempt});

/// The MCP servers of a project (#698).
abstract interface class McpServersPort {
  /// Every MCP server configured for the project of [directory]. Throws
  /// [ManageException].
  Future<List<McpServer>> read(String directory);

  /// Connects or disconnects one until its harness restarts; nothing is sent
  /// when that is its state already.
  Future<ManageResult> setConnected(
    McpServer server, {
    required String directory,
    required bool connected,
  });

  /// Removes the sign-ins of [server] that were shown, and no other.
  Future<ManageResult> signOut(McpServer server);

  /// Begins a sign-in in a browser. When [wanted] says no by the time it has
  /// begun, it is cancelled before this answers.
  Future<McpSignInStart> startSignIn(
    McpServer server, {
    required String directory,
    required bool Function() wanted,
  });

  /// Throws [ManageException] when the server cannot tell now.
  Future<McpSignInState> signInState(
    McpSignInAttempt attempt, {
    required String directory,
  });

  /// Hands the server the [address] the browser ended at, once. It is kept
  /// nowhere, and no answer or error repeats it (ADR-078).
  Future<ManageOutcome> finishSignIn(
    McpSignInAttempt attempt, {
    required String directory,
    required String address,
  });

  /// Ends the attempt on the server, whatever it is doing.
  Future<void> cancelSignIn(
    McpSignInAttempt attempt, {
    required String directory,
  });
}

/// One server's management, bound to one address and credential. A port is
/// null when its capability is unavailable, so nothing can be sent.
abstract interface class ServerManageSource {
  SavedApprovalsPort? get approvals;
  AutomationsPort? get automations;
  McpServersPort? get mcpServers;

  /// Stops the reads at once; an action already sent gets its answer first.
  void close();
}

/// What a server lets a person manage outside a conversation, by
/// [ManageCapabilities] (v2-plan §6.7).
abstract interface class ServerManage {
  /// The capabilities of [profile]'s server at [version], the last one seen;
  /// null while none was.
  Map<String, Capability> capabilities(
    EndpointProfile profile, {
    required String? version,
  });

  ServerManageSource open(
    EndpointProfile profile,
    EndpointCredential credential, {
    required String version,
  });
}
