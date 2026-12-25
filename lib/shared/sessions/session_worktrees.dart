import 'package:codewalk_core/codewalk_core.dart';

/// The worktrees of a server's repositories (#699). A catalog source that
/// implements it declares [WorktreeCapabilities.manage]; the app never runs
/// Git itself, so without one no control shows.
abstract interface class SessionWorktreeSource {
  /// By [WorktreeCapabilities] key, known before any read.
  Map<String, Capability> get worktreeCapabilities;

  /// What [directory] is to version control. Throws when it cannot be read,
  /// which is not the same as a folder without any.
  Future<CheckoutInfo> checkout(String directory);

  /// The checkout the worktree [directory] was made from, with the
  /// repository's identity, or null when it is no worktree. One small read.
  Future<({String projectId, String origin})?> worktreeOrigin(String directory);

  /// Every checkout kept for the repository [projectId].
  Future<List<Worktree>> worktrees(String projectId);

  /// Has the server look for worktrees made outside it.
  Future<bool> refreshWorktrees(String projectId);

  /// Where a worktree of [directory] can start.
  Future<BranchChoices> branches(String directory, {String search});

  /// Sent once. It can take as long as the project's setup script.
  Future<WorktreeCreation> createWorktree({
    required String projectId,
    required String from,
    required String name,
    String? branch,
  });

  /// What is in the worktree [directory], for a removal to be decided on.
  Future<WorktreeUse> worktreeUse(String directory);

  /// Sent once. [force] also discards what was not committed.
  Future<WorktreeRemoval> removeWorktree({
    required String projectId,
    required String directory,
    required bool force,
  });
}
