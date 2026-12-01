import 'package:codewalk/shared/rendering/markdown_content.dart';
import 'package:codewalk/shared/rendering/markdown_image_source.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:markdown/markdown.dart' as md;

void main() {
  group('classifyMarkdownImageSource', () {
    test('classifies http, https, and scheme-relative URLs as external', () {
      final https = classifyMarkdownImageSource('https://example.test/a.png#1');
      expect(https, isA<ExternalMarkdownImage>());
      expect(
        (https as ExternalMarkdownImage).fetchUri.toString(),
        'https://example.test/a.png',
      );
      expect(https.fallbackLabel, 'example.test');

      final http = classifyMarkdownImageSource('HTTP://127.0.0.1:8080/b.jpg');
      expect(http, isA<ExternalMarkdownImage>());
      expect(
        (http as ExternalMarkdownImage).uri.toString(),
        'http://127.0.0.1:8080/b.jpg',
      );

      final schemeRel = classifyMarkdownImageSource('//cdn.example.test/c.gif');
      expect(schemeRel, isA<ExternalMarkdownImage>());
      expect(
        (schemeRel as ExternalMarkdownImage).uri.toString(),
        'https://cdn.example.test/c.gif',
      );
    });

    test(
      'rejects URLs with credentials, missing hosts, or disallowed schemes',
      () {
        for (final raw in [
          '',
          '   ',
          'https://user:pass@example.test/a.png',
          'https:///missing-host.png',
          'data:image/png;base64,iVBORw0KGgo=',
          'javascript:alert(1)',
          'blob:https://example.test/123',
          'ftp://example.test/a.png',
          'mailto:user@example.test',
          'custom:foo/bar.png',
          '#anchor-only',
          '?query-only',
          'bad\nline.png',
          'bad%00null.png',
        ]) {
          final target = classifyMarkdownImageSource(raw, projectRoot: '/repo');
          expect(
            target,
            isA<UnavailableMarkdownImage>(),
            reason: 'Expected unavailable for "$raw"',
          );
        }
      },
    );

    test('classifies POSIX relative, absolute, and file:/// project paths', () {
      final rel = classifyMarkdownImageSource(
        'docs/my%20chart.png',
        projectRoot: '/repo',
      );
      expect(rel, isA<LocalMarkdownImage>());
      expect((rel as LocalMarkdownImage).relativePath, 'docs/my chart.png');
      expect(rel.fallbackLabel, 'my chart.png');

      final literalPercent = classifyMarkdownImageSource(
        'charts/100%-done.png',
        projectRoot: '/repo',
      );
      expect(literalPercent, isA<LocalMarkdownImage>());
      expect(
        (literalPercent as LocalMarkdownImage).relativePath,
        'charts/100%-done.png',
      );

      final invalidUtf8Escape = classifyMarkdownImageSource(
        'charts/bad%FF.png',
        projectRoot: '/repo',
      );
      expect(invalidUtf8Escape, isA<LocalMarkdownImage>());
      expect(
        (invalidUtf8Escape as LocalMarkdownImage).relativePath,
        'charts/bad%FF.png',
      );

      final dot = classifyMarkdownImageSource(
        './assets/logo.webp',
        projectRoot: '/repo',
      );
      expect(dot, isA<LocalMarkdownImage>());
      expect((dot as LocalMarkdownImage).relativePath, 'assets/logo.webp');

      final abs = classifyMarkdownImageSource(
        '/repo/docs/arch.png',
        projectRoot: '/repo',
      );
      expect(abs, isA<LocalMarkdownImage>());
      expect((abs as LocalMarkdownImage).relativePath, 'docs/arch.png');

      final fileUri = classifyMarkdownImageSource(
        'file:///repo/docs/my%20pic.jpg',
        projectRoot: '/repo',
      );
      expect(fileUri, isA<LocalMarkdownImage>());
      expect((fileUri as LocalMarkdownImage).relativePath, 'docs/my pic.jpg');
    });

    test('classifies Windows project paths and confines them to root', () {
      final rel = classifyMarkdownImageSource(
        r'assets\shot.png',
        projectRoot: r'C:\work\app',
      );
      expect(rel, isA<LocalMarkdownImage>());
      expect((rel as LocalMarkdownImage).relativePath, 'assets/shot.png');

      final drive = classifyMarkdownImageSource(
        r'c:\WORK\app\docs\fig.png',
        projectRoot: r'C:\work\app',
      );
      expect(drive, isA<LocalMarkdownImage>());
      expect((drive as LocalMarkdownImage).relativePath, 'docs/fig.png');

      final fileUri = classifyMarkdownImageSource(
        'file:///C:/work/app/docs/fig.png',
        projectRoot: r'C:\work\app',
      );
      expect(fileUri, isA<LocalMarkdownImage>());
      expect((fileUri as LocalMarkdownImage).relativePath, 'docs/fig.png');

      final escape = classifyMarkdownImageSource(
        r'D:\other\fig.png',
        projectRoot: r'C:\work\app',
      );
      expect(escape, isA<UnavailableMarkdownImage>());
      expect(
        (escape as UnavailableMarkdownImage).reason,
        MarkdownImageUnavailableReason.outsideProject,
      );
    });

    test(
      'rejects path traversal, escapes, file:// with host, and missing root',
      () {
        for (final raw in [
          '../secret.png',
          '%2e%2e/secret.png',
          '%2e%2e/%ZZ/secret.png',
          '%2e%2e/%FF/secret.png',
          'docs/../../secret.png',
          '/etc/passwd',
          'file:///etc/passwd',
          '~/secret.png',
        ]) {
          final target = classifyMarkdownImageSource(raw, projectRoot: '/repo');
          expect(
            target,
            isA<UnavailableMarkdownImage>(),
            reason: 'Expected escape rejection for "$raw"',
          );
          expect(
            (target as UnavailableMarkdownImage).reason,
            MarkdownImageUnavailableReason.outsideProject,
          );
        }

        for (final raw in [
          'file://evil.host/repo/a.png',
          'file://localhost/repo/a.png',
          'file:///repo/a.png?q=1',
          'file:///repo/a.png#frag',
          r'C:\repo\a.png',
        ]) {
          final target = classifyMarkdownImageSource(raw, projectRoot: '/repo');
          expect(target, isA<UnavailableMarkdownImage>());
          expect(
            (target as UnavailableMarkdownImage).reason,
            MarkdownImageUnavailableReason.unsupportedScheme,
          );
        }

        final noRoot = classifyMarkdownImageSource('docs/a.png');
        expect(noRoot, isA<UnavailableMarkdownImage>());
        expect(
          (noRoot as UnavailableMarkdownImage).reason,
          MarkdownImageUnavailableReason.noProjectAccess,
        );

        final fileNoRoot = classifyMarkdownImageSource('file:///repo/a.png');
        expect(fileNoRoot, isA<UnavailableMarkdownImage>());
        expect(
          (fileNoRoot as UnavailableMarkdownImage).reason,
          MarkdownImageUnavailableReason.noProjectAccess,
        );
      },
    );
  });

  group('markdownImageLayouts', () {
    final gfm = md.ExtensionSet.gitHubFlavored;

    test('marks sole-line images standalone and shared-line images inline', () {
      expect(markdownImageLayouts('![a](a.png)', gfm), [
        MarkdownImageLayout.standalone,
      ]);

      expect(markdownImageLayouts('Before:\n![a](a.png)\nAfter.', gfm), [
        MarkdownImageLayout.standalone,
      ]);

      expect(markdownImageLayouts('Line  \n![a](a.png)  \nNext', gfm), [
        MarkdownImageLayout.standalone,
      ]);

      expect(markdownImageLayouts('- ![a](a.png)\n\n> ![b](b.png)', gfm), [
        MarkdownImageLayout.standalone,
        MarkdownImageLayout.standalone,
      ]);

      expect(markdownImageLayouts('See ![a](a.png) here', gfm), [
        MarkdownImageLayout.inline,
      ]);

      expect(markdownImageLayouts('![a](1.png) ![b](2.png)', gfm), [
        MarkdownImageLayout.inline,
        MarkdownImageLayout.inline,
      ]);

      expect(
        markdownImageLayouts('[![badge](b.png)](https://example.test)', gfm),
        [MarkdownImageLayout.inline],
      );

      expect(markdownImageLayouts('# ![title](a.png)', gfm), [
        MarkdownImageLayout.inline,
      ]);

      expect(
        markdownImageLayouts('| Col |\n| --- |\n| ![cell](a.png) |', gfm),
        [MarkdownImageLayout.inline],
      );
    });

    test(
      'trailingFitsInline places trailing stats below a standalone image',
      () {
        expect(
          trailingFitsInline(
            'Result:\n![chart](out.png)',
            gfm,
            imagesEnabled: true,
          ),
          isFalse,
        );
        expect(
          trailingFitsInline('![chart](out.png)', gfm, imagesEnabled: true),
          isFalse,
        );
        expect(
          trailingFitsInline(
            'See ![icon](icon.png) done.',
            gfm,
            imagesEnabled: true,
          ),
          isTrue,
        );
      },
    );
  });
}
