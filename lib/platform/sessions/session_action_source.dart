import 'package:codewalk_core/codewalk_core.dart';
import '../../shared/sessions/session_actions.dart';
import 'session_action_source_connected.dart' as platform;

SessionActionSource createSessionActionSource(
  EndpointProfile profile,
  EndpointCredential credential,
  EndpointProber prober, {
  void Function(SessionRef session)? onDeleted,
}) => platform.createSessionActionSource(
  profile,
  credential,
  prober,
  onDeleted: onDeleted,
);
