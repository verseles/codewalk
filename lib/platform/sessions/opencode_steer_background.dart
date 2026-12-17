import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_net/codewalk_net.dart';
import 'package:harness_opencode/harness_opencode.dart';

import '../../shared/sessions/session_live_source.dart';

/// Triggers the background move of a session's blocking shell after a steer
/// is admitted (#638). The request is fire-and-forget: its result is ignored
/// and it never changes the message, the ledger or the user's notice.
final class OpenCodeSteerBackground {
  OpenCodeSteerBackground({
    required EndpointHttpTransport transport,
    required HarnessRef harness,
    required String connectedVersion,
    required SessionLiveView Function(SessionRef) view,
    required bool Function() currentBinding,
    Duration deadline = const Duration(seconds: 10),
  }) : _client = OpenCodeSessionBackgroundClient(
         transport,
         harness: harness,
         connectedVersion: connectedVersion,
         deadline: deadline,
       ),
       _capabilities = openCodeWorkCapabilities(connectedVersion),
       _view = view,
       _currentBinding = currentBinding,
       _cancellation = RequestCancellation();

  final OpenCodeSessionBackgroundClient _client;
  final Map<String, Capability> _capabilities;
  final SessionLiveView Function(SessionRef) _view;
  final bool Function() _currentBinding;
  final RequestCancellation _cancellation;

  bool get available =>
      _currentBinding() &&
      (_capabilities[WorkCapabilities.moveToBackground]?.isAvailable ?? false);

  void afterSteer(SessionRef session) {
    try {
      if (!available) return;
      final state = _view(session).state;
      if (state == null || !openCodeHasBlockingShell(state)) return;
      unawaited(
        _client
            .move(session: session, cancellation: _cancellation)
            .catchError((Object _) => false),
      );
    } on Object {
      // A trigger error never affects the send that prompted it.
    }
  }

  void close() => _cancellation.cancel();
}
