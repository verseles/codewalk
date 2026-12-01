import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:codewalk/platform/media/external_image_fetcher_io.dart';
import 'package:codewalk/shared/rendering/markdown_image_loader.dart';
import 'package:codewalk/shared/rendering/markdown_image_source.dart';
import 'package:codewalk/shared/sessions/session_project_files.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter_test/flutter_test.dart';

/// Valid 1x1 transparent PNG.
final _png1x1 = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
);

/// Minimal valid 1x1 GIF89a.
final _gif1x1 = Uint8List.fromList([
  0x47,
  0x49,
  0x46,
  0x38,
  0x39,
  0x61,
  0x01,
  0x00,
  0x01,
  0x00,
  0x80,
  0x00,
  0x00,
  0x00,
  0x00,
  0x00,
  0xFF,
  0xFF,
  0xFF,
  0x2C,
  0x00,
  0x00,
  0x00,
  0x00,
  0x01,
  0x00,
  0x01,
  0x00,
  0x00,
  0x02,
  0x02,
  0x44,
  0x01,
  0x00,
  0x3B,
]);

/// Minimal valid JPEG header with 2x3 SOF0 marker.
final _jpeg2x3 = Uint8List.fromList([
  0xFF,
  0xD8,
  0xFF,
  0xC0,
  0x00,
  0x11,
  0x08,
  0x00,
  0x03,
  0x00,
  0x02,
  0x03,
  0x01,
  0x11,
  0x00,
  0x02,
  0x11,
  0x01,
  0x03,
  0x11,
  0x01,
  0xFF,
  0xD9,
]);

/// Minimal WebP VP8X header reporting 4x5 dimensions.
final _webp4x5 = Uint8List.fromList([
  0x52, 0x49, 0x46, 0x46, 0x1A, 0x00, 0x00, 0x00,
  0x57, 0x45, 0x42, 0x50, 0x56, 0x50, 0x38, 0x58,
  0x0A, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
  0x03, 0x00, 0x00, // width - 1 = 3 -> 4
  0x04, 0x00, 0x00, // height - 1 = 4 -> 5
]);

/// PNG header claiming 6000x5000 (30 MP, above the 25 MP limit).
Uint8List _oversizedDimensionPng() {
  final bytes = Uint8List.fromList(_png1x1);
  final view = ByteData.sublistView(bytes);
  view.setUint32(16, 6000, Endian.big);
  view.setUint32(20, 5000, Endian.big);
  return bytes;
}

class _FakeProjectFiles implements ProjectFiles {
  _FakeProjectFiles(this.root, this._onRead);

  @override
  final String root;

  @override
  bool get canFind => false;

  final ProjectFileRead<ProjectFileBytes> Function(String path, int maxBytes)
  _onRead;

  @override
  ProjectFileRead<List<FileEntry>> list({String? path}) =>
      throw UnimplementedError();

  @override
  ProjectFileRead<List<FileEntry>> find(String query) =>
      throw UnimplementedError();

  @override
  ProjectFileRead<ProjectFileBytes> read(
    String path, {
    required int maxBytes,
  }) => _onRead(path, maxBytes);
}

class _ManualFileRead implements ProjectFileRead<ProjectFileBytes> {
  final completer = Completer<ProjectFileBytes>();
  bool cancelled = false;

  @override
  Future<ProjectFileBytes> get result => completer.future;

  @override
  void cancel() {
    cancelled = true;
    if (!completer.isCompleted) {
      completer.completeError(
        const ProjectFileException(ProjectFileFailure.cancelled),
      );
    }
  }
}

class _FakeExternalFetcher implements ExternalImageFetcher {
  _FakeExternalFetcher(this._onFetch);
  final MarkdownImageRead<Uint8List> Function(Uri uri, int maxBytes) _onFetch;

  @override
  MarkdownImageRead<Uint8List> fetch(Uri uri, {required int maxBytes}) =>
      _onFetch(uri, maxBytes);
}

class _ManualBytesRead implements MarkdownImageRead<Uint8List> {
  final completer = Completer<Uint8List>();
  bool cancelled = false;

