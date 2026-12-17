import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_net/codewalk_net.dart';

import 'session_projection.dart';
import 'version_policy.dart';

/// OpenCode v2 canonical capability for moving a session's blocking work to
/// the background (#638).
///
/// Advertised as native for every supported OpenCode v2 server version: the
/// route exists since the minimum compatible version.
Map<String, Capability> openCodeWorkCapabilities(String? connectedVersion) {
  final verified =
      connectedVersion != null &&
      OpenCodeCompatibility.supportsV2(connectedVersion);
  return {
    WorkCapabilities.moveToBackground: Capability(
      support: const OpenValue.known(Support.native),
      verified: verified,
      reason: verified ? null : 'unverifiedVersion',
    ),
  };
}

/// Whether [state] shows a running shell tool the server could move to the
/// background: an execution running now with a streaming shell call not
/// already in the background. Subagents and other tool kinds never count.
bool openCodeHasBlockingShell(SessionState state) {
  if (state.execution?.kind.known != ExecutionKind.running) return false;
  for (final item in state.timeline) {
    if (item is ToolCall &&
        item.kind.known == ToolKind.shell &&
        item.status.known == ItemStatus.streaming &&
        item.runFacts?.background != true) {
      return true;
    }
  }
  return false;
}

/// Sends one `POST /api/session/{id}/background` for a session's blocking
/// shell work. It never retries, reads no body and never throws: only a 204
/// reports success, and every other status or failure reports false.
final class OpenCodeSessionBackgroundClient {
  OpenCodeSessionBackgroundClient(
    this.transport, {
    required this.harness,
    required this.connectedVersion,
    this.deadline = const Duration(seconds: 10),
  }) {
    if (deadline <= Duration.zero) {
      throw ArgumentError('Background move deadline must be positive.');
    }
  }

  final EndpointHttpTransport transport;
  final HarnessRef harness;
  final String connectedVersion;
  final Duration deadline;

  Future<bool> move({
    required SessionRef session,
    RequestCancellation? cancellation,
  }) async {
    try {
      if (session.harnessRef != harness) return false;
      if (!OpenCodeCompatibility.supportsV2(connectedVersion)) return false;
      try {
        openCodeSessionId(session.nativeId);
      } on FormatException {
        return false;
      }
      if (cancellation?.isCancelled ?? false) return false;
      if (transport.isClosed) return false;

      final token = RequestCancellation();
      final expired = Completer<Never>();
      expired.future.ignore();
      final timer = Timer(deadline, () {
        token.cancel();
        if (!expired.isCompleted) {
          expired.completeError(
            const TransportException(TransportFailure.timeout),
          );
        }
      });
      final parent = cancellation?.onCancel.listen((_) => token.cancel());
      TransportResponse? response;
      try {
        final sending = transport.send(
          TransportRequest(
            method: 'POST',
            path: Uri(
              pathSegments: ['api', 'session', session.nativeId, 'background'],
            ).toString(),
            headers: const {'Accept': 'application/json'},
          ),
          cancellation: token,
        );
        unawaited(
          sending.then((late) {
            if (token.isCancelled) late.cancel();
          }, onError: (Object _) {}),
        );
        final current = await Future.any<TransportResponse>([
          sending,
          expired.future,
        ]);
        response = current;
        return current.statusCode == 204;
      } finally {
        timer.cancel();
        unawaited(parent?.cancel());
        response?.cancel();
      }
    } on Object {
      return false;
    }
  }
}
