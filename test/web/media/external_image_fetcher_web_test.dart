@TestOn('browser')
library;

import 'package:codewalk/platform/media/external_image_fetcher.dart';
import 'package:codewalk/shared/rendering/markdown_image_loader.dart';
import 'package:codewalk/shared/rendering/markdown_image_source.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'browser external image fetcher rejects invalid targets without network',
    () async {
      final fetcher = createExternalImageFetcher();

      for (final uri in [
        Uri.parse('data:image/png;base64,iVBORw0KGgo='),
        Uri.parse('file:///etc/passwd'),
        Uri.parse('https://user:pass@example.test/a.png'),
        Uri.parse('https:///missing-host.png'),
      ]) {
        await expectLater(
          fetcher.fetch(uri, maxBytes: maxMarkdownImageBytes).result,
          throwsA(
            isA<MarkdownImageException>().having(
              (e) => e.failure,
              'failure',
              MarkdownImageFailure.unsupported,
            ),
          ),
        );
      }

      await expectLater(
        fetcher
            .fetch(Uri.parse('https://example.test/a.png'), maxBytes: 0)
            .result,
        throwsA(
          isA<MarkdownImageException>().having(
            (e) => e.failure,
            'failure',
            MarkdownImageFailure.unsupported,
          ),
        ),
      );
    },
  );
}
