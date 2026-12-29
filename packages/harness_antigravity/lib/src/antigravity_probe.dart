import 'dart:convert';

import 'package:codewalk_core/projection_json.dart';
import 'package:codewalk_ssh/detached.dart';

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

final class AntigravityProbe extends HostFacts {
  AntigravityProbe.fromJson(super.json)
    : agyPath = nonempty(json['agy']),
      version = nonempty(json['version']),
      apiKeyEnv = List.unmodifiable(switch (json['apiKeyEnv']) {
        final List values => values.whereType<String>(),
        _ => const <String>[],
      }),
      super.fromJson();

  final String? agyPath, version;
  final List<String> apiKeyEnv;

  bool get compatible =>
      antigravityVersionAtLeast(version, antigravityMinimumVersion);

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

const antigravityVersionAtLeast = versionAtLeast;
