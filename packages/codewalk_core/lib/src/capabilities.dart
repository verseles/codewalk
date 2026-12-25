import 'errors.dart';
import 'identity.dart';
import 'ownership.dart';
import 'values.dart';

/// Canonical capability keys for harness-observed shell processes.
abstract final class ShellCapabilities {
  /// Listing running shells, streaming shell lifecycle updates, and paging output.
  static const observe = 'shell.observe';

  /// Terminating a running harness-observed shell command.
  static const stop = 'shell.stop';
}

/// Canonical capability keys for harness-reported usage, context, cost and quota.
abstract final class UsageCapabilities {
  /// Reporting token counts and breakdowns.
  static const tokens = 'usage.tokens';

  /// Reporting monetary cost observations.
  static const cost = 'usage.cost';

  /// Reporting active context-window occupancy against a model limit.
  static const context = 'usage.context';

  /// Reporting native account/provider quota windows.
  static const quota = 'usage.quota';

  static const keys = <String>[tokens, cost, context, quota];
}

/// Canonical capability keys for structured session plans / task lists.
abstract final class PlanCapabilities {
  /// Observing structured agent-controlled task/plan updates for a session.
  static const observe = 'plan.observe';

  static const keys = <String>[observe];
}

/// Canonical capability keys for session goals (#641). Each action is its own:
/// a harness may have goals it cannot pause, or only report them.
abstract final class GoalCapabilities {
  static const start = 'goal.start';
  static const pause = 'goal.pause';
  static const resume = 'goal.resume';
  static const clear = 'goal.clear';

  /// An optional capability: the harness accepts a new `start` while a goal
  /// already exists, replacing it. Harnesses that omit it keep start offered
  /// only while no goal is set.
  static const startAgain = 'goal.startAgain';

  /// The actions harnesses offer without additional opt-in. [startAgain] is
  /// checked separately by a harness that supports it.
  static const keys = <String>[start, pause, resume, clear];
}

/// Canonical capability keys for project files past reading them (#290,
/// ADR-067, #692).
abstract final class FileCapabilities {
  /// Guarded overwriting of existing text files inside the active project root.
  static const write = 'files.write';

  /// Copying a file of the project out of the server in pieces, whatever its
  /// size, without holding it whole in memory.
  static const export = 'files.export';

  static const keys = <String>[write, export];
}

/// Canonical capability keys for reading a conversation's history.
abstract final class HistoryCapabilities {
  /// Listing the person's prompts apart, and reading the messages around one
  /// however far back it is (#675).
  static const promptIndex = 'history.promptIndex';

  static const keys = <String>[promptIndex];
}

/// Canonical capability keys for what the agent's work produced (#695).
abstract final class MediaCapabilities {
  /// The pictures tools return and the files a generation saved are given as
  /// media, readable in the live session.
  static const output = 'media.output';

  static const keys = <String>[output];
}

/// Canonical capability keys for what changed in a project (#694).
abstract final class ChangeCapabilities {
  /// Reading the changed files, uncommitted or of the branch, and the diff of
  /// each one.
  static const read = 'changes.read';

  static const keys = <String>[read];
}

/// Canonical capability keys for what a server keeps and a person manages
/// outside a conversation (v2-plan §6.7). Without one there is no control.
abstract final class ManageCapabilities {
  /// Listing and revoking the approvals saved for a project (#680).
  static const savedApprovals = 'approval.saved';

  /// Listing the server's scheduled work, and pausing, resuming, starting and
  /// deleting it (#697). Whether one can be started now is said by each.
  static const automations = 'automations.manage';

  /// Listing the MCP servers of a project, connecting and disconnecting them,
  /// and signing in and out of them (#698).
  static const mcp = 'mcp.manage';

  /// The server's event stream tells when an MCP server changed; without it
  /// the list is read again by the clock.
  static const mcpEvents = 'mcp.events';

  /// Connecting and disconnecting an MCP server is kept for the project, and
  /// followed by the conversations started later (#725). Without it, it lasts
  /// until the server restarts.
  static const mcpKept = 'mcp.kept';

  static const keys = <String>[
    savedApprovals,
    automations,
    mcp,
    mcpEvents,
    mcpKept,
  ];
}

/// Canonical capability keys for work controls (#638).
abstract final class WorkCapabilities {
  /// Moving a session's blocking shell work to the background.
  static const moveToBackground = 'work.moveToBackground';

