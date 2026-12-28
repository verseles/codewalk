import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/rendering/link_favicons.dart';
import 'package:codewalk/shared/rendering/markdown_content.dart';
import 'package:codewalk/shared/rendering/markdown_image_loader.dart';
import 'package:codewalk/shared/theme/chat_appearance.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

// Valid 1x1 transparent PNG.
final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
);

final class _FakeRead implements MarkdownImageRead<Uint8List> {
  _FakeRead(this.completer, {this.onCancel});

  final Completer<Uint8List> completer;
  final VoidCallback? onCancel;

  @override
  Future<Uint8List> get result => completer.future;

  @override
  void cancel() => onCancel?.call();
}

final class _FakeFetcher implements ExternalImageFetcher {
  _FakeFetcher({this.handler, this.onCancel});

  final Future<Uint8List> Function(Uri uri, int maxBytes)? handler;
  final VoidCallback? onCancel;
  final requests = <Uri>[];

  @override
  MarkdownImageRead<Uint8List> fetch(Uri uri, {required int maxBytes}) {
    requests.add(uri);
    final c = Completer<Uint8List>();
    final future = handler?.call(uri, maxBytes) ?? Future.value(_png);
    future.then(c.complete, onError: c.completeError);
    return _FakeRead(c, onCancel: onCancel);
  }
}

Widget _wrap(
  Widget child, {
  LinkFavicons? favicons,
  bool showLinkFavicons = true,
}) => MaterialApp(
  localizationsDelegates: V2Localizations.localizationsDelegates,
  supportedLocales: V2Localizations.supportedLocales,
  home: Scaffold(
    body: ChatAppearance(
      mathRendering: false,
      conversationTextScale: 1,
      showLinkFavicons: showLinkFavicons,
      linkFavicons: favicons,
      child: child,
    ),
  ),
);

