import 'package:codewalk/shared/sessions/session_project_changes.dart';
import 'package:codewalk/shared/sessions/session_project_files.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter_test/flutter_test.dart';

import '../changes/changes_fakes.dart';

final class _Source implements SessionProjectChangesSource {
  /// Null for a harness without `changes.read`.
  ChangesFake? changes = ChangesFake(root: '/r');
  @override
  ProjectChanges? projectChanges(String root) =>
      changes?.root == root ? changes : null;
}

void main() {
  test('no changes without a project, a lease or the capability', () {
    final cache = ProjectChangesCache();
    final source = _Source();
    ProjectChanges? kept(String? project, Object? handle, {bool? closed}) =>
        cache.kept(
          project: () => project,
          handle: () => handle,
          closed: closed ?? false,
        );
    expect(kept(null, source), isNull);
    expect(kept('/r', source, closed: true), isNull);
    expect(kept('/r', null), isNull);
    expect(kept('/r', Object()), isNull);
    source.changes = null;
    expect(kept('/r', source), isNull);
  });

  test('one per project survives a reconnect; a read without a lease is '
      'stale', () async {
    final cache = ProjectChangesCache();
    final source = _Source();
    Object? handle = source;
    var project = '/r';
    ProjectChanges kept() => cache.kept(
      project: () => project,
      handle: () => handle,
      closed: false,
    )!;
    Future<ChangeSet> read(ProjectChanges changes) =>
        changes.read(ChangeScope.uncommitted, patches: false).result;
    final stale = throwsA(
      isA<ProjectFileException>().having(
        (e) => e.failure,
        'failure',
        ProjectFileFailure.stale,
      ),
    );

    final changes = kept();
    expect(changes.root, '/r');
    await read(changes);
    expect(source.changes!.reads, hasLength(1));
    handle = null;
    expect(kept(), same(changes));
    await expectLater(read(changes), stale);
    handle = source;
    await read(changes);
    project = '/other';
    await expectLater(read(changes), stale);
    source.changes = ChangesFake(root: '/other');
    expect(kept().root, '/other');
  });
}
