import '../../shared/rendering/markdown_image_loader.dart';
import 'external_image_fetcher_stub.dart'
    if (dart.library.io) 'external_image_fetcher_io.dart'
    if (dart.library.js_interop) 'external_image_fetcher_web.dart'
    as impl;

/// Creates the platform's uncredentialed external image fetcher (#561).
ExternalImageFetcher createExternalImageFetcher() =>
    impl.createExternalImageFetcher();