  static const keys = <String>[moveToBackground];
}

/// Canonical capability keys for server-wide session listing and search (#555).
abstract final class SessionListCapabilities {
  /// Searching unarchived top-level conversations across the whole server.
  static const search = 'sessions.search';

  static const keys = <String>[search];
}

/// Canonical capability keys for what a harness can do with a listed
/// session (v2-plan §6.7, #672). An action it lacks is not offered.
abstract final class SessionActionCapabilities {
  static const rename = 'history.rename';
  static const delete = 'history.delete';

  /// Telling how many child sessions a delete takes with it. Without it the
  /// confirmation warns without a number instead of waiting for one.
  static const countChildren = 'history.countChildren';

  /// Deleting a session in use, which stops its turn. Without it such a
  /// delete is refused, and the confirmation says so.
  static const deleteRunning = 'history.deleteRunning';

  static const keys = <String>[rename, delete, countChildren, deleteRunning];
}

/// Canonical capability key for moving a conversation to another project
/// folder (v2-plan §6.7, #677). Apart from [SessionActionCapabilities], whose
/// keys an adapter may declare as a whole.
abstract final class SessionMoveCapabilities {
  /// Changing the folder a conversation works in, also when that folder is
  /// gone; its files stay where they are. Without it the action is not
  /// offered.
  static const move = 'sessions.move';

  static const keys = <String>[move];
}

/// Canonical capability key for the worktrees of a repository (v2-plan §6.7,
/// #699).
abstract final class WorktreeCapabilities {
  /// Creating, listing and removing worktrees, and listing a project's
  /// conversations together with those of its worktrees. Without it no control
  /// shows, and the app never runs Git itself.
  static const manage = 'worktrees.manage';

  static const keys = <String>[manage];
}

/// Canonical capability keys for how a harness tells that it needs the user
/// (v2-plan §6.7, #688).
abstract final class AttentionCapabilities {
  /// Telling a phone while the app is closed, sealed for it. Without it
  /// notifications come only while the app runs, and no control shows.
  static const push = 'attention.push';

  static const keys = <String>[push];
}

/// Canonical capability keys for the titles a harness writes for its
/// sessions (v2-plan §6.7, #670).
abstract final class SessionTitleCapabilities {
  /// Writing a new title from the conversation when the user asks. Without
  /// it the action is not offered.
  static const regenerate = 'sessions.title.regenerate';

  /// Keeping with the session which titles were written that way. Without it
  /// no title is ever renewed by itself.
  static const origin = 'sessions.title.origin';

  static const keys = <String>[regenerate, origin];
}

/// Canonical capability keys for interactive terminals and one-shot composer
/// shell execution (v2-plan §6.7, #291).
abstract final class TerminalCapabilities {
  /// Interactive PTY terminal rooted in the active project directory.
  static const pty = 'terminal.pty';

  /// Server-hosted PTY that survives client detach/minimize until explicitly
  /// closed; when absent/unavailable, the terminal is connection-scoped and
  /// prompts before leaving.
  static const persistent = 'terminal.persistent';

  /// One-shot composer `!` shell command execution separate from prompt outbox.
  static const userShell = 'terminal.userShell';

  static const keys = <String>[pty, persistent, userShell];
}

/// Canonical capability keys for harness slash commands, skills, and
/// structured `@` mentions in the composer (v2-plan §6.7, #292).
abstract final class ComposerCapabilities {
  /// Listing and running harness-provided `/` commands.
  static const commands = 'composer.commands';

  /// Listing and referencing harness skills via `@` mentions.
  static const skills = 'composer.skills';

  /// Structured project-file `@` mentions resolved against project files.
  static const mentionFiles = 'composer.mentions.files';

  /// Structured subagent `@` mentions without switching the active agent.
  static const mentionAgents = 'composer.mentions.agents';

  /// A quick side question answered once, outside the conversation's
  /// history (#617).
  static const sideQuestion = 'composer.sideQuestion';

  static const keys = <String>[
    commands,
    skills,
    mentionFiles,
    mentionAgents,
    sideQuestion,
  ];
}

enum Support { native, host, extension, experimental, unavailable, unknown }

