import 'dart:async';
import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_net/codewalk_net.dart';

import 'session_projection.dart';
import 'version_policy.dart';

/// Why a side question got no answer, or that it got one (#617).
enum OpenCodeSideQuestionOutcome {
  answered,
  notFound,
  rejected,
  unavailable,
  failed,
  authRequired,
  cancelled,
}

/// The answer to one side question.
typedef OpenCodeSideAnswer = ({
  OpenCodeSideQuestionOutcome outcome,
  String? text,
});

/// Asks one quick question about a session through OpenCode v2
/// `POST /api/session/:sessionID/generate` (`{prompt}` -> `{data: {text}}`):
/// the model answers once, with the session as context, and nothing enters
/// its history (#617). The server answers 404 for an unknown session and 503
/// for any other failure.
final class OpenCodeSessionGenerateClient {
  OpenCodeSessionGenerateClient(
    this.transport, {
    required this.harness,
    required this.connectedVersion,
    this.deadline = const Duration(minutes: 3),
    this.maxBytes = 512 * 1024,
  });

  final EndpointHttpTransport transport;
  final HarnessRef harness;
  final String connectedVersion;
  final Duration deadline;
  final int maxBytes;

  /// The longest question sent.
  static const maxQuestionChars = 8000;

  Future<OpenCodeSideAnswer> ask({
    required SessionRef session,
    required String question,
    RequestCancellation? cancellation,
  }) async {
    OpenCodeSideAnswer only(OpenCodeSideQuestionOutcome outcome) =>
        (outcome: outcome, text: null);
    if (session.harnessRef != harness) {
      throw ArgumentError.value(
        session,
        'session',
        'Belongs to another harness',
      );
    }
    if (!OpenCodeCompatibility.supportsV2(connectedVersion)) {
      return only(OpenCodeSideQuestionOutcome.unavailable);
    }
    final prompt = question.trim();
    if (prompt.isEmpty || prompt.length > maxQuestionChars) {
      return only(OpenCodeSideQuestionOutcome.rejected);
    }
    final String sessionId;
    try {
      sessionId = openCodeSessionId(session.nativeId);
    } on FormatException {
      return only(OpenCodeSideQuestionOutcome.rejected);
    }
    if (cancellation?.isCancelled ?? false) {
      return only(OpenCodeSideQuestionOutcome.cancelled);
    }
    if (transport.isClosed) {
      return only(OpenCodeSideQuestionOutcome.unavailable);
    }
    final local = RequestCancellation();
    final parent = cancellation?.onCancel.listen((_) => local.cancel());
    TransportResponse? response;
    var timedOut = false;
    try {
      return await () async {
        response = await transport.send(
          TransportRequest(
            method: 'POST',
            path: Uri(
              pathSegments: ['api', 'session', sessionId, 'generate'],
            ).toString(),
            headers: const {
              'accept': 'application/json',
              'content-type': 'application/json',
            },
            body: utf8.encode(jsonEncode({'prompt': prompt})),
          ),
          cancellation: local,
        );
        final current = response!;
        // An answer that comes after the deadline is dropped unread.
        if (timedOut) {
          current.cancel();
          return only(OpenCodeSideQuestionOutcome.failed);
        }
        switch (current.statusCode) {
          case 200:
            break;
          case 401 || 403:
            return only(OpenCodeSideQuestionOutcome.authRequired);
          case 404:
            return only(OpenCodeSideQuestionOutcome.notFound);
          case 400 || 422:
            return only(OpenCodeSideQuestionOutcome.rejected);
          default:
            return only(OpenCodeSideQuestionOutcome.failed);
        }
        final bytes = await current.readBytes(
          maxBytes: maxBytes,
          inactivityTimeout: deadline,
        );
        final Object? json;
        try {
          json = jsonDecode(utf8.decode(bytes));
        } on FormatException {
          return only(OpenCodeSideQuestionOutcome.failed);
        }
        if (json case {'data': {'text': final String text}}) {
          return (outcome: OpenCodeSideQuestionOutcome.answered, text: text);
        }
        return only(OpenCodeSideQuestionOutcome.failed);
      }().timeout(deadline);
    } on TimeoutException {
      timedOut = true;
      local.cancel();
      return only(OpenCodeSideQuestionOutcome.failed);
    } on TransportException {
      if (cancellation?.isCancelled ?? false) {
        return only(OpenCodeSideQuestionOutcome.cancelled);
      }
      return only(OpenCodeSideQuestionOutcome.failed);
    } finally {
      try {
        response?.cancel();
      } on Object {
        // Already read or gone.
      }
      await parent?.cancel();
    }
  }
}
