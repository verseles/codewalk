import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/rendering/canonical_message_body.dart';
import 'package:codewalk/shared/rendering/markdown_content.dart';
import 'package:codewalk/shared/rendering/markdown_image_loader.dart';
import 'package:codewalk/shared/rendering/markdown_image_scope.dart';
import 'package:codewalk/shared/sessions/session_project_files.dart';
import 'package:codewalk/shared/widgets/image_bytes_lightbox.dart';
import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

final _png1x1 = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
);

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

Widget _app({
  required Widget child,
  MarkdownImageCache? cache,
  ProjectFiles? projectFiles,
  ExternalImageFetcher? externalFetcher,
  MarkdownImageExternalOpener? onOpenExternal,
}) => MaterialApp(
  localizationsDelegates: V2Localizations.localizationsDelegates,
  supportedLocales: V2Localizations.supportedLocales,
  home: Scaffold(
    body: SingleChildScrollView(
      child: MarkdownImageScope(
        cache: cache,
        projectFiles: projectFiles,
        externalFetcher: externalFetcher,
        onOpenExternal: onOpenExternal,
        child: child,
      ),
    ),
  ),
);

void main() {
  testWidgets(
    'standalone local image auto-loads and opens fullscreen lightbox',
    (tester) async {
      final cache = MarkdownImageCache();
      addTearDown(cache.dispose);
      final requested = <String>[];
      final files = _FakeProjectFiles('/repo', (path, maxBytes) {
        requested.add(path);
        final read = _ManualFileRead();
        read.completer.complete(ProjectFileBytes(bytes: _png1x1));
        return read;
      });

      await tester.pumpWidget(
        _app(
          cache: cache,
          projectFiles: files,
          child: const CanonicalMessageBody(
            source: '![Architecture](docs/arch.png)',
            complete: true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(requested, ['docs/arch.png']);
      expect(
        find.byKey(const ValueKey('markdown-image-loaded-docs/arch.png')),
        findsOneWidget,
      );
      expect(find.byType(Image), findsOneWidget);

      await tester.tap(
        find.byKey(const ValueKey('markdown-image-loaded-docs/arch.png')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('markdown-image-lightbox')),
        findsOneWidget,
      );
      expect(find.byType(InteractiveViewer), findsOneWidget);
      expect(find.text('Architecture'), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('markdown-image-lightbox')),
        findsNothing,
      );
    },
  );

  testWidgets(
    'standalone external image auto-loads after completion, not while streaming',
    (tester) async {
      final cache = MarkdownImageCache();
      addTearDown(cache.dispose);
      final fetched = <Uri>[];
      final openedExternal = <Uri>[];
      final fetcher = _FakeExternalFetcher((uri, _) {
        fetched.add(uri);
        final read = _ManualBytesRead();
        read.completer.complete(_png1x1);
        return read;
      });

      const source = 'Summary:\n![Plot](https://example.test/plot.png)';
      await tester.pumpWidget(
        _app(
          cache: cache,
          externalFetcher: fetcher,
          onOpenExternal: (uri) async => openedExternal.add(uri),
          child: const CanonicalMessageBody(source: source, complete: false),
        ),
      );
      await tester.pump();
      expect(fetched, isEmpty);
      expect(
        find.byKey(
          const ValueKey(
            'markdown-image-pending-https://example.test/plot.png',
          ),
        ),
        findsOneWidget,
      );

      await tester.pumpWidget(
        _app(
          cache: cache,
          externalFetcher: fetcher,
          onOpenExternal: (uri) async => openedExternal.add(uri),
          child: const CanonicalMessageBody(source: source, complete: true),
        ),
      );
      await tester.pumpAndSettle();
      expect(fetched, [Uri.parse('https://example.test/plot.png')]);
      expect(
        find.byKey(
          const ValueKey('markdown-image-loaded-https://example.test/plot.png'),
        ),
        findsOneWidget,
      );

      // Tap opens fullscreen lightbox with external open button.
      await tester.tap(
        find.byKey(
          const ValueKey('markdown-image-loaded-https://example.test/plot.png'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Open in browser'));
      await tester.pump();
      expect(openedExternal, [Uri.parse('https://example.test/plot.png')]);
    },
  );

  testWidgets(
    'inline image makes zero requests until tapped, then loads in lightbox',
    (tester) async {
      final cache = MarkdownImageCache();
      addTearDown(cache.dispose);
      var fetchCalls = 0;
      final fetched = <Uri>[];
      final fetcher = _FakeExternalFetcher((uri, _) {
        fetchCalls++;
        fetched.add(uri);
        final read = _ManualBytesRead();
        if (fetchCalls == 1) {
          read.completer.completeError(
            const MarkdownImageException(MarkdownImageFailure.network),
          );
        } else {
          read.completer.complete(_png1x1);
        }
        return read;
      });

      await tester.pumpWidget(
        _app(
          cache: cache,
          externalFetcher: fetcher,
          child: const CanonicalMessageBody(
            source: 'Check ![Icon](https://example.test/icon.png) inline.',
            complete: true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(fetchCalls, 0);
      final chip = find.byKey(
        const ValueKey('markdown-image-inline-https://example.test/icon.png'),
      );
      expect(chip, findsOneWidget);
      expect(find.byType(Image), findsNothing);

      // Tap opens fullscreen lightbox, fails first, then succeeds on Retry.
      await tester.tap(chip);
      await tester.pumpAndSettle();
      expect(fetchCalls, 1);
      expect(
        find.byKey(const ValueKey('markdown-image-lightbox')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('markdown-image-lightbox-retry')),
        findsOneWidget,
      );

      await tester.tap(
        find.byKey(const ValueKey('markdown-image-lightbox-retry')),
      );
      await tester.pumpAndSettle();
      expect(fetchCalls, 2);
      expect(find.byType(InteractiveViewer), findsOneWidget);
      expect(find.byType(Image), findsOneWidget);
    },
  );

  testWidgets('standalone failure offers retry and open in browser', (
    tester,
  ) async {
    final cache = MarkdownImageCache();
    addTearDown(cache.dispose);
    var calls = 0;
    final opened = <Uri>[];
    final fetcher = _FakeExternalFetcher((uri, _) {
      calls++;
      final read = _ManualBytesRead();
      if (calls == 1) {
        read.completer.completeError(
          const MarkdownImageException(MarkdownImageFailure.network),
        );
      } else {
        read.completer.complete(_png1x1);
      }
      return read;
    });

    await tester.pumpWidget(
      _app(
        cache: cache,
        externalFetcher: fetcher,
        onOpenExternal: (uri) async => opened.add(uri),
        child: const CanonicalMessageBody(
          source: '![Chart](https://example.test/chart.png)',
          complete: true,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(calls, 1);
    expect(find.byKey(const ValueKey('markdown-image-retry')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('markdown-image-open-external')),
      findsOneWidget,
    );

    await tester.tap(
      find.byKey(const ValueKey('markdown-image-open-external')),
    );
    await tester.pump();
    expect(opened, [Uri.parse('https://example.test/chart.png')]);

    await tester.tap(find.byKey(const ValueKey('markdown-image-retry')));
    await tester.pumpAndSettle();
    expect(calls, 2);
    expect(
      find.byKey(
        const ValueKey('markdown-image-loaded-https://example.test/chart.png'),
      ),
      findsOneWidget,
    );
  });

  testWidgets(
    'unavailable schemes, escapes, SVG, >25 MP, and missing ProjectFiles stay safe',
    (tester) async {
      final cache = MarkdownImageCache();
      addTearDown(cache.dispose);
      var localReads = 0;
      final files = _FakeProjectFiles('/repo', (path, _) {
        localReads++;
        final read = _ManualFileRead();
        if (path == 'svg.svg') {
          read.completer.complete(
            ProjectFileBytes(bytes: Uint8List.fromList(utf8.encode('<svg/>'))),
          );
        } else if (path == 'huge.png') {
          read.completer.complete(
            ProjectFileBytes(bytes: _oversizedDimensionPng()),
          );
        } else {
          read.completer.completeError(
            const ProjectFileException(ProjectFileFailure.tooLarge),
          );
        }
        return read;
      });

      const source =
          // Text between them, so each stays alone instead of a gallery.
          '![data](data:image/png;base64,abc)\n\na\n\n'
          '![escape](../secret.png)\n\nb\n\n'
          '![svg](svg.svg)\n\nc\n\n'
          '![huge](huge.png)\n\nd\n\n'
          '![big](big.png)';

      await tester.pumpWidget(
        _app(
          cache: cache,
          projectFiles: files,
          child: const CanonicalMessageBody(source: source, complete: true),
        ),
      );
      await tester.pumpAndSettle();

      // data: and ../secret.png never call ProjectFiles.read.
      expect(localReads, 3);
      expect(find.byType(Image), findsNothing);
      expect(
        find.byKey(
          const ValueKey(
            'markdown-image-unavailable-data:image/png;base64,abc',
          ),
        ),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('markdown-image-unavailable-../secret.png')),
        findsOneWidget,
      );
      expect(find.text('Image exceeds the 8 MB limit'), findsOneWidget);
      expect(find.text('Preview unavailable on this device'), findsOneWidget);
      // Non-retryable failures hide Retry.
      expect(find.byKey(const ValueKey('markdown-image-retry')), findsNothing);

      // Harness without ProjectFiles renders local image honestly unavailable.
      await tester.pumpWidget(
        _app(
          cache: cache,
          child: const CanonicalMessageBody(
            source: '![local](docs/a.png)',
            complete: true,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('markdown-image-unavailable-docs/a.png')),
        findsOneWidget,
      );
      expect(find.text('Preview unavailable on this device'), findsOneWidget);
    },
  );

  testWidgets(
    'binding switch cancels in-flight load and reads from new binding',
    (tester) async {
      final cache = MarkdownImageCache();
      addTearDown(cache.dispose);
      final pendingA = _ManualFileRead();
      final filesA = _FakeProjectFiles('/repo-a', (_, _) => pendingA);
      var callsB = 0;
      final filesB = _FakeProjectFiles('/repo-b', (_, _) {
        callsB++;
        final read = _ManualFileRead();
        read.completer.complete(ProjectFileBytes(bytes: _png1x1));
        return read;
      });

      await tester.pumpWidget(
        _app(
          cache: cache,
          projectFiles: filesA,
          child: const CanonicalMessageBody(
            source: '![Pic](img.png)',
            complete: true,
          ),
        ),
      );
      await tester.pump();
      expect(pendingA.cancelled, isFalse);

      await tester.pumpWidget(
        _app(
          cache: cache,
          projectFiles: filesB,
          child: const CanonicalMessageBody(
            source: '![Pic](img.png)',
            complete: true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(pendingA.cancelled, isTrue);
      expect(callsB, 1);
      expect(
        find.byKey(const ValueKey('markdown-image-loaded-img.png')),
        findsOneWidget,
      );
    },
  );

  testWidgets('basic MarkdownContent keeps images as literal text', (
    tester,
  ) async {
    final cache = MarkdownImageCache();
    addTearDown(cache.dispose);
    var fetched = 0;
    final fetcher = _FakeExternalFetcher((_, _) {
      fetched++;
      return _ManualBytesRead();
    });
    await tester.pumpWidget(
      _app(
        cache: cache,
        externalFetcher: fetcher,
        child: const MarkdownContent(
          source: '![alt](https://example.test/a.png)',
        ),
      ),
    );
    await tester.pump();
    expect(fetched, 0);
    expect(find.text('![alt](https://example.test/a.png)'), findsOneWidget);
  });

  testWidgets('ImageBytesLightbox bounds decode dimensions safely', (
    tester,
  ) async {
    expect(lightboxDecodeBounds(null), (cacheWidth: 2048, cacheHeight: null));
    expect(lightboxDecodeBounds((width: 4000, height: 1000)), (
      cacheWidth: 2048,
      cacheHeight: null,
    ));
    expect(lightboxDecodeBounds((width: 1000, height: 4000)), (
      cacheWidth: null,
      cacheHeight: 2048,
    ));
    expect(lightboxDecodeBounds((width: 800, height: 600)), (
      cacheWidth: null,
      cacheHeight: null,
    ));
    expect(imageDecodeBounds((width: 400, height: 2000), maxDimension: 840), (
      cacheWidth: null,
      cacheHeight: 840,
    ));
  });

  testWidgets('tall standalone preview caps decode height to long-edge bound', (
    tester,
  ) async {
    final tallPng = Uint8List.fromList(_png1x1);
    final view = ByteData.sublistView(tallPng);
    view.setUint32(16, 400, Endian.big);
    view.setUint32(20, 2000, Endian.big);

    final cache = MarkdownImageCache();
    addTearDown(cache.dispose);
    final files = _FakeProjectFiles('/repo', (_, _) {
      final read = _ManualFileRead();
      read.completer.complete(ProjectFileBytes(bytes: tallPng));
      return read;
    });

    await tester.pumpWidget(
      _app(
        cache: cache,
        projectFiles: files,
        child: const CanonicalMessageBody(
          source: '![Tall](tall.png)',
          complete: true,
        ),
      ),
    );
    await tester.pumpAndSettle();

    final image = tester.widget<Image>(find.byType(Image));
    final provider = image.image as ResizeImage;
    expect(provider.width, isNull);
    expect(provider.height, 840);
  });

  testWidgets(
    'MarkdownImageScope ignores fresh onOpenExternal closure identity',
    (tester) async {
      final cache = MarkdownImageCache();
      addTearDown(cache.dispose);
      final opened = <String>[];
      final fetcher = _FakeExternalFetcher((_, _) {
        final read = _ManualBytesRead();
        read.completer.completeError(
          const MarkdownImageException(MarkdownImageFailure.network),
        );
        return read;
      });

      final scope1 = MarkdownImageScope(
        cache: cache,
        externalFetcher: fetcher,
        onOpenExternal: (uri) async => opened.add('v1:$uri'),
        child: const SizedBox.shrink(),
      );
      final scope2 = MarkdownImageScope(
        cache: cache,
        externalFetcher: fetcher,
        onOpenExternal: (uri) async => opened.add('v2:$uri'),
        child: const SizedBox.shrink(),
      );
      expect(scope2.updateShouldNotify(scope1), isFalse);

      // Even without notification, tapping uses the latest callback.
      await tester.pumpWidget(
        _app(
          cache: cache,
          externalFetcher: fetcher,
          onOpenExternal: (uri) async => opened.add('v1:$uri'),
          child: const CanonicalMessageBody(
            source: '![Fail](https://example.test/fail.png)',
            complete: true,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.pumpWidget(
        _app(
          cache: cache,
          externalFetcher: fetcher,
          onOpenExternal: (uri) async => opened.add('v2:$uri'),
          child: const CanonicalMessageBody(
            source: '![Fail](https://example.test/fail.png)',
            complete: true,
          ),
        ),
      );
      await tester.pump();
      await tester.tap(
        find.byKey(const ValueKey('markdown-image-open-external')),
      );
      await tester.pump();
      expect(opened, ['v2:https://example.test/fail.png']);
    },
  );

  testWidgets('images on consecutive lines become a gallery (#623)', (
    tester,
  ) async {
    final cache = MarkdownImageCache();
    addTearDown(cache.dispose);
    final requested = <String>[];
    final files = _FakeProjectFiles('/repo', (path, maxBytes) {
      requested.add(path);
      final read = _ManualFileRead();
      read.completer.complete(ProjectFileBytes(bytes: _png1x1));
      return read;
    });
    await tester.pumpWidget(
      _app(
        cache: cache,
        projectFiles: files,
        child: const CanonicalMessageBody(
          source:
              'Screens:\n![One](a.png)\n\n![Two](b.png)\n![Three](c.png)\n\nDone.',
          complete: true,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('markdown-image-gallery')),
      findsOneWidget,
    );
    expect(find.text('Done.', findRichText: true), findsOneWidget);
    // The first is the main image; every thumbnail loads, decoded small.
    expect(
      find.byKey(const ValueKey('markdown-gallery-main-a.png')),
      findsOneWidget,
    );
    expect(requested.toSet(), {'a.png', 'b.png', 'c.png'});
    expect(
      find.byKey(const ValueKey('markdown-image-thumbnail-selected-a.png')),
      findsOneWidget,
    );
    // A tap on a thumbnail makes it the main image at once.
    await tester.tap(
      find.byKey(const ValueKey('markdown-image-thumbnail-c.png')),
    );
    await tester.pump();
    expect(
      find.byKey(const ValueKey('markdown-gallery-main-c.png')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('markdown-image-thumbnail-selected-c.png')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('markdown-image-lightbox')), findsNothing);
    // A double tap on a thumbnail opens it full screen.
    await tester.pump(const Duration(milliseconds: 400));
    final two = find.byKey(const ValueKey('markdown-image-thumbnail-b.png'));
    await tester.tap(two);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(two);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('markdown-image-lightbox')),
      findsOneWidget,
    );
    final title = find.descendant(
      of: find.byType(AppBar),
      matching: find.byType(Text),
    );
    Iterable<String?> titles() =>
        tester.widgetList<Text>(title).map((text) => text.data);
    expect(titles().first, 'Two');
    expect(titles().last, startsWith('2/3 · '));
    // A swipe goes to the next image and stops at the last one (#637).
    await tester.fling(find.byType(PageView), const Offset(-400, 0), 1500);
    await tester.pumpAndSettle();
    expect(titles().first, 'Three');
    await tester.fling(find.byType(PageView), const Offset(-400, 0), 1500);
    await tester.pumpAndSettle();
    expect(titles().last, startsWith('3/3 · '));
    // Also one so fast that its first move is already a long one (#784).
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(titles().first, 'Two');
    final flick = await tester.startGesture(
      tester.getCenter(find.byType(PageView)) + const Offset(150, 150),
    );
    for (var moves = 1; moves <= 4; moves++) {
      await flick.moveBy(
        const Offset(-90, 0),
        timeStamp: Duration(milliseconds: 16 * moves),
      );
      await tester.pump(const Duration(milliseconds: 16));
    }
    await flick.up(timeStamp: const Duration(milliseconds: 80));
    await tester.pumpAndSettle();
    expect(titles().first, 'Three');
    // So do the arrow keys, and the side buttons of a wide window.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(titles().first, 'Two');
    await tester.tap(find.byTooltip('Previous page'));
    await tester.pumpAndSettle();
    expect(titles().first, 'One');
    expect(find.byTooltip('Previous page'), findsNothing);
    // A zoomed image takes the drag for itself.
    final view = tester.widget<InteractiveViewer>(
      find.byType(InteractiveViewer),
    );
    view.transformationController!.value = Matrix4.diagonal3Values(3, 3, 1);
    await tester.pumpAndSettle();
    await tester.fling(find.byType(PageView), const Offset(-400, 0), 1500);
    await tester.pumpAndSettle();
    expect(titles().first, 'One');
    // A resize across the side buttons' width keeps the image and its zoom.
    tester.view.physicalSize =
        const Size(400, 800) * tester.view.devicePixelRatio;
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpAndSettle();
    expect(find.byTooltip('Next page'), findsNothing);
    expect(
      tester
          .widget<InteractiveViewer>(find.byType(InteractiveViewer))
          .transformationController!
          .value
          .getMaxScaleOnAxis(),
      3,
    );
    view.transformationController!.value = Matrix4.identity();
    await tester.pumpAndSettle();
    // The image left open is the main one on return.
    await tester.tap(find.byType(CloseButton));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('markdown-gallery-main-a.png')),
      findsOneWidget,
    );
  });

  testWidgets('one image alone stays a single image', (tester) async {
    final cache = MarkdownImageCache();
    addTearDown(cache.dispose);
    final files = _FakeProjectFiles('/repo', (path, maxBytes) {
      final read = _ManualFileRead();
      read.completer.complete(ProjectFileBytes(bytes: _png1x1));
      return read;
    });
    await tester.pumpWidget(
      _app(
        cache: cache,
        projectFiles: files,
        child: const CanonicalMessageBody(
          source: '![One](a.png)\n\nText between.\n\n![Two](b.png)',
          complete: true,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('markdown-image-gallery')), findsNothing);
    expect(
      find.byKey(const ValueKey('markdown-image-loaded-a.png')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('markdown-image-loaded-b.png')),
      findsOneWidget,
    );
  });
}
