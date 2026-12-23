import 'package:codewalk_core/codewalk_core.dart';
import 'package:test/test.dart';

void main() {
  test('ChangeCapabilities defines the canonical changes.read key', () {
    expect(ChangeCapabilities.read, 'changes.read');
    expect(ChangeCapabilities.keys, [ChangeCapabilities.read]);
  });

  test('a changed file has a path and no negative count', () {
    const kind = OpenValue<FileChangeKind>.known(FileChangeKind.modified);
    expect(() => FileChange(path: '', kind: kind), throwsArgumentError);
    expect(
      () => FileChange(path: 'a', kind: kind, additions: -1),
      throwsArgumentError,
    );
    expect(
      () => FileChange(path: 'a', kind: kind, deletions: -1),
      throwsArgumentError,
    );
    final change = FileChange(path: 'a', kind: kind);
    expect(
      (change.patch, change.folder, change.inProject),
      (null, false, true),
    );
  });

  test('a set keeps its own files', () {
    final files = [
      FileChange(
        path: 'a',
        kind: OpenValue.parse('moved', FileChangeKind.values),
      ),
    ];
    final set = ChangeSet(files: files);
    files.clear();
    expect(set.files.single.kind.isKnown, isFalse);
    expect(set.patches, isTrue);
    expect(() => set.files.clear(), throwsUnsupportedError);
  });
}
