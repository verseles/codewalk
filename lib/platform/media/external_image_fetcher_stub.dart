import 'dart:typed_data';

import '../../shared/rendering/markdown_image_loader.dart';

/// Stub external image fetcher for unsupported runtimes.
ExternalImageFetcher createExternalImageFetcher() =>
    const _StubExternalImageFetcher();

final class _StubExternalImageFetcher implements ExternalImageFetcher {
  const _StubExternalImageFetcher();

  @override
  MarkdownImageRead<Uint8List> fetch(Uri uri, {required int maxBytes}) =>
      const _UnavailableRead();
}

final class _UnavailableRead implements MarkdownImageRead<Uint8List> {
  const _UnavailableRead();

  @override
  Future<Uint8List> get result => Future.error(
    const MarkdownImageException(MarkdownImageFailure.unavailable),
  );

  @override
  void cancel() {}
}