final class Capability {
  Capability({
    required this.support,
    this.verified = false,
    this.reason,
    this.semantics,
    Map<String, Object?> constraints = const {},
  }) : constraints = CanonicalValue(constraints);
  final OpenValue<Support> support;
  final bool verified;
  final String? reason;
  final String? semantics;
  final CanonicalValue constraints;
  bool get isAvailable =>
      verified &&
      switch (support.known) {
        Support.native ||
        Support.host ||
        Support.extension ||
        Support.experimental => true,
        _ => false,
      };
}

/// Each required restriction must be affirmatively known; null is unavailable.
/// External authority proof is used for non-session owners, not ID inference.
final class ScopedCapabilityEvidence {
  ScopedCapabilityEvidence({
    required this.owner,
    required String connectedVersion,
    this.ownership,
    this.authorityProof,
  }) : connectedVersion = requireText(connectedVersion);
  final DomainOwner owner;
  final String connectedVersion;
  final OwnershipInfo? ownership;
  final OwnershipProof? authorityProof;
}

final class CapabilityContext {
  CapabilityContext({
    required this.owner,
    required String connectedVersion,
    required this.evidence,
    required this.now,
    required this.maxProofAge,
    this.mutating = true,
    this.negotiated,
    this.modelAllowed,
    this.policyAllowed,
    this.platformAllowed,
    this.stateAllowed,
  }) : connectedVersion = requireText(connectedVersion);
  final DomainOwner owner;
  final String connectedVersion;
  final ScopedCapabilityEvidence evidence;
  final DateTime now;
  final Duration maxProofAge;
  final bool mutating;
  final bool? negotiated;
  final bool? modelAllowed;
  final bool? policyAllowed;
  final bool? platformAllowed;
  final bool? stateAllowed;

  String? get denialReason {
    if (maxProofAge.isNegative) throw ArgumentError('Negative proof age');
    if (!owner.isKnown || owner.harness == null) return 'unknownOwner';
    if (!owner.hasSameScope(evidence.owner) ||
        connectedVersion != evidence.connectedVersion) {
      return 'evidenceScopeMismatch';
    }
    if (owner is SessionOwner) {
      final kind = evidence.ownership?.effectiveKindAt(
        now,
        maxAge: maxProofAge,
      );
      if (kind == null ||
          kind == OwnershipKind.unknown ||
          (mutating &&
              kind != OwnershipKind.liveShared &&
              kind != OwnershipKind.hostOwned)) {
        return 'ownershipUnavailable';
      }
    } else if (evidence.authorityProof?.isFreshAt(now, maxAge: maxProofAge) !=
        true) {
      return 'authorityUnverified';
    }
    if (negotiated != true) return 'featureUnverified';
    if (modelAllowed != true) return 'modelUnavailable';
    if (policyAllowed != true) return 'policyUnavailable';
    if (platformAllowed != true) return 'platformUnavailable';
    if (stateAllowed != true) return 'stateUnavailable';
    return null;
  }
}

final class CapabilitySet {
  CapabilitySet(
    Map<String, Capability> values, {
    required this.harness,
    required String connectedVersion,
    this.scope,
  }) : values = immutableMap(values),
       connectedVersion = requireText(connectedVersion) {
    if (scope != null && scope!.harness != harness) {
      throw ArgumentError('Capability scope belongs to another harness');
    }
    for (final name in this.values.keys) {
      requireText(name, 'capability');
    }
  }
  final HarnessRef harness;
  final String connectedVersion;
  final DomainOwner? scope;
  final Map<String, Capability> values;
  Capability? operator [](String name) => values[name];

  void requireAvailable(String name, {required CapabilityContext context}) {
    if (context.owner.harness != harness ||
        context.connectedVersion != connectedVersion ||
        (scope != null && !scope!.hasSameScope(context.owner))) {
      throw CapabilityUnavailable(name, reason: 'capabilityScopeMismatch');
    }
    final capability = values[name];
    final denial = capability?.isAvailable == true
        ? context.denialReason
        : capability?.reason ?? 'capabilityUnverified';
    if (denial != null) throw CapabilityUnavailable(name, reason: denial);
  }

  /// Calls the supplied boundary only after the complete capability guard.
  Future<T> invoke<T>(
    String name, {
    required CapabilityContext context,
    required Future<T> Function() mutation,
  }) {
    if (!context.mutating) {
      throw CapabilityUnavailable(name, reason: 'mutationContextRequired');
    }
    requireAvailable(name, context: context);
    return mutation();
  }
}