void main() {
  group('linkFaviconHost', () {
    test('accepts public http/https hosts and normalizes case', () {
      expect(
        linkFaviconHost('https://GitHub.COM/verseles/codewalk'),
        'github.com',
      );
      expect(
        linkFaviconHost('http://example.com/path?a=1#frag'),
        'example.com',
      );
      expect(linkFaviconHost('//docs.flutter.dev/ui'), 'docs.flutter.dev');
      expect(linkFaviconHost('www.dart.dev/guides'), 'www.dart.dev');
      expect(linkFaviconHost('https://example.com/a:b?c=1:2'), 'example.com');
    });

    test('rejects non-public, credentialed, port, IP, and non-HTTP URLs', () {
      const rejected = [
        'mailto:user@example.com',
        'javascript:alert(1)',
        'docs/file.md',
        './README.md',
        'https://user:pass@example.com/',
        'https://example.com:8443/',
        'https://example.com:443/',
        'http://example.com:80/',
        'https://user@example.com/',
        'http://127.0.0.1/',
        'http://192.168.1.10/',
        'http://127.1/',
        'http://0x7f.0.0.1/',
        'http://[::1]/',
        'http://localhost/',
        'http://printer.local/',
        'http://server.ts.net/',
        'http://api.internal/',
        'http://box.lan/',
        'http://router.home.arpa/',
        'http://intranet/',
        'https://example.com./',
      ];
      for (final href in rejected) {
        expect(linkFaviconHost(href), isNull, reason: href);
      }
    });

    test('favicon URI sends only https://<host>', () {
      final uri = linkFaviconUri('github.com');
      expect(uri.scheme, 'https');
      expect(uri.host, 't2.gstatic.com');
      expect(uri.path, '/faviconV2');
      expect(uri.queryParameters['url'], 'https://github.com');
    });
  });

  group('LinkFavicons', () {
    test('deduplicates in-flight requests and caches validated PNGs', () async {
      final gate = Completer<Uint8List>();
      final fetcher = _FakeFetcher(handler: (_, _) => gate.future);
      final favicons = LinkFavicons(fetcher: fetcher, delay: Duration.zero);

      final first = favicons.load('github.com');
      final second = favicons.load('github.com');
      expect(fetcher.requests, hasLength(1));

      gate.complete(_png);
      final results = await Future.wait([first, second]);
      expect(results[0], equals(_png));
      expect(results[1], equals(_png));
      expect(favicons.cached('github.com'), equals(_png));

      // Subsequent lookup hits cache without fetching.
      expect(await favicons.load('github.com'), equals(_png));
      expect(fetcher.requests, hasLength(1));
    });

    test('limits concurrent fetches', () async {
      var active = 0;
      var maxActive = 0;
      final gates = <Completer<Uint8List>>[];
      final fetcher = _FakeFetcher(
        handler: (_, _) {
          active++;
          if (active > maxActive) maxActive = active;
          final gate = Completer<Uint8List>();
          gates.add(gate);
          return gate.future.whenComplete(() => active--);
        },
      );
      final favicons = LinkFavicons(fetcher: fetcher, maxConcurrent: 2);

      final futures = [
        for (var i = 0; i < 5; i++) favicons.load('site$i.example'),
      ];
      await Future<void>.delayed(Duration.zero);
      expect(maxActive, 2);
      expect(fetcher.requests, hasLength(2));

      while (gates.isNotEmpty) {
        final next = gates.removeAt(0);
        next.complete(_png);
        await Future<void>.delayed(Duration.zero);
      }
      await Future.wait(futures);
      expect(fetcher.requests, hasLength(5));
      expect(maxActive, 2);
    });

    test(
      'caches invalid payloads and errors until failureTtl expires',
      () async {
        var now = DateTime.utc(2026, 12, 28, 12);
        var attempt = 0;
        final fetcher = _FakeFetcher(
          handler: (_, _) async {
            attempt++;
            if (attempt == 1) {
              return Uint8List.fromList(utf8.encode('<html>no</html>'));
            }
            return _png;
          },
        );
        final favicons = LinkFavicons(
          fetcher: fetcher,
          failureTtl: const Duration(minutes: 30),
          clock: () => now,
        );

        expect(await favicons.load('bad.example'), isNull);
        expect(favicons.isFailed('bad.example'), isTrue);
        expect(await favicons.load('bad.example'), isNull);
        expect(fetcher.requests, hasLength(1));

        now = now.add(const Duration(minutes: 31));
        expect(favicons.isFailed('bad.example'), isFalse);
        expect(await favicons.load('bad.example'), equals(_png));
        expect(fetcher.requests, hasLength(2));
      },
    );

    test('evicts oldest cache and failure entries beyond caps', () async {
      final fetcher = _FakeFetcher(
        handler: (uri, _) async {
          if (uri.queryParameters['url']!.contains('fail')) {
            throw StateError('404');
          }
          return _png;
        },
      );
      final favicons = LinkFavicons(
        fetcher: fetcher,
        maxEntries: 2,
        maxFailed: 2,
      );
      await favicons.load('a.example');
      await favicons.load('b.example');
      expect(favicons.cached('a.example'), equals(_png));
      await favicons.load('c.example');
      expect(favicons.cached('b.example'), isNull);
      expect(favicons.cached('a.example'), equals(_png));
      expect(favicons.cached('c.example'), equals(_png));

      await favicons.load('fail1.example');
      await favicons.load('fail2.example');
      await favicons.load('fail3.example');
      expect(favicons.isFailed('fail1.example'), isFalse);
      expect(favicons.isFailed('fail2.example'), isTrue);
      expect(favicons.isFailed('fail3.example'), isTrue);
    });

    test('dispose cancels active reads and stops queued work', () async {
      var cancelled = 0;
      final gate = Completer<Uint8List>();
      final fetcher = _FakeFetcher(
        handler: (_, _) => gate.future,
        onCancel: () => cancelled++,
      );
      final favicons = LinkFavicons(fetcher: fetcher, maxConcurrent: 1);

      final first = favicons.load('first.example');
      final second = favicons.load('second.example');
      await Future<void>.delayed(Duration.zero);
      expect(fetcher.requests, hasLength(1));

      favicons.dispose();
      expect(cancelled, 1);
      expect(await first, isNull);
      expect(await second, isNull);
      expect(await favicons.load('third.example'), isNull);
      gate.complete(_png);
      await Future<void>.delayed(Duration.zero);
      expect(fetcher.requests, hasLength(1));
      expect(favicons.cached('first.example'), isNull);
    });
  });

  group('MarkdownContent link favicons', () {
    testWidgets(
      'waits 400 ms before fetching and cancels when disposed early',
      (tester) async {
        final fetcher = _FakeFetcher();
        final favicons = LinkFavicons(fetcher: fetcher);

        await tester.pumpWidget(
          _wrap(
            MarkdownContent(
              source: 'Read [GitHub](https://github.com/verseles/codewalk).',
              onLink: (_, _, _) {},
            ),
            favicons: favicons,
          ),
        );
        await tester.pump(const Duration(milliseconds: 300));
        expect(fetcher.requests, isEmpty);

        await tester.pumpWidget(
          _wrap(const SizedBox.shrink(), favicons: favicons),
        );
        await tester.pump(const Duration(milliseconds: 500));
        expect(fetcher.requests, isEmpty);
      },
    );

    testWidgets('renders icon after 400 ms and preserves link tap', (
      tester,
    ) async {
      final fetcher = _FakeFetcher();
      final favicons = LinkFavicons(fetcher: fetcher);
      String? tappedText;
      String? tappedHref;

      await tester.pumpWidget(
        _wrap(
          MarkdownContent(
            source: 'See [GitHub](https://github.com/verseles/codewalk).',
            allowBasicHtml: true,
            onLink: (text, href, _) {
              tappedText = text;
              tappedHref = href;
            },
          ),
          favicons: favicons,
        ),
      );
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pump();
      expect(fetcher.requests, hasLength(1));
      expect(
        find.byKey(const ValueKey('link-favicon-github.com')),
        findsOneWidget,
      );

      await tester.tap(find.textContaining('GitHub'));
      expect(tappedHref, 'https://github.com/verseles/codewalk');
      expect(tappedText, 'GitHub');

      // Tapping the favicon itself must pass the link label, not the host.
      tappedText = null;
      tappedHref = null;
      await tester.tap(find.byKey(const ValueKey('link-favicon-github.com')));
      expect(tappedHref, 'https://github.com/verseles/codewalk');
      expect(tappedText, 'GitHub');

      // Toggling showLinkFavicons off and back on removes and restores the icon.
      await tester.pumpWidget(
        _wrap(
          MarkdownContent(
            source: 'See [GitHub](https://github.com/verseles/codewalk).',
            allowBasicHtml: true,
            onLink: (_, _, _) {},
          ),
          favicons: favicons,
          showLinkFavicons: false,
        ),
      );
      await tester.pump();
      expect(
        find.byKey(const ValueKey('link-favicon-github.com')),
        findsNothing,
      );

      await tester.pumpWidget(
        _wrap(
          MarkdownContent(
            source: 'See [GitHub](https://github.com/verseles/codewalk).',
            allowBasicHtml: true,
            onLink: (_, _, _) {},
          ),
          favicons: favicons,
        ),
      );
      await tester.pump();
      expect(
        find.byKey(const ValueKey('link-favicon-github.com')),
        findsOneWidget,
      );
    });

    testWidgets(
      'skips image-only, break-only, disabled toggle, and project files',
      (tester) async {
        final fetcher = _FakeFetcher();
        final favicons = LinkFavicons(fetcher: fetcher);

        // Image-only and break-only links
        await tester.pumpWidget(
          _wrap(
            MarkdownContent(
              source:
                  '[![alt](https://img.example/a.png)](https://github.com) [<br>](https://github.com)',
              allowBasicHtml: true,
              onLink: (_, _, _) {},
            ),
            favicons: favicons,
          ),
        );
        await tester.pump(const Duration(milliseconds: 500));
        expect(fetcher.requests, isEmpty);

        // Toggle off
        await tester.pumpWidget(
          _wrap(
            MarkdownContent(
              source: '[GitHub](https://github.com)',
              onLink: (_, _, _) {},
            ),
            favicons: favicons,
            showLinkFavicons: false,
          ),
        );
        await tester.pump(const Duration(milliseconds: 500));
        expect(fetcher.requests, isEmpty);

        // Formatted project file explicitly disabled
        await tester.pumpWidget(
          _wrap(
            MarkdownContent(
              source: '[GitHub](https://github.com)',
              enableLinkFavicons: false,
              onLink: (_, _, _) {},
            ),
            favicons: favicons,
          ),
        );
        await tester.pump(const Duration(milliseconds: 500));
        expect(fetcher.requests, isEmpty);
      },
    );
  });
}
