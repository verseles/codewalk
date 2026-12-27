import 'dart:async';

import 'package:codewalk/platform/sessions/codex/codex_servers.dart';
import 'package:codewalk/shared/sessions/permission_mode.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:harness_codex/harness_codex.dart';

import 'codex_target.dart';

final codexProfile = EndpointProfile(
  id: 'profile_codex',
  label: 'Desk',
  endpoint: Uri.parse('ssh://desk:22/'),
  harnessKind: 'codex',
);

final codexCredential = EndpointCredential(
  kind: EndpointAuthKind.sshLogin,
  secret: const SshAccess.password(
    user: 'me',
    password: 'x',
    identity: 'ssh-ed25519 QUJD',
  ).encode(),
);

/// The app's side of a Codex server, reached without SSH.
CodexServers serversOf(CodexUnderTest codex) => CodexServers(
  linger: Duration.zero,
  connect: (_, _) =>
      CodexLink(clientVersion: '2', dial: codex.dial, backoff: codex.backoff),
);

Future<void> until(bool Function() test, [String? what]) async {
  for (var i = 0; i < 30000 && !test(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 2));
  }
  expect(test(), isTrue, reason: what);
}

/// The policy, as a test sets it.
final class FixedMode extends PermissionModePolicy {
  FixedMode(this._mode);
  PermissionMode _mode;
  set mode(PermissionMode mode) {
    changeQuietly(mode);
    _choices.add(null);
  }

  /// The effective policy changes without a choice of the user.
  void changeQuietly(PermissionMode mode) {
    _mode = mode;
    notifyListeners();
  }

  final _choices = StreamController<SessionRef?>.broadcast(sync: true);
  @override
  Stream<SessionRef?> get choices => _choices.stream;

  @override
  bool get loaded => true;
  @override
  SessionPermissionModeState effectiveFor(SessionRef session) =>
      SessionPermissionModeState(
        mode: _mode,
        source: PermissionModeSource.global,
      );
}
