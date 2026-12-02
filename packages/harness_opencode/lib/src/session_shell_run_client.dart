import 'dart:async';
import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_net/codewalk_net.dart';

import 'session_projection.dart';
import 'version_policy.dart';

/// Finite outcome of one direct `POST /api/session/:sessionID/shell` call (#291).
///
/// Separate from `PromptOutbox`: uncertain outcomes are never automatically
/// replayed because the server may have already started the shell command.
enum OpenCodeSessionShellRunOutcome {
  accepted,
  notFound,
  rejected,
  unavailable,
  uncertain,
  authRequired,
  cancelled,
}

/// Executes one-shot composer `!` shell commands via OpenCode v2
/// `POST /api/session/:sessionID/shell` (`{id?, command}` -> `204 NoContent`).
final class OpenCodeSessionShellRunClient {
  OpenCodeSessionShellRunClient(
    this.transport, {
    required this.harness,
    required this.connectedVersion,
    this.deadline = const Duration(seconds: 20),
  }) {
    if (deadline <= Duration.zero) {
      throw ArgumentError('Shell run deadline must be positive.');
    }
  }

  final EndpointHttpTransport transport;
  final HarnessRef harness;
  final String connectedVersion;
  final Duration deadline;

  Future<OpenCodeSessionShellRunOutcome> run({
    required SessionRef session,
    required String command,
    String? messageId,
    RequestCancellation? cancellation,
  }) async {
    if (session.harnessRef != harness) {
      throw ArgumentError.value(
        session,
        'session',
        'Belongs to another harness',
      );
    }
    if (!OpenCodeCompatibility.supportsV2(connectedVersion)) {
      return OpenCodeSessionShellRunOutcome.unavailable;
    }
    final trimmed = command.trim();
    if (trimmed.isEmpty) {
      return OpenCodeSessionShellRunOutcome.rejected;
    }
    final String sessionId;
    try {
      sessionId = openCodeSessionId(session.nativeId);
    } on FormatException {
      return OpenCodeSessionShellRunOutcome.rejected;
    }
    if (cancellation?.isCancelled ?? false) {
      return OpenCodeSessionShellRunOutcome.cancelled;
    }
    final validId =
        messageId != null &&
        messageId.startsWith('msg_') &&
        messageId.length <= 4096 &&
        !messageId.contains(RegExp(r'\s'));
    final body = <String, Object?>{
      'command': command,
      if (validId) 'id': messageId,
    };
    final path = Uri(
      pathSegments: ['api', 'session', sessionId, 'shell'],
    ).toString();
    final local = RequestCancellation();
    var timedOut = false;
    final sub = cancellation?.onCancel.listen((_) => local.cancel());
    final timer = Timer(deadline, () {
      timedOut = true;
      local.cancel();
    });
    try {
      final response = await transport.send(
        TransportRequest(
          method: 'POST',
          path: path,
          headers: const {
            'accept': 'application/json',
            'content-type': 'application/json',
          },
          body: utf8.encode(jsonEncode(body)),
        ),
        cancellation: local,
      );
      try {
        return switch (response.statusCode) {
          204 || 200 || 202 => OpenCodeSessionShellRunOutcome.accepted,
          401 => OpenCodeSessionShellRunOutcome.authRequired,
          404 => OpenCodeSessionShellRunOutcome.notFound,
          400 || 409 || 422 => OpenCodeSessionShellRunOutcome.rejected,
          503 => OpenCodeSessionShellRunOutcome.unavailable,
          _ => OpenCodeSessionShellRunOutcome.uncertain,
        };
      } finally {
        response.cancel();
      }
    } on TransportException catch (error) {
      if ((cancellation?.isCancelled ?? false) && !timedOut) {
        return OpenCodeSessionShellRunOutcome.cancelled;
      }
      if (timedOut ||
          error.failure == TransportFailure.timeout ||
          error.failure == TransportFailure.connection ||
          error.failure == TransportFailure.invalidResponse) {
        return OpenCodeSessionShellRunOutcome.uncertain;
      }
      return OpenCodeSessionShellRunOutcome.unavailable;
    } finally {
      timer.cancel();
      await sub?.cancel();
    }
  }
}
