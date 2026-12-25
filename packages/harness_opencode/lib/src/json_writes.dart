import 'dart:async';
import 'dart:convert';

import 'package:codewalk_net/codewalk_net.dart';

import 'shell_projection.dart' show openCodeRedactedText;

enum OpenCodeWriteState {
  /// The endpoint answered as it does once the write is done.
  accepted,

  /// The endpoint said no, or has no such route.
  refused,

  /// The write may or may not have reached the endpoint.
  uncertain,

  /// Nothing left this device.
  notSent,
}

final class OpenCodeWriteAnswer {
  const OpenCodeWriteAnswer(this.state, {this.status, this.json, this.reason});

  final OpenCodeWriteState state;
  final int? status;

  /// The decoded body of an accepted write that has one, or of a 400.
  final Object? json;

  /// The endpoint's own words for a refusal, redacted and cut.
  final String? reason;

  /// Never holds what was sent or answered.
  @override
  String toString() => 'OpenCodeWriteAnswer(${state.name}, status: $status)';
}

/// Single writes to one endpoint: each is sent exactly once, whatever the
/// answer, and the body sent is never kept. The transport is borrowed.
final class OpenCodeJsonWrites {
  const OpenCodeJsonWrites(this.transport);

  final EndpointHttpTransport transport;

  static const _maxBodyBytes = 2 * 1024 * 1024;

  /// Sends [method] to the route of [path], each segment encoded on its own.
  /// [expected] is the status of a done write; with 200 it carries JSON.
  Future<OpenCodeWriteAnswer> send({
    required String method,
    required List<String> path,
    Map<String, String> query = const {},
    Object? body,
    required int expected,
    Duration deadline = const Duration(seconds: 20),
  }) async {
    if (transport.isClosed) {
      return const OpenCodeWriteAnswer(OpenCodeWriteState.notSent);
    }
    final cancellation = RequestCancellation();
    final expired = Completer<Never>();
    expired.future.ignore();
    final timer = Timer(deadline, () {
      cancellation.cancel();
      expired.completeError(const TransportException(TransportFailure.timeout));
    });
    TransportResponse? response;
    try {
      final sending = transport.send(
        TransportRequest(
          method: method,
          path: Uri(
            pathSegments: path,
            queryParameters: query.isEmpty ? null : query,
          ).toString(),
          headers: {
            'Accept': 'application/json',
            if (body != null) 'Content-Type': 'application/json',
          },
          body: body == null ? null : utf8.encode(jsonEncode(body)),
        ),
        cancellation: cancellation,
      );
      unawaited(
        sending.then((late) {
          if (cancellation.isCancelled) late.cancel();
        }, onError: (Object _) {}),
      );
      final answer = await Future.any([sending, expired.future]);
      response = answer;
      return await Future.any([_read(answer, expected), expired.future]);
    } on TransportException catch (error) {
      return OpenCodeWriteAnswer(switch (error.failure) {
        // Closing fails a request already on its way, which may have arrived;
        // one asked for later never starts (above).
        TransportFailure.invalidTarget || TransportFailure.invalidRequest
            when response == null =>
          OpenCodeWriteState.notSent,
        _ => OpenCodeWriteState.uncertain,
      }, status: response?.statusCode);
    } on Object {
      return OpenCodeWriteAnswer(
        OpenCodeWriteState.uncertain,
        status: response?.statusCode,
      );
    } finally {
      timer.cancel();
      cancellation.cancel();
      try {
        response?.cancel();
      } on Object {
        // The answer is already known.
      }
    }
  }

  static Future<OpenCodeWriteAnswer> _read(
    TransportResponse response,
    int expected,
  ) async {
    final status = response.statusCode;
    final media = response
        .header('content-type')
        ?.split(';')
        .first
        .trim()
        .toLowerCase();
    final json =
        media == 'application/json' || (media?.endsWith('+json') ?? false);
    if (status == expected && status != 200) {
      return OpenCodeWriteAnswer(OpenCodeWriteState.accepted, status: status);
    }
    // A page where the route would be: the server has no such route.
    if (status == 200 && !json) {
      return OpenCodeWriteAnswer(OpenCodeWriteState.refused, status: status);
    }
    if (status == expected) {
      return OpenCodeWriteAnswer(
        OpenCodeWriteState.accepted,
        status: status,
        json: await _json(response),
      );
    }
    if (status < 400 || status >= 500 || status == 408) {
      return OpenCodeWriteAnswer(OpenCodeWriteState.uncertain, status: status);
    }
    String? reason;
    Object? refusal;
    if (status == 400 && json) {
      try {
        refusal = await _json(response);
        if (refusal
            case {'message': final String message} ||
                {'data': {'message': final String message}}) {
          final text = openCodeProblemText(message, 300);
          if (text.isNotEmpty) reason = text;
        }
      } on Object {
        // A refusal without readable words is still one.
      }
    }
    return OpenCodeWriteAnswer(
      OpenCodeWriteState.refused,
      status: status,
      json: refusal,
      reason: reason,
    );
  }

  static Future<Object?> _json(TransportResponse response) async => jsonDecode(
    utf8.decode(
      await response.readBytes(
        maxBytes: _maxBodyBytes,
        inactivityTimeout: const Duration(seconds: 20),
      ),
    ),
  );
}

final _urlTail = RegExp(r'''(https?://[^\s"'<>?#]*)[?#][^\s"'<>]*''');

/// The server's words about a problem, for a person to read: without the
/// query and fragment of its URLs, then redacted whole, and only then cut.
String openCodeProblemText(String raw, int limit) => openCodeRedactedText(
  raw.replaceAllMapped(_urlTail, (match) => match[1]!),
  limit,
).text.trim();
