import 'dart:async';

/// Browser tests live here because the golden comparator in
/// test/flutter_test_config.dart needs dart:io and dart:ffi, which a browser
/// lacks; the nearest config wins, so these run without it. They may import
/// only app code, never another package's test support.
Future<void> testExecutable(FutureOr<void> Function() testMain) async =>
    testMain();
