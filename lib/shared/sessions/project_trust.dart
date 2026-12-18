/// A source that may need the user's consent before it starts a project.
/// A null gate means the action needs no consent. A failed lookup does not
/// authorize the action.
abstract interface class ProjectTrustSource {
  Future<ProjectTrustGate?> projectTrust({String? directory});
}

final class ProjectTrustGate {
  const ProjectTrustGate({required this.directory, required this.approve});

  final String directory;

  /// Records consent if the same binding and directory are still current.
  final Future<bool> Function() approve;
}
