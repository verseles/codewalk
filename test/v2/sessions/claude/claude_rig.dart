import 'package:codewalk/platform/sessions/claude/claude_files.dart';
import 'package:codewalk/platform/sessions/claude/claude_live_directory.dart';
import 'package:codewalk/platform/sessions/claude/claude_servers.dart';
import 'package:codewalk/platform/sessions/claude/claude_workspace.dart';
import 'package:codewalk/platform/storage/payload_store.dart';
import 'package:codewalk/shared/sessions/permission_mode.dart';
import 'package:codewalk/shared/sessions/session_attachments.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter_test/flutter_test.dart';

import 'claude_sources_support.dart';
import 'claude_target.dart';

final claudeProfile = claudeTestProfile;
final claudeCredential = claudeTestCredential;

/// A server reached through [target], without real SSH.
ClaudeServers serversOf(ClaudeUnderTest target) => ClaudeServers(
  linger: Duration.zero,
  backoff: const [3600],
  connect: target.connect,
  runShell: target.shell,
);

ClaudeLiveDirectory directoryOf({
  required ClaudeUnderTest target,
  required ClaudeServers servers,
  required PermissionModePolicy mode,
  required PayloadStore payloads,
  AttachmentBlobRepository? blobs,
  ClaudeWorkspaceHooks workspace = const ClaudeWorkspaceHooks(),
  ClaudeFilesOpener? files,
  DateTime Function()? now,
}) => ClaudeLiveDirectory(
  servers: servers,
  files: files ?? (_) async => LocalTestFiles('/'),
  payloads: payloads,
  blobs: blobs,
  permissionModes: mode,
  workspace: workspace,
  now: now ?? target.now,
);

Future<void> until(bool Function() test, [String? what]) async {
  final deadline = DateTime.now().add(const Duration(seconds: 20));
  while (!test()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('Timed out waiting for ${what ?? 'condition'}');
    }
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

final class ClaudeMemoryStore implements PayloadStore {
  final values = <String, String>{};

  @override
  Future<String?> read(String key) async => values[key];
  @override
  Future<bool> contains(String key) async => values.containsKey(key);
  @override
  Future<void> remove(String key) async {
    values.remove(key);
  }

  @override
  Future<PayloadWriteResult> write(String key, String value) async {
    if (value.length > V2PayloadLimits.maxPayloadChars) {
      return PayloadWriteResult.refusedOversized;
    }
    final same = values[key] == value;
    values[key] = value;
    return same ? PayloadWriteResult.unchanged : PayloadWriteResult.written;
  }
}

/// The local permission policy, as a test changes it.
final class ClaudeFixedMode extends PermissionModePolicy {
  ClaudeFixedMode(this._mode);
  PermissionMode _mode;
  set mode(PermissionMode mode) {
    _mode = mode;
    notifyListeners();
  }

  @override
  bool get loaded => true;
  @override
  SessionPermissionModeState effectiveFor(SessionRef session) =>
      SessionPermissionModeState(
        mode: _mode,
        source: PermissionModeSource.global,
      );
}

extension TargetClock on ClaudeUnderTest {
  DateTime now() => isFake ? DateTime.now() : DateTime.now();
}
