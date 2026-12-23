/// A standing approval the server keeps for a project: what matches it runs
/// without asking (#680). It does not say who saved it.
final class SavedApproval {
  const SavedApproval({
    required this.id,
    required this.action,
    required this.pattern,
    this.savedAt,
    this.sharedAcrossFolders = false,
  });

  /// The server's own id, never shown.
  final String id;

  /// What it allows, such as a tool, and the targets it allows it for; the
  /// adapter has redacted both.
  final String action;
  final String pattern;
  final DateTime? savedAt;

  /// Whether it also applies to folders outside this project.
  final bool sharedAcrossFolders;
}
