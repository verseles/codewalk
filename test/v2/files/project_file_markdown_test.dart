import 'package:codewalk/features/files/project_file_markdown.dart';
import 'package:codewalk/shared/rendering/markdown_image_source.dart';
import 'package:codewalk/shared/rendering/project_document_link.dart';
import 'package:codewalk/shared/sessions/session_project_files.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('frontmatter', () {
    test('becomes a yaml block', () {
      expect(
        markdownWithFrontmatter('---\ntitle: A\ntags: [b]\n---\n# Hi\n'),
        '```yaml\ntitle: A\ntags: [b]\n```\n\n# Hi\n',
      );
      expect(
        markdownWithFrontmatter('---\ntitle: A\n...\nText'),
        '```yaml\ntitle: A\n```\n\nText',
      );
      expect(
        markdownWithFrontmatter('---\ntitle: A\n---'),
        '```yaml\ntitle: A\n```\n\n',
      );
    });

    test('an empty one is dropped', () {
      expect(markdownWithFrontmatter('---\n---\n# Hi'), '# Hi');
      expect(markdownWithFrontmatter('---\n\n---\n# Hi'), '# Hi');
    });

    test('an unclosed one, or a rule elsewhere, stays as written', () {
      for (final source in [
        '---\ntitle: A\n# Hi',
        '# Hi\n---\na\n---\n',
        '---',
      ]) {
        expect(markdownWithFrontmatter(source), source);
      }
    });

    test('backticks in it cannot close its block', () {
      expect(
        markdownWithFrontmatter('---\na: |\n  ````\n  x\n---\n[y](z)'),
        '`````yaml\na: |\n  ````\n  x\n`````\n\n[y](z)',
      );
    });
  });

  group('document links', () {
    String? path(String href, {String root = '/app', String folder = 'docs'}) {
      final link = projectDocumentLink(root, folder, href);
      return link == null ? null : '${link.path}${link.folder ? '/' : ''}';
    }

    test('start at the folder of the document', () {
      expect(path('a.md'), 'docs/a.md');
      expect(path('./a.md'), 'docs/a.md');
      expect(path('../README.md'), 'README.md');
      expect(path('sub/../../lib/x.dart'), 'lib/x.dart');
      expect(path('my%20file.md'), 'docs/my file.md');
      expect(path('a.md?plain=1'), 'docs/a.md');
      expect(path('a.md#some-heading'), 'docs/a.md');
      expect(path('a.md', folder: ''), 'a.md');
      expect(path('/app/lib/x.dart'), 'lib/x.dart');
      expect(path('file:///app/lib/x.dart'), 'lib/x.dart');
      expect(
        path(r'..\b.md', root: r'C:\App', folder: r'docs\sub'),
        'docs/b.md',
      );
    });

    test('carry their line and column', () {
      ({String path, bool folder, int? line, int? column})? link(String href) =>
          projectDocumentLink('/app', '', href);
      expect(link('a.dart#L12'), (
        path: 'a.dart',
        folder: false,
        line: 12,
        column: null,
      ));
      expect(link('a.dart:3:4'), (
        path: 'a.dart',
        folder: false,
        line: 3,
        column: 4,
      ));
      expect(link('a.dart#usage')?.line, isNull);
    });

    test('a trailing slash is a folder', () {
      expect(path('img/'), 'docs/img/');
      expect(path('./'), 'docs/');
      expect(path('..'), '/');
      expect(path('../'), '/');
      expect(path('../lib/'), 'lib/');
      expect(path('/app/lib/'), 'lib/');
      expect(path(r'img\', root: r'C:\App'), 'docs/img/');
    });

    test('nothing leaves the project', () {
      for (final href in [
        '../../etc/passwd',
        '%2e%2e/%2e%2e/etc/passwd',
        '../..',
        '../../',
        '/etc/passwd',
        '/etc/',
        '/',
        'file:///etc/passwd',
        'file://host/app/a.md',
        '~/x.md',
        r'C:\Windows\x.md',
        'C:/Windows/',
        'javascript:alert(1)',
        'javascript:alert(1)//',
        'data:text/html,x',
        'intent://x/#Intent;end',
        'tel:5551234',
        '#heading',
        '?x',
        '',
        'https://example.test/a.md',
        'www.example.test/',
        '//example.test/a.md',
        'mailto:a@example.test',
        'a\u0000b.md',
      ]) {
        expect(path(href), isNull, reason: href);
      }
      for (final href in [r'..\..\x.md', r'D:\x.md', r'.. \..\x.md']) {
        expect(path(href, root: r'C:\App'), isNull, reason: href);
      }
    });
  });

  test('a folder is where a relative path starts', () {
    String? at(String path, [String folder = 'a/b']) =>
        projectRelativePath('/app', path, folder: folder);
    expect(at('x.md'), 'a/b/x.md');
    expect(at('../../x.md'), 'x.md');
    expect(at('../../../x.md'), isNull);
    expect(at('../..'), isNull);
    expect(at('/app/x.md'), 'x.md');
    expect(at('/etc/x.md'), isNull);
    expect(at('~/x.md'), isNull);
    // Windows ignores the spaces after a dot name.
    String? windows(String path) =>
        projectRelativePath(r'C:\App', path, folder: 'docs');
    expect(windows(r'.. \x.md'), 'x.md');
    expect(windows(r'. \x.md'), 'docs/x.md');
    expect(windows(r'.. \.. \x.md'), isNull);
    expect(windows(r'...\x.md'), isNull);
    expect(projectRelativePath('/app', '.. /x.md', folder: 'a'), 'a/.. /x.md');
    // Running text starts at the root, but for `./` and `../`.
    expect(projectTextPath('/app', 'lib/x.dart', folder: 'a'), 'lib/x.dart');
    expect(projectTextPath('/app', '../x.dart', folder: 'a'), 'x.dart');
    expect(projectTextPath('/app', '../x.dart'), isNull);
  });

  test('a document image starts at its folder and drops its query', () {
    MarkdownImageTarget at(String src) =>
        classifyMarkdownImageSource(src, projectRoot: '/app', folder: 'docs');
    String? local(String src) => switch (at(src)) {
      LocalMarkdownImage(:final relativePath) => relativePath,
      _ => null,
    };
    expect(local('img/a.png'), 'docs/img/a.png');
    expect(local('../a.png?raw=true'), 'a.png');
    expect(local('a%3Fb.png#x'), 'docs/a?b.png');
    expect(local('../../a.png'), isNull);
    expect(local('%2e%2e/%2e%2e/a.png'), isNull);
    expect(at('https://example.test/a.png'), isA<ExternalMarkdownImage>());
    // Outside a document a query stays part of the name, as before.
    expect(
      (classifyMarkdownImageSource('a.png?x', projectRoot: '/app')
              as LocalMarkdownImage)
          .relativePath,
      'a.png?x',
    );
  });
}
