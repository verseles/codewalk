import 'dart:convert';

import 'antigravity_acp.dart';
import 'antigravity_scripts.dart';
import 'antigravity_shell.dart';

enum AntigravityLogin { signedIn, signedOut, failed }

/// Login requires both a protocol v1 handshake and a successful filtered
/// list. A timeout, malformed reply or unsupported protocol proves nothing.
AntigravityLogin antigravityLoginResult(
  AntigravityShellResult result, {
  String initializeId = 'cw.login.1',
  String listId = 'cw.login.2',
}) {
  var initialized = false;
  try {
    for (final line in const LineSplitter().convert(result.stdoutText)) {
      final msg = AcpMessage.parse(line);
      if (msg is! AcpResponse) continue;
      if (msg.id == initializeId) {
        if (!msg.isProtocolV1) return AntigravityLogin.failed;
        initialized = true;
      } else if (msg.id == listId && initialized && result.exitCode == 0) {
        if (msg.error?.code == AcpError.authenticationRequired) {
          return AntigravityLogin.signedOut;
        }
        if (msg.result case {'sessions': List()}) {
          return AntigravityLogin.signedIn;
        }
      }
    }
  } on FormatException {
    return AntigravityLogin.failed;
  }
  return AntigravityLogin.failed;
}

String? _text(Object? value) =>
    value is String && value.isNotEmpty ? value : null;
bool? _bool(Object? value) => value is bool ? value : null;

final class AntigravityProbe {
  AntigravityProbe.fromJson(Map<String, Object?> json)
    : os = _text(json['os'])?.toLowerCase(),
      arch = _text(json['arch']),
      agyPath = _text(json['agy']),
      version = _text(json['version']),
      home = _text(json['home']),
      stateRoot = _text(json['stateRoot']),
      killUserProcesses = _bool(json['killUserProcesses']),
      linger = _bool(json['linger']),
      local = json['local'] == true,
      sshConnectionSet = json['sshConnectionSet'] == true,
      apiKeyEnv = List.unmodifiable(switch (json['apiKeyEnv']) {
        final List values => values.whereType<String>(),
        _ => const <String>[],
      }),
      helpers = Map.unmodifiable({
        if (json['helpers'] case final Map values)
          for (final key in [
            'setsid',
            'perl',
            'systemd-run',
            'tail',
            'mkfifo',
            'timeout',
            'flock',
          ])
            key: values[key] == true,
      });

  final String? os, arch, agyPath, version, home, stateRoot;
  final bool? killUserProcesses, linger;

  /// Whether this is the computer the app is on. There `agy` signs in with the
  /// desktop's keyring, as in the user's terminal, and a run leaves the app's
  /// control group by itself.
  final bool local;
  final bool sshConnectionSet;
  final List<String> apiKeyEnv;
  final Map<String, bool> helpers;

  bool get supportedSystem => os == 'linux';

  bool get compatible =>
      antigravityVersionAtLeast(version, antigravityMinimumVersion);

  bool get canDetach {
    if (local) return helpers['setsid'] == true || helpers['perl'] == true;
    final systemd = linger == true && helpers['systemd-run'] == true;
    if (killUserProcesses == true) return systemd;
    return helpers['setsid'] == true ||
        helpers['perl'] == true ||
        (killUserProcesses == null && systemd);
  }

  bool get canKeepRunning =>
      supportedSystem &&
      canDetach &&
      (local || sshConnectionSet) &&
      helpers['tail'] == true &&
      helpers['mkfifo'] == true &&
      helpers['timeout'] == true &&
      helpers['flock'] == true;

  Future<AntigravityLogin> checkLogin(AntigravityShell shell) async {
    final directory = home;
    final path = agyPath;
    if (directory == null || path == null || !supportedSystem || !compatible) {
      return AntigravityLogin.failed;
    }
    try {
      final result = await antigravityOneshot(shell, path, directory, [
        AcpRequest.initialize('cw.login.1'),
        AcpRequest('cw.login.2', AcpMethod.list, {'cwd': directory}),
      ]);
      return antigravityLoginResult(result);
    } on Exception {
      return AntigravityLogin.failed;
    }
  }
}

/// Whether [version] is readable and no older than [minimum].
bool antigravityVersionAtLeast(String? version, String minimum) {
  final match = RegExp(r'^(\d+)\.(\d+)\.(\d+)$').firstMatch(version ?? '');
  if (match == null) return false;
  final parts = minimum.split('.');
  for (var i = 0; i < 3; i++) {
    final diff = (int.tryParse(match[i + 1]!) ?? -1) - int.parse(parts[i]);
    if (diff != 0) return diff > 0;
  }
  return true;
}
