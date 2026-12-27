import 'package:codewalk/shared/rendering/file_path_markdown.dart';
import 'package:codewalk/shared/rendering/markdown_content.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Titled links to project files in a message (#747).
void main() {
  Future<({List<String> files, List<String> links})> tap(
    WidgetTester tester,
    String target, {
    String? root = '/srv/app',
    String? folder,
    bool opens = true,
  }) async {
    final files = <String>[];
    final links = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FileLinkScope(
            root: root,
            folder: folder,
            child: MarkdownContent(
              source: 'See [the title]($target) now.',
              onLink: (_, href, _) => links.add(href),
              onFile: opens
                  ? (file) => files.add(
                      '${file.path} ${file.lineNumber} ${file.columnNumber}',
                    )
                  : null,
            ),
          ),
        ),
      ),
    );
    await tester.tapOnText(find.textRange.ofSubstring('the title'));
    await tester.pump();
    return (files: files, links: links);
  }

  for (final (target, file) in [
    ('docs/a.txt', 'docs/a.txt null null'),
    ('./docs/a.txt', 'docs/a.txt null null'),
    ('/srv/app/docs/a.txt', 'docs/a.txt null null'),
    ('docs/a.md', 'docs/a.md null null'),
    ('README.md', 'README.md null null'),
    // Nothing is read before the tap: a bare name may be a file.
    ('LICENSE', 'LICENSE null null'),
    ('docs/my%20file.md', 'docs/my file.md null null'),
    ('lib/x.dart:12:3', 'lib/x.dart 12 3'),
    ('lib/x.dart#L9', 'lib/x.dart 9 null'),
  ]) {
    testWidgets('$target opens the project file', (tester) async {
      final done = await tap(tester, target);
      expect(done.files, [file]);
      expect(done.links, isEmpty);
    });
  }

  for (final target in [
    'https://example.com/a.md',
    'www.example.com/a.md',
    'mailto:a@example.com',
    'javascript:alert(1)',
    '#part',
    '../outside.md',
    '/etc/passwd',
    'docs/',
  ]) {
    testWidgets('$target stays an ordinary link', (tester) async {
      final done = await tap(tester, target);
      expect(done.files, isEmpty);
      expect(done.links, [target]);
    });
  }

  testWidgets('without an open project it stays an ordinary link', (
    tester,
  ) async {
    expect((await tap(tester, 'docs/a.txt', root: null)).links, ['docs/a.txt']);
    expect((await tap(tester, 'docs/a.txt', opens: false)).links, [
      'docs/a.txt',
    ]);
  });

  testWidgets('a project document resolves its own links', (tester) async {
    final done = await tap(tester, 'a.md', folder: 'docs');
    expect(done.files, isEmpty);
    expect(done.links, ['a.md']);
  });
}
