import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_ssh/codewalk_ssh.dart';

import '../../shared/diagnostics/diagnostics_controller.dart';
import 'ssh_diagnostics_bridge.dart';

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

SshRuntime createSshRuntime({
  required DiagnosticsController diagnostics,
  SshConnectionPool? pool,
}) => _IoSshRuntime(
  pool: pool ?? SshConnectionPool.shared,
  diagnostics: diagnostics,
);

final class _IoSshRuntime implements SshRuntime {
  _IoSshRuntime({
    required this.pool,
    required DiagnosticsController diagnostics,
  }) : _bridge = SshDiagnosticsBridge(diagnostics: diagnostics, pool: pool);

  final SshConnectionPool pool;
  final SshDiagnosticsBridge _bridge;

  @override
  int get openChannels => pool.openChannels;

  @override
  void setForeground(bool foreground) => pool.setForeground(foreground);

  @override
  Future<void> verifyAll() => pool.verifyAll();

  @override
  void retainProfiles({
    required List<EndpointProfile> profiles,
    required Map<String, EndpointCredential> credentials,
    required bool available,
    required bool complete,
  }) {
    // Only evict pooled transports when the full saved catalog loaded cleanly.
    if (!available || !complete) return;
    final keys = <SshPoolKey>{};
    for (final profile in profiles) {
      if (profile.endpoint.scheme != 'ssh') continue;
      final credential = credentials[profile.id];
      if (credential == null) continue;
      try {
        final access = SshAccess.decode(credential.secret);
        final key = SshPoolKey.tryFromEndpoint(profile.endpoint, access);
        if (key != null) keys.add(key);
      } on FormatException {
        continue;
      }
    }
    pool.retain(keys);
  }

  @override
  void dispose() => _bridge.dispose();
}
