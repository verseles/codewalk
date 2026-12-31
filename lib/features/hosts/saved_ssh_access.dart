import 'package:codewalk_core/codewalk_core.dart';

import 'hosts_controller.dart';
import 'ssh_access_fields.dart';

/// The saved servers whose SSH access a new one can use: each machine and
/// sign-in once, but those the harness [besides] is already saved for.
List<SavedSshAccess> savedSshAccess(HostsController hosts, {String? besides}) {
  final found = <String, SavedSshAccess>{};
  final taken = <String>{};
  for (final profile in hosts.profiles) {
    final credential = hosts.credentialFor(profile);
    if (credential?.kind != EndpointAuthKind.sshLogin) continue;
    final SshAccess access;
    try {
      access = SshAccess.decode(credential!.secret);
    } on FormatException {
      continue;
    }
    if (access.identity == null) continue;
    final key = '${profile.endpoint} ${credential.secret}';
    // One saved before the choice of harness has none named.
    if (besides != null &&
        (hosts.harnesses?.resolveProfile(profile)?.kind ??
                profile.harnessKind) ==
            besides) {
      taken.add(key);
    }
    found.putIfAbsent(
      key,
      () => SavedSshAccess(
        id: profile.id,
        name: profile.label,
        endpoint: profile.endpoint,
        access: access,
      ),
    );
  }
  return [
    for (final MapEntry(:key, :value) in found.entries)
      if (!taken.contains(key)) value,
  ];
}
