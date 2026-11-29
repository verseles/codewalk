/// The one place that picks the endpoint transport for this platform: Dart
/// IO natively, Fetch in a browser. Callers stay platform-neutral.
library;

export 'endpoint_transport_web.dart'
    if (dart.library.io) 'endpoint_transport_io.dart';
