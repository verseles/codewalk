/// What a folder is to version control (#699).
final class CheckoutInfo {
  const CheckoutInfo({
    required this.directory,
    required this.projectId,
    required this.root,
    required this.origin,
    required this.repository,
    this.branch,
  });

  final String directory;

  /// The harness's identity of the repository, shared by its clones.
  final String projectId;

  /// The top folder of the checkout that holds [directory].
  final String root;

  /// The checkout a worktree was made from; [root] itself otherwise.
  final String origin;

  /// Whether the folder is in a repository worktrees can be made of.
  final bool repository;

  /// The branch checked out, or null when detached or not told.
  final String? branch;

  bool get isWorktree => root != origin;

  /// Whether a worktree can start here: only at the top of a checkout.
  bool get startsWorktrees => repository && directory == root;
}

/// One checkout of a repository; [removable] is false for the ones the
/// harness did not make.
final class Worktree {
  const Worktree({required this.directory, required this.removable});

  final String directory;
  final bool removable;

  @override
  bool operator ==(Object other) =>
      other is Worktree &&
      other.directory == directory &&
      other.removable == removable;

  @override
  int get hashCode => Object.hash(directory, removable);
}

/// Where a worktree can start: the [base] the harness suggests, if any, and
/// the branches found.
final class BranchChoices {
  const BranchChoices({this.base, this.branches = const []});

  final String? base;
  final List<String> branches;
}

/// How a request about a worktree ended.
enum WorktreeOutcome {
  done,

  /// The harness said no.
  refused,

  /// The answer was lost; the list of worktrees decides, never a repeat.
  uncertain,

  /// Nothing was sent.
  unavailable,
}

final class WorktreeCreation {
  const WorktreeCreation(this.outcome, {this.directory, this.reason});

  final WorktreeOutcome outcome;

  /// The folder made, when [outcome] is done.
  final String? directory;

  /// The harness's own words for a refusal, redacted.
  final String? reason;
}

/// What removing a worktree would touch, read just before it.
final class WorktreeUse {
  const WorktreeUse({
    required this.conversations,
    required this.complete,
    required this.running,
    this.branch,
  });

  /// The conversations there, sub-agents left out; more when not [complete].
  final int conversations;
  final bool complete;

  /// Whether one of them, or a sub-agent, runs; null when it cannot be told.
  final bool? running;

  /// The branch checked out, or null when detached or not told: its commits
  /// may then be on no branch.
  final String? branch;
}

final class WorktreeRemoval {
  const WorktreeRemoval(this.outcome, {this.reason, this.needsForce = false});

  final WorktreeOutcome outcome;
  final String? reason;

  /// It holds changes that only a forced removal discards.
  final bool needsForce;
}
