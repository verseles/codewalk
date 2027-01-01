import 'package:codewalk_ssh/codewalk_ssh.dart';
import 'package:codewalk_ssh/local.dart';
import 'package:flutter/foundation.dart';
import 'package:harness_claude/harness_claude.dart';

import 'connect_options.dart';

/// This computer, for everything the running app does on it through a POSIX
/// shell. Where the app has none it opens nothing, so a server saved there is
/// only unreachable.
Future<LocalHostConnection> openLocalHost({bool refresh = false}) async =>
    runsHarnessesHere() && defaultTargetPlatform != TargetPlatform.windows
    ? LocalHostConnection.open(refresh: refresh)
    : throw const SshException(SshFailure.unreachable);

/// This computer for Claude Code, whose scripts run on Windows in the shell
/// that comes with the app. Without a good copy of that one it fails at once,
/// and the next call tries again.
Future<HostConnection> openLocalClaudeHost({
  bool refresh = false,
  Future<String> Function() shell = bundledShell,
  WindowsHost Function() windows = WindowsHost.new,
}) async {
  if (!isLocalHarnessAllowed('claude')) {
    throw const SshException(SshFailure.unreachable);
  }
  if (defaultTargetPlatform != TargetPlatform.windows) {
    return openLocalHost(refresh: refresh);
  }
  final host = windows();
  final String path;
  try {
    // An antivirus may hold the file for as long as it likes.
    path = await shell().timeout(const Duration(seconds: 20));
  } on Object {
    throw const SshException(SshFailure.channelRefused);
  }
  return WindowsShellConnection(
    shell: path,
    host: host,
    more: claudeWindowsVariables(
      program: await findWindowsClaude(host.find),
      configRoot: host.variable('CLAUDE_CONFIG_DIR'),
    ),
  );
}
