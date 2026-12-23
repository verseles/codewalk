import 'package:codewalk_core/codewalk_core.dart';

import 'session_project_files.dart';

/// What changed in one session's project (#694), read when asked. A read
/// fails with [ProjectFileException], as the project's files do.
abstract interface class ProjectChanges {
  /// The project directory as the session's server names it.
  String get root;

  /// The changed files of [scope]. The diffs come with [patches], and may
  /// come without; reading them may be reading all of them.
  ProjectFileRead<ChangeSet> read(ChangeScope scope, {required bool patches});
}

/// A live session that can tell what changed in its project.
abstract interface class SessionProjectChangesSource {
  /// The changes under [root], the session's project directory; null without
  /// `changes.read` or an open lease.
  ProjectChanges? projectChanges(String root);
}

final class _ProjectChangesRelay implements ProjectChanges {
  _ProjectChangesRelay(this.root, this._resolve);

  @override
  final String root;
  final ProjectChanges? Function() _resolve;

  @override
  ProjectFileRead<ChangeSet> read(ChangeScope scope, {required bool patches}) =>
      _resolve()?.read(scope, patches: patches) ?? ProjectFileRead.stale();
}

/// Keeps one [ProjectChanges] per project root for a live session, so an open
/// screen survives reconnects: each read goes through the current lease, and
/// fails as [ProjectFileFailure.stale] while there is none.
final class ProjectChangesCache {
  _ProjectChangesRelay? _relay;

  ProjectChanges? kept({
    required String? Function() project,
    required Object? Function() handle,
    required bool closed,
  }) {
    final root = project();
    if (root == null || closed) return null;
    ProjectChanges? lease() {
      final source = handle();
      return project() == root && source is SessionProjectChangesSource
          ? source.projectChanges(root)
          : null;
    }

    final known = _relay;
    if (known != null && known.root == root) return known;
    if (lease() == null) return null;
    return _relay = _ProjectChangesRelay(root, lease);
  }
}
