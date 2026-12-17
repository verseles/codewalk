import 'package:codewalk_core/codewalk_core.dart';
import '../../shared/sessions/session_actions.dart';
import 'codex/codex_entry.dart';
import 'session_action_source_connected.dart' as platform;

SessionActionSource createSessionActionSource(
  EndpointProfile profile,
  EndpointCredential credential,
  EndpointProber prober, {
  void Function(SessionRef session)? onDeleted,
}) =>
    (profile.endpoint.scheme == 'ssh'
        ? codexActionSource(profile, credential, onDeleted: onDeleted)
        : null) ??
    platform.createSessionActionSource(
      profile,
      credential,
      prober,
      onDeleted: onDeleted,
    );
