import 'package:codewalk_core/codewalk_core.dart';

import '../../shared/diagnostics/diagnostics_controller.dart';

abstract interface class SshRuntime {
  int get openChannels;
  void setForeground(bool foreground);
  Future<void> verifyAll();
  void retainProfiles({
    required List<EndpointProfile> profiles,
    required Map<String, EndpointCredential> credentials,
    required bool available,
    required bool complete,
  });
  void dispose();
}

SshRuntime createSshRuntime({required DiagnosticsController diagnostics}) =>
    const _NoSshRuntime();

final class _NoSshRuntime implements SshRuntime {
  const _NoSshRuntime();

  @override
  int get openChannels => 0;

  @override
  void setForeground(bool foreground) {}

  @override
  Future<void> verifyAll() => Future.value();

  @override
  void retainProfiles({
    required List<EndpointProfile> profiles,
    required Map<String, EndpointCredential> credentials,
    required bool available,
    required bool complete,
  }) {}

  @override
  void dispose() {}
}
