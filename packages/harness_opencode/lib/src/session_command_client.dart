import 'dart:async';
import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_net/codewalk_net.dart';

import 'mention_encoding.dart';
import 'session_projection.dart';
import 'version_policy.dart';

/// Finite outcome of one direct `POST /api/session/:sessionID/command` call
/// (#292).
///
/// Separate from `PromptOutbox`: uncertain outcomes are never automatically
/// replayed because `POST /api/session/:id/command` has no idempotency ID and
/// the server may have already started the command.
enum OpenCodeSessionCommandOutcome {
  accepted,
  notFound,
  rejected,
  unavailable,
  uncertain,
  authRequired,
  cancelled,
}

/// Executes one-shot harness `/` slash commands via OpenCode v2
/// `POST /api/session/:sessionID/command` (`{name, text, delivery?, files?,
/// agents?, skills?}` -> `204 NoContent`).
final class OpenCodeSessionCommandClient {
  OpenCodeSessionCommandClient(
    this.transport, {
    required this.harness,
    required this.connectedVersion,
    this.deadline = const Duration(seconds: 20),
  }) {
    if (deadline <= Duration.zero) {
      throw ArgumentError('Command deadline must be positive.');
    }
  }

  final EndpointHttpTransport transport;
  final HarnessRef harness;
  final String connectedVersion;
  final Duration deadline;

  Future<OpenCodeSessionCommandOutcome> run({
    required SessionRef session,
    required String name,
    String arguments = '',
    Delivery? delivery,
    List<MentionRef> mentions = const [],
    String? projectDirectory,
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
      return OpenCodeSessionCommandOutcome.unavailable;
    }
    final cleanName = name.trim();
    if (cleanName.isEmpty ||
        cleanName.length > 256 ||
        RegExp(r'\s').hasMatch(cleanName)) {
      return OpenCodeSessionCommandOutcome.rejected;
    }
    if (delivery != null &&
        delivery != Delivery.steer &&
        delivery != Delivery.queue) {
      return OpenCodeSessionCommandOutcome.rejected;
    }
    final String sessionId;
    try {
      sessionId = openCodeSessionId(session.nativeId);
    } on FormatException {
      return OpenCodeSessionCommandOutcome.rejected;
    }
    final mentionResult = encodeOpenCodeMentions(
      text: arguments,
      mentions: mentions,
      projectDirectory: projectDirectory,
    );
    if (mentionResult.refusal != null) {
      return OpenCodeSessionCommandOutcome.rejected;
    }
    final encoded = mentionResult.encoded!;
    if (cancellation?.isCancelled ?? false) {
      return OpenCodeSessionCommandOutcome.cancelled;
    }
    if (transport.isClosed) {
      return OpenCodeSessionCommandOutcome.unavailable;
    }

    final body = <String, Object?>{
      'name': cleanName,
      'text': arguments,
      if (delivery != null) 'delivery': delivery.name,
      if (encoded.files.isNotEmpty) 'files': encoded.files,
      if (encoded.agents.isNotEmpty) 'agents': encoded.agents,
      if (encoded.skills.isNotEmpty) 'skills': encoded.skills,
    };
    final path = Uri(
      pathSegments: ['api', 'session', sessionId, 'command'],
    ).toString();
    final local = RequestCancellation();
    var timedOut = false;
    final expired = Completer<Never>();
    expired.future.ignore();
    final sub = cancellation?.onCancel.listen((_) => local.cancel());
    final timer = Timer(deadline, () {
      timedOut = true;
      local.cancel();
      if (!expired.isCompleted) {
        expired.completeError(
          const TransportException(TransportFailure.timeout),
        );
      }
    });
    try {
      final sending = transport.send(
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
      unawaited(
        sending.then((late) {
          if (timedOut) late.cancel();
        }, onError: (Object _) {}),
      );
      final response = await Future.any<TransportResponse>([
        sending,
        expired.future,
      ]);
      try {
        return switch (response.statusCode) {
          204 => OpenCodeSessionCommandOutcome.accepted,
          401 || 403 => OpenCodeSessionCommandOutcome.authRequired,
          404 => OpenCodeSessionCommandOutcome.notFound,
          400 || 409 || 422 => OpenCodeSessionCommandOutcome.rejected,
          503 => OpenCodeSessionCommandOutcome.unavailable,
          _ => OpenCodeSessionCommandOutcome.uncertain,
        };
      } finally {
        response.cancel();
      }
    } on TransportException catch (error) {
      if ((cancellation?.isCancelled ?? false) && !timedOut) {
        return OpenCodeSessionCommandOutcome.cancelled;
      }
      if (!timedOut &&
          (error.failure == TransportFailure.invalidTarget ||
              error.failure == TransportFailure.invalidRequest)) {
        return OpenCodeSessionCommandOutcome.unavailable;
      }
      return OpenCodeSessionCommandOutcome.uncertain;
    } on Object {
      return OpenCodeSessionCommandOutcome.uncertain;
    } finally {
      timer.cancel();
      await sub?.cancel();
    }
  }
}
