import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../shared/storage/old_data.dart';

/// Null where no build ever kept its data elsewhere.
OldDataPort? createOldDataPort() =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.macOS
    ? const MacosContainerData()
    : null;

/// `ContainerMigration.swift` does the work.
final class MacosContainerData implements OldDataPort {
  const MacosContainerData();

  static const _channel = MethodChannel(
    'com.verseles.codewalk/v2-container-migration',
  );

  @override
  Future<OldDataOutcome> bring() async {
    try {
      return switch (await _channel.invokeMethod<String>('migrate')) {
        'done' || 'nothing' => OldDataOutcome.settled,
        'skipped' => OldDataOutcome.waiting,
        _ => OldDataOutcome.failed,
      };
    } on Exception {
      return OldDataOutcome.failed;
    }
  }

  @override
  Future<void> startWithout() => _channel.invokeMethod('skip');

  @override
  Future<void> bringAtNextStart() => _channel.invokeMethod('retry');
}
