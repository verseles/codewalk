import 'values.dart';

/// Which changes of a project are compared (#694).
enum ChangeScope {
  /// Staged, unstaged and new files against the last commit.
  uncommitted,

  /// Everything since the branch left its base, uncommitted work included.
  branch,
}

enum FileChangeKind { added, modified, deleted }

/// One changed file with its unified diff. It knows no scope, so the changes
/// of a turn (#287) read the same.
final class FileChange {
  FileChange({
    required String path,
    required this.kind,
    this.additions = 0,
    this.deletions = 0,
    this.patch,
    this.folder = false,
    this.inProject = true,
  }) : path = requireText(path) {
    if (additions < 0 || deletions < 0) {
      throw ArgumentError('Negative line count');
    }
  }

  /// Relative to the project folder; the harness's own name for it when not
  /// [inProject].
  final String path;
  final OpenValue<FileChangeKind> kind;
  final int additions;
  final int deletions;

  /// The unified diff. Null when it was not read, or when the harness left it
  /// out: [ChangeSet.patches] tells which.
  final String? patch;

  /// A folder told as one entry, whose files are not listed.
  final bool folder;

  /// Whether [path] can be opened as a file of the project.
  final bool inProject;
}

/// Why a scope has nothing to compare.
enum ChangesGap { noVersionControl, noBase }

/// The changed files of one scope, in the harness's order.
final class ChangeSet {
  ChangeSet({
    Iterable<FileChange> files = const [],
    this.patches = true,
    this.branch,
    this.base,
    this.gap,
  }) : files = immutableList(files);

  final List<FileChange> files;

  /// Whether the diffs were read with the list.
  final bool patches;

  /// Names to show: the current branch, and what it is compared with.
  final String? branch;
  final String? base;
  final ChangesGap? gap;
}