  @override
  Future<Uint8List> get result => completer.future;

  @override
  void cancel() {
    cancelled = true;
    if (!completer.isCompleted) {
      completer.completeError(
        const MarkdownImageException(MarkdownImageFailure.cancelled),
      );
    }
  }
}

void main() {
  group('validateMarkdownImageBytes', () {
    test('accepts PNG, GIF, JPEG, and WebP by magic bytes', () {
      final png = validateMarkdownImageBytes(_png1x1);
      expect(png.mimeType, 'image/png');
      expect((png.width, png.height), (1, 1));

      final gif = validateMarkdownImageBytes(_gif1x1);
      expect(gif.mimeType, 'image/gif');
      expect((gif.width, gif.height), (1, 1));

      final jpeg = validateMarkdownImageBytes(_jpeg2x3);
      expect(jpeg.mimeType, 'image/jpeg');
      expect((jpeg.width, jpeg.height), (2, 3));

      final webp = validateMarkdownImageBytes(_webp4x5);
      expect(webp.mimeType, 'image/webp');
      expect((webp.width, webp.height), (4, 5));
    });

    test('rejects SVG, HTML, PDF, empty, truncated, >8 MiB, and >25 MP', () {
      expect(
        () => validateMarkdownImageBytes(Uint8List(0)),
        throwsA(
          isA<MarkdownImageException>().having(
            (e) => e.failure,
            'failure',
            MarkdownImageFailure.invalidImage,
          ),
        ),
      );
      expect(
        () => validateMarkdownImageBytes(
          Uint8List.fromList(
            utf8.encode('<svg xmlns="http://www.w3.org/2000/svg"></svg>'),
          ),
        ),
        throwsA(
          isA<MarkdownImageException>().having(
            (e) => e.failure,
            'failure',
            MarkdownImageFailure.invalidImage,
          ),
        ),
      );
      expect(
        () => validateMarkdownImageBytes(
          Uint8List.fromList(utf8.encode('%PDF-1.7\n')),
        ),
        throwsA(
          isA<MarkdownImageException>().having(
            (e) => e.failure,
            'failure',
            MarkdownImageFailure.invalidImage,
          ),
        ),
      );
      expect(
        () => validateMarkdownImageBytes(_png1x1.sublist(0, 12)),
        throwsA(
          isA<MarkdownImageException>().having(
            (e) => e.failure,
            'failure',
            MarkdownImageFailure.invalidImage,
          ),
        ),
      );
      expect(
        () => validateMarkdownImageBytes(_png1x1, maxBytes: 10),
        throwsA(
          isA<MarkdownImageException>().having(
            (e) => e.failure,
            'failure',
            MarkdownImageFailure.tooLarge,
          ),
        ),
      );
      expect(
        () => validateMarkdownImageBytes(_oversizedDimensionPng()),
        throwsA(
          isA<MarkdownImageException>().having(
            (e) => e.failure,
            'failure',
            MarkdownImageFailure.tooManyPixels,
          ),
        ),
      );
    });
  });

  group('MarkdownImageCache', () {
    test(
      'deduplicates concurrent reads and isolates by ProjectFiles binding',
      () async {
        final cache = MarkdownImageCache();
        addTearDown(cache.dispose);
        var callsA = 0;
        final readsA = <_ManualFileRead>[];
        final filesA = _FakeProjectFiles('/repo', (path, maxBytes) {
          expect(maxBytes, maxMarkdownImageBytes);
          callsA++;
          final read = _ManualFileRead();
          readsA.add(read);
          return read;
        });
        var callsB = 0;
        final filesB = _FakeProjectFiles('/repo', (path, maxBytes) {
          callsB++;
          final read = _ManualFileRead();
          read.completer.complete(ProjectFileBytes(bytes: _gif1x1));
          return read;
        });

        final r1 = cache.loadLocal(filesA, 'a.png');
        final r2 = cache.loadLocal(filesA, 'a.png');
        expect(callsA, 1);

        // Cancelling one waiter keeps the shared read alive for the second.
        r1.cancel();
        await expectLater(
          r1.result,
          throwsA(
            isA<MarkdownImageException>().having(
              (e) => e.failure,
              'failure',
              MarkdownImageFailure.cancelled,
            ),
          ),
        );
        expect(readsA.single.cancelled, isFalse);

        readsA.single.completer.complete(ProjectFileBytes(bytes: _png1x1));
        final dataA = await r2.result;
        expect(dataA.mimeType, 'image/png');
        expect(cache.peekLocal(filesA, 'a.png')?.mimeType, 'image/png');

        // Different binding with the same root does NOT hit filesA's cache.
        expect(cache.peekLocal(filesB, 'a.png'), isNull);
        final dataB = await cache.loadLocal(filesB, 'a.png').result;
        expect(callsB, 1);
        expect(dataB.mimeType, 'image/gif');
      },
    );

    test('cancels underlying fetch only when all waiters cancel', () async {
      final cache = MarkdownImageCache();
      addTearDown(cache.dispose);
      final manual = _ManualBytesRead();
      final fetcher = _FakeExternalFetcher((_, _) => manual);
      final uri = Uri.parse('https://example.test/pic.png');

      final r1 = cache.loadExternal(fetcher, uri);
      final r2 = cache.loadExternal(fetcher, uri);
      r1.cancel();
      expect(manual.cancelled, isFalse);
      r2.cancel();
      expect(manual.cancelled, isTrue);

      await expectLater(r1.result, throwsA(isA<MarkdownImageException>()));
      await expectLater(r2.result, throwsA(isA<MarkdownImageException>()));
    });

    test(
      'evicts LRU entries by entry count and byte cap, and supports retry',
      () async {
        final cache = MarkdownImageCache(
          maxEntries: 2,
          maxTotalBytes: _png1x1.length * 2,
        );
        addTearDown(cache.dispose);
        var count = 0;
        final fetcher = _FakeExternalFetcher((uri, _) {
          count++;
          final read = _ManualBytesRead();
          read.completer.complete(_png1x1);
          return read;
        });
        final u1 = Uri.parse('https://example.test/1.png');
        final u2 = Uri.parse('https://example.test/2.png');
        final u3 = Uri.parse('https://example.test/3.png');

        await cache.loadExternal(fetcher, u1).result;
        await cache.loadExternal(fetcher, u2).result;
        // Touch u1 so u2 becomes the oldest.
        expect(cache.peekExternal(u1), isNotNull);
        await cache.loadExternal(fetcher, u3).result;
        expect(cache.peekExternal(u1), isNotNull);
        expect(cache.peekExternal(u2), isNull);
        expect(cache.peekExternal(u3), isNotNull);
        expect(cache.length, 2);

        final before = count;
        await cache.loadExternal(fetcher, u1, forceReload: true).result;
        expect(count, before + 1);
      },
    );

    test(
      'bounds concurrent unique loads with FIFO queue, dedupe, and cancel',
      () async {
        final cache = MarkdownImageCache(maxConcurrentLoads: 2);
        addTearDown(cache.dispose);
        final started = <String>[];
        final manuals = <String, _ManualBytesRead>{};
        final fetcher = _FakeExternalFetcher((uri, _) {
          started.add(uri.path);
          final read = _ManualBytesRead();
          manuals[uri.path] = read;
          return read;
        });

        Uri u(int n) => Uri.parse('https://example.test/$n.png');
        final r1 = cache.loadExternal(fetcher, u(1));
        final r2 = cache.loadExternal(fetcher, u(2));
        final r3a = cache.loadExternal(fetcher, u(3));
        final r3b = cache.loadExternal(fetcher, u(3));
        final r4 = cache.loadExternal(fetcher, u(4));
        final r5 = cache.loadExternal(fetcher, u(5));

        expect(started, ['/1.png', '/2.png']);
        expect(cache.activeLoadCount, 2);
        expect(cache.queuedLoadCount, 3);

        // Cancelling a queued entry drops it without starting a fetch.
        r4.cancel();
        await expectLater(r4.result, throwsA(isA<MarkdownImageException>()));
        expect(cache.queuedLoadCount, 2);

        // Cancelling an active entry immediately starts the next queued entry.
        r1.cancel();
        await expectLater(r1.result, throwsA(isA<MarkdownImageException>()));
        expect(manuals['/1.png']!.cancelled, isTrue);
        expect(started, ['/1.png', '/2.png', '/3.png']);
        expect(cache.activeLoadCount, 2);
        expect(cache.queuedLoadCount, 1);

        // Completing /2.png starts /5.png; /3.png resolves both deduped waiters.
        manuals['/2.png']!.completer.complete(_png1x1);
        await r2.result;
        expect(started, ['/1.png', '/2.png', '/3.png', '/5.png']);
        expect(cache.queuedLoadCount, 0);

        manuals['/3.png']!.completer.complete(_png1x1);
        manuals['/5.png']!.completer.complete(_png1x1);
        expect((await r3a.result).mimeType, 'image/png');
        expect((await r3b.result).mimeType, 'image/png');
        expect((await r5.result).mimeType, 'image/png');
        expect(cache.activeLoadCount, 0);
        expect(started, isNot(contains('/4.png')));
      },
    );

    test('maps ProjectFileFailure variants faithfully', () async {
      final cache = MarkdownImageCache();
      addTearDown(cache.dispose);
      final cases = <ProjectFileFailure, MarkdownImageFailure>{
        ProjectFileFailure.invalid: MarkdownImageFailure.unsupported,
        ProjectFileFailure.notFound: MarkdownImageFailure.notFound,
        ProjectFileFailure.tooLarge: MarkdownImageFailure.tooLarge,
        ProjectFileFailure.unauthorized: MarkdownImageFailure.unauthorized,
        ProjectFileFailure.rateLimited: MarkdownImageFailure.rateLimited,
        ProjectFileFailure.timeout: MarkdownImageFailure.timeout,
        ProjectFileFailure.stale: MarkdownImageFailure.stale,
        ProjectFileFailure.unavailable: MarkdownImageFailure.unavailable,
      };
      for (final entry in cases.entries) {
        final files = _FakeProjectFiles('/repo', (_, _) {
          final read = _ManualFileRead();
          read.completer.completeError(ProjectFileException(entry.key));
          return read;
        });
        await expectLater(
          cache.loadLocal(files, '${entry.key.name}.png').result,
          throwsA(
            isA<MarkdownImageException>().having(
              (e) => e.failure,
              'failure',
              entry.value,
            ),
          ),
        );
      }
    });
  });

  group('IoExternalImageFetcher', () {
    late HttpServer server;
    var redirectTargetHits = 0;
    var lastHeaders = <String, String>{};

    setUp(() async {
      redirectTargetHits = 0;
      lastHeaders = const {};
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        final headers = <String, String>{};
        request.headers.forEach((name, values) {
          headers[name.toLowerCase()] = values.join(', ');
        });
        lastHeaders = headers;

        switch (request.uri.path) {
          case '/ok.png':
            request.response.statusCode = HttpStatus.ok;
            request.response.headers.contentType = ContentType('image', 'png');
            request.response.add(_png1x1);
            await request.response.close();
          case '/redirect':
            request.response.statusCode = HttpStatus.found;
            request.response.headers.set(
              HttpHeaders.locationHeader,
              '/redirect-target.png',
            );
            await request.response.close();
          case '/redirect-target.png':
            redirectTargetHits++;
            request.response.statusCode = HttpStatus.ok;
            request.response.add(_png1x1);
            await request.response.close();
          case '/declared-large.png':
            request.response.statusCode = HttpStatus.ok;
            request.response.headers.contentLength = 1024;
            request.response.add(Uint8List(1024));
            await request.response.close();
          case '/stream-large.png':
            request.response.statusCode = HttpStatus.ok;
            request.response.headers.chunkedTransferEncoding = true;
            request.response.add(Uint8List(300));
            await request.response.flush();
            request.response.add(Uint8List(300));
            await request.response.close();
          case '/missing.png':
            request.response.statusCode = HttpStatus.notFound;
            await request.response.close();
          case '/forbidden.png':
            request.response.statusCode = HttpStatus.forbidden;
            await request.response.close();
          case '/limited.png':
            request.response.statusCode = HttpStatus.tooManyRequests;
            await request.response.close();
          case '/slow.png':
            await Future<void>.delayed(const Duration(seconds: 5));
            try {
              request.response.statusCode = HttpStatus.ok;
              await request.response.close();
            } on Object {
              // Client already closed/cancelled.
            }
          default:
            request.response.statusCode = HttpStatus.internalServerError;
            await request.response.close();
        }
      });
    });

    tearDown(() async {
      await server.close(force: true);
    });

    Uri url(String path) =>
        Uri.parse('http://${server.address.address}:${server.port}$path');

    test(
      'fetches bytes without credentials/cookies/referrer and refuses redirects',
      () async {
        const fetcher = IoExternalImageFetcher();
        final bytes = await fetcher
            .fetch(url('/ok.png#frag'), maxBytes: maxMarkdownImageBytes)
            .result;
        expect(bytes, _png1x1);
        expect(lastHeaders.containsKey('authorization'), isFalse);
        expect(lastHeaders.containsKey('cookie'), isFalse);
        expect(lastHeaders.containsKey('referer'), isFalse);
        expect(lastHeaders['accept'], contains('image/png'));

        await expectLater(
          fetcher
              .fetch(url('/redirect'), maxBytes: maxMarkdownImageBytes)
              .result,
          throwsA(
            isA<MarkdownImageException>().having(
              (e) => e.failure,
              'failure',
              MarkdownImageFailure.unavailable,
            ),
          ),
        );
        expect(redirectTargetHits, 0);
      },
    );

    test(
      'enforces declared and streamed byte limits and maps HTTP statuses',
      () async {
        const fetcher = IoExternalImageFetcher();
        await expectLater(
          fetcher.fetch(url('/declared-large.png'), maxBytes: 512).result,
          throwsA(
            isA<MarkdownImageException>().having(
              (e) => e.failure,
              'failure',
              MarkdownImageFailure.tooLarge,
            ),
          ),
        );
        await expectLater(
          fetcher.fetch(url('/stream-large.png'), maxBytes: 512).result,
          throwsA(
            isA<MarkdownImageException>().having(
              (e) => e.failure,
              'failure',
              MarkdownImageFailure.tooLarge,
            ),
          ),
        );
        await expectLater(
          fetcher.fetch(url('/missing.png'), maxBytes: 1024).result,
          throwsA(
            isA<MarkdownImageException>().having(
              (e) => e.failure,
              'failure',
              MarkdownImageFailure.notFound,
            ),
          ),
        );
        await expectLater(
          fetcher.fetch(url('/forbidden.png'), maxBytes: 1024).result,
          throwsA(
            isA<MarkdownImageException>().having(
              (e) => e.failure,
              'failure',
              MarkdownImageFailure.unauthorized,
            ),
          ),
        );
        await expectLater(
          fetcher.fetch(url('/limited.png'), maxBytes: 1024).result,
          throwsA(
            isA<MarkdownImageException>().having(
              (e) => e.failure,
              'failure',
              MarkdownImageFailure.rateLimited,
            ),
          ),
        );
      },
    );

    test(
      'supports cancellation, timeout, and rejects disallowed URIs',
      () async {
        const fetcher = IoExternalImageFetcher(
          deadline: Duration(milliseconds: 120),
        );
        await expectLater(
          fetcher.fetch(url('/slow.png'), maxBytes: 1024).result,
          throwsA(
            isA<MarkdownImageException>().having(
              (e) => e.failure,
              'failure',
              MarkdownImageFailure.timeout,
            ),
          ),
        );

        const longFetcher = IoExternalImageFetcher();
        final read = longFetcher.fetch(url('/slow.png'), maxBytes: 1024);
        read.cancel();
        await expectLater(
          read.result,
          throwsA(
            isA<MarkdownImageException>().having(
              (e) => e.failure,
              'failure',
              MarkdownImageFailure.cancelled,
            ),
          ),
        );

        await expectLater(
          longFetcher
              .fetch(
                Uri.parse('https://user:pw@example.test/a.png'),
                maxBytes: 1024,
              )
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
  });
}
