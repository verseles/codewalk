import 'dart:async';

import 'package:codewalk/shared/sessions/session_project_changes.dart';
import 'package:codewalk/shared/sessions/session_project_files.dart';
import 'package:codewalk_core/codewalk_core.dart';

import '../files/files_fakes.dart';

/// Answers each read with what its scope holds at that moment: a [ChangeSet]
/// or a [ProjectFileFailure]. A list read without patches loses them, as the
/// port does.
class ChangesFake implements ProjectChanges {
  ChangesFake({this.root = '/w'});

  @override
  final String root;
  final answers = <ChangeScope, Object>{
    for (final scope in ChangeScope.values) scope: ChangeSet(),
  };

  /// Answers a read of the diffs instead of [answers].
  Object? patchAnswer;

  /// Each read as asked, and those dropped.
  final reads = <(ChangeScope, bool)>[];
  final cancelled = <(ChangeScope, bool)>[];

  /// A read waits for it.
  Completer<void>? held;

  set uncommitted(List<FileChange> files) => answers[ChangeScope.uncommitted] =
      ChangeSet(files: files, branch: 'feature');

  @override
  ProjectFileRead<ChangeSet> read(ChangeScope scope, {required bool patches}) {
    reads.add((scope, patches));
    Future<ChangeSet> answer() async {
      await held?.future;
      final whole = patches || scope == ChangeScope.branch;
      switch (whole ? patchAnswer ?? answers[scope] : answers[scope]) {
        case final ChangeSet set when whole || set.gap != null:
          return set;
        case final ChangeSet set:
          return ChangeSet(
            branch: set.branch,
            patches: set.files.isEmpty,
            files: [
              for (final file in set.files)
                FileChange(
                  path: file.path,
                  kind: file.kind,
                  additions: file.additions,
                  deletions: file.deletions,
                  folder: file.folder,
                  inProject: file.inProject,
                ),
            ],
          );
        case final ProjectFileFailure failure:
          throw ProjectFileException(failure);
        default:
          throw StateError('No answer');
      }
    }

    return FakeRead(answer(), onCancel: () => cancelled.add((scope, patches)));
  }
}

FileChange change(
  String path, {
  String? patch,
  int? additions,
  int? deletions,
  FileChangeKind kind = FileChangeKind.modified,
  bool folder = false,
  bool inProject = true,
}) {
  int count(String sign) => patch == null
      ? 0
      : patch
            .split('\n')
            .where((line) => line.startsWith(sign) && line.length < 4000)
            .length;
  return FileChange(
    path: path,
    kind: OpenValue.known(kind),
    additions: additions ?? count('+'),
    deletions: deletions ?? count('-'),
    patch: patch,
    folder: folder,
    inProject: inProject,
  );
}

/// A hunk that puts [added] new lines, named [name], after old line [after],
/// with a line of context on each side.
String hunk(int after, int added, {String name = 'new', String heading = ''}) =>
    '@@ -$after,2 +$after,${added + 2} @@ $heading\n'
    ' old $after\n'
    '${[for (var i = 1; i <= added; i++) '+$name $i\n'].join()}'
    ' old ${after + 1}\n';
