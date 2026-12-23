import 'package:codewalk_core/codewalk_core.dart';
import 'package:test/test.dart';

/// Each line as `sign old new text`.
List<String> shown(DiffSection section) => [
  for (final line in section.lines)
    '${switch (line.kind) {
      DiffLineKind.context => ' ',
      DiffLineKind.added => '+',
      DiffLineKind.removed => '-',
      DiffLineKind.note => r'\',
    }} ${line.oldLine ?? ''} ${line.newLine ?? ''} ${line.text}',
];

void main() {
  test('numbers and counts over two hunks', () {
    final diff = FileDiff.parse('''
diff --git a/x.dart b/x.dart
index 7cab485..4df101c 100644
--- a/x.dart
+++ b/x.dart
@@ -7,3 +7,4 @@ void main() {
 seven
-eight
+EIGHT
+more

@@ -57,2 +58,1 @@
-gone
 last
''');
    expect(diff.sections, hasLength(2));
    final [first, second] = diff.sections;
    expect(first.heading, 'void main() {');
    expect((first.oldStart, first.oldCount), (7, 3));
    expect((first.newStart, first.newCount), (7, 4));
    expect(shown(first), [
      '  7 7 seven',
      '- 8  eight',
      '+  8 EIGHT',
      '+  9 more',
      '  9 10 ',
    ]);
    expect((first.added, first.removed), (2, 1));
    expect(shown(second), ['- 57  gone', '  58 58 last']);
    expect(diff.firstChangedLine, 8);
    expect((diff.binary, diff.submodule, diff.cut), (false, false, false));
    expect(diff.notes, isEmpty);
  });

  test('lines that look like headers stay lines', () {
    final diff = FileDiff.parse('''
--- a/x.sql
+++ b/x.sql
@@ -1,2 +1,2 @@
--- old comment
-@@ -1 +1 @@
+++ x
+diff --git a/y b/y
''');
    expect(shown(diff.sections.single), [
      '- 1  -- old comment',
      '- 2  @@ -1 +1 @@',
      '+  1 ++ x',
      '+  2 diff --git a/y b/y',
    ]);
  });

  test('a new file, a deleted one and a missing final newline', () {
    final added = FileDiff.parse('''
diff --git a/n b/n
new file mode 100644
--- /dev/null
+++ b/n\t
@@ -0,0 +1 @@
+nonl
\\ No newline at end of file
''');
    expect(shown(added.sections.single), [
      '+  1 nonl',
      r'\   No newline at end of file',
    ]);
    expect(added.firstChangedLine, 1);
    final deleted = FileDiff.parse('@@ -1 +0,0 @@\n-bye');
    expect(shown(deleted.sections.single), ['- 1  bye']);
    expect(deleted.firstChangedLine, 1);
  });

  test('a removal opens the file where the text was', () {
    final diff = FileDiff.parse('@@ -4,3 +4,2 @@\n a\n-b\n c\n');
    expect(diff.firstChangedLine, 5);
  });

  test('files without lines say what they are', () {
    final binary = FileDiff.parse(
      'diff --git a/b.dat b/b.dat\nindex 1..2 100644\n'
      'Binary files a/b.dat and b/b.dat differ\n',
    );
    expect(binary.binary, isTrue);
    expect(binary.sections, isEmpty);
    expect(binary.firstChangedLine, isNull);
    expect(FileDiff.parse('GIT binary patch\nliteral 3\n').binary, isTrue);

    final mode = FileDiff.parse(
      'diff --git a/run.sh b/run.sh\nold mode 100644\nnew mode 100755\n',
    );
    expect(mode.notes, ['old mode 100644', 'new mode 100755']);
    expect(mode.submodule, isFalse);

    final empty = FileDiff.parse(
      'diff --git a/e b/e\nnew file mode 100644\nindex 0000000..e69de29\n',
    );
    expect(empty.notes, isEmpty);
    expect(empty.sections, isEmpty);
    expect(empty.binary, isFalse);
  });

  test('a submodule in either form', () {
    final short = FileDiff.parse('''
diff --git a/lib b/lib
index 83ec9c0..9c4ab9d 160000
--- a/lib
+++ b/lib
@@ -1 +1 @@
-Subproject commit 83ec9c0
+Subproject commit 9c4ab9d
''');
    expect(short.submodule, isTrue);
    expect(short.sections.single.lines, hasLength(2));
    final log = FileDiff.parse(
      'Submodule lib 83ec9c0..9c4ab9d:\n  > Second\n  < First\n',
    );
    expect(log.submodule, isTrue);
    expect(log.notes, [
      'Submodule lib 83ec9c0..9c4ab9d:',
      '  > Second',
      '  < First',
    ]);
  });

  test('carriage returns show only where endings differ', () {
    final same = FileDiff.parse('@@ -1,2 +1,2 @@\r\n a\r\n-b\r\n+c\r\n');
    expect(shown(same.sections.single), ['  1 1 a', '- 2  b', '+  2 c']);
    // As OpenCode sends a file whose endings alone changed.
    final endings = FileDiff.parse('@@ -1,2 +1,2 @@\n-a\r\n-b\r\n+a\n+b\n');
    expect(shown(endings.sections.single), [
      '- 1  a\u240D',
      '- 2  b\u240D',
      '+  1 a',
      '+  2 b',
    ]);
    // The last line has no ending to compare.
    final last = FileDiff.parse(
      '@@ -1,2 +1,2 @@\n a\r\n-b\n\\ No newline at end of file\n'
      '+c\n\\ No newline at end of file\n',
    );
    expect(last.sections.single.lines.first.text, 'a');
  });

  test('a wrong count neither throws nor takes the next header', () {
    final high = FileDiff.parse('@@ -1,9 +1,9 @@\n-a\n+b\n@@ -20 +20 @@\n-c\n');
    expect(high.sections.map(shown), [
      ['- 1  a', '+  1 b'],
      ['- 20  c'],
    ]);
    final joined = FileDiff.parse(
      '@@ -1,9 +1,9 @@\n-a\ndiff --git a/y b/y\n--- a/y\n+++ b/y\n'
      '@@ -3 +3 @@\n+z\n',
    );
    expect(joined.sections.map(shown), [
      ['- 1  a'],
      ['+  3 z'],
    ]);
    final low = FileDiff.parse('@@ -1 +1 @@\n-a\n+b\n+c\n@@ -20 +20 @@\n-d\n');
    expect(low.sections.map(shown), [
      ['- 1  a', '+  1 b'],
      ['- 20  d'],
    ]);
  });

  test('two chunks of one file, and an unmerged one', () {
    final diff = FileDiff.parse(
      '--- a/x\n+++ b/x\n@@ -1 +1 @@\n-a\n+b\n'
      '--- a/x\n+++ b/x\n@@ -1 +1 @@\n-b\n+c\n* Unmerged path x\n',
    );
    expect(diff.sections, hasLength(2));
    expect(diff.sections.last.lines, hasLength(2));
  });

  test('malformed input gives what can be read', () {
    for (final patch in [
      '',
      '\n',
      '@@',
      '@@ -a +b @@\n+x',
      '@@ -1,99999999999 +1 @@\n+x',
      '@@@ -1,2 -1,2 +1,3 @@@\n++x',
      r'\ No newline at end of file',
    ]) {
      expect(FileDiff.parse(patch).sections, isEmpty, reason: patch);
    }
    expect(FileDiff.parse('@@ -1 +1 @@').sections.single.lines, isEmpty);
    expect(FileDiff.parse('@@ -1 +1 @@\n').firstChangedLine, isNull);
  });

  test('long files and long lines are cut and say so', () {
    final many = [for (var i = 0; i < 40; i++) '+$i'].join('\n');
    final file = FileDiff.parse('@@ -0,0 +1,40 @@\n$many', maxLines: 10);
    expect(file.sections.single.lines, hasLength(10));
    expect(file.cut, isTrue);
    final whole = FileDiff.parse('@@ -0,0 +1,40 @@\n$many\n', maxLines: 40);
    expect(whole.cut, isFalse);

    // Never inside a surrogate pair.
    final line = FileDiff.parse(
      '@@ -0,0 +1 @@\n+ab\u{1F600}c',
      maxLineLength: 3,
    );
    expect(line.sections.single.lines.single.text, 'ab');
    expect(line.cut, isTrue);
    final fits = FileDiff.parse(
      '@@ -0,0 +1 @@\n+ab\u{1F600}',
      maxLineLength: 4,
    );
    expect(fits.sections.single.lines.single.text, 'ab\u{1F600}');
    expect(fits.cut, isFalse);
  });
}
