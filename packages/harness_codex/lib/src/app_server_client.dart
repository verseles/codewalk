import 'dart:async';
import 'dart:convert';

import 'package:codewalk_ssh/codewalk_ssh.dart';

import 'codex_json.dart';
import 'web_socket_messages.dart';

/// Why a call to the app-server has no result.
enum CodexCallFailure {
  /// The server refused it; [CodexCallException.message] says why.
  refused,

  /// This server does not have the method: its feature is hidden.
  unsupported,

  /// Nothing is known of what it did: the answer did not come in time, or the
  /// connection ended first. It is never sent again by itself.
  unanswered,

  /// It was not sent: the connection was already over.
  disconnected,
}

final class CodexCallException implements Exception {
  const CodexCallException(this.failure, this.method, [this.message]);
  final CodexCallFailure failure;
  final String method;

  /// The server's own words. They may quote a prompt: never logged.
  final String? message;
  @override
  String toString() => 'CodexCallException(${failure.name}, $method)';
}

/// Something the app-server said by itself.
sealed class CodexMessage {
  const CodexMessage(this.method, this.params, {required this.order});

  /// Its place among everything this connection received, answers included:
  /// what came before an answer is already part of it.
  final int order;
  final String method;
  final Map<String, Object?> params;
}

final class CodexNotification extends CodexMessage {
  const CodexNotification(
    super.method,
    super.params, {
    required super.order,
    this.emittedAt,
  });

  final DateTime? emittedAt;
}

/// The server waits for an answer, from this client or any other.
final class CodexServerRequest extends CodexMessage {
  const CodexServerRequest(
    super.method,
    super.params,
    this.id, {
    required super.order,
  });

  /// A number or a text, given back as it came.
  final Object id;
}

typedef CodexAnswer = ({int order, Json result});

/// JSON-RPC with one Codex app-server over one [ByteChannel].
final class CodexAppServerClient {
  CodexAppServerClient._(this._socket, this.callTimeout) {
    _socket.messages.listen(
      _receive,
      onError: (Object error) {
        _endedTooLarge =
            error is WebSocketMessagesException &&
            error.failure == WebSocketFailure.tooLarge;
        _end();
      },
    );
  }

  /// Opens the WebSocket and introduces CodeWalk. The caller's [channel] is
  /// closed when it fails.
  static Future<CodexAppServerClient> connect(
    ByteChannel channel, {
    required String clientVersion,
    Duration timeout = const Duration(seconds: 15),
    Duration callTimeout = const Duration(seconds: 30),
  }) async {
    final socket = WebSocketMessages(channel);
    final client = CodexAppServerClient._(socket, callTimeout);
    try {
      await socket.open().timeout(timeout);
      final hello = await client.call('initialize', {
        'clientInfo': {
          'name': 'codewalk',
          'title': 'CodeWalk',
          'version': clientVersion,
        },
        'capabilities': {
          'experimentalApi': true,
          // The result comes whole when the item ends; following each byte of
          // a build log would cost a phone megabytes.
          'optOutNotificationMethods': const [
            'item/commandExecution/outputDelta',
          ],
        },
      }, timeout: timeout);
      client
        .._hello = hello
        .._send({'method': 'initialized'});
      return client;
    } on Object {
      await client.close();
      rethrow;
    }
  }

  final WebSocketMessages _socket;
  final Duration callTimeout;
  final _calls = <int, (String, Completer<CodexAnswer>)>{};
  final _messages = StreamController<CodexMessage>();
  final _done = Completer<void>();
  Map<String, Object?> _hello = const {};
  int _next = 0;
  int _received = 0;

  /// What the server says by itself, in its order. One listener, which must
  /// be there from the start: nothing is sent twice.
  Stream<CodexMessage> get messages => _messages.stream;

  /// Completes when the connection is over.
  Future<void> get done => _done.future;
  bool get isClosed => _done.isCompleted;

  /// Whether it ended on a message too big to take.
  bool get endedTooLarge => _endedTooLarge;
  bool _endedTooLarge = false;

  /// Where Codex keeps its own files on the server.
  String? get codexHome => jsonText(_hello['codexHome']);

  /// Whether the server itself runs on Windows, however it is reached.
  bool get onWindows =>
      _hello['platformOs'] == 'windows' ||
      _hello['platformFamily'] == 'windows';

  /// The version in `codewalk/0.173.0 (…)`, the server's own.
  String? get serverVersion => switch (_hello['userAgent']) {
    final String agent => RegExp(
      r'^[^/\s]+/(\d+\.\d+\.\d+[^\s]*)',
    ).firstMatch(agent)?.group(1),
    _ => null,
  };

  Future<Json> call(String method, Json params, {Duration? timeout}) async =>
      (await ask(method, params, timeout: timeout)).result;

  /// [call], with the place of the answer among what the server said.
  Future<CodexAnswer> ask(
    String method,
    Json params, {
    Duration? timeout,
  }) async {
    if (isClosed) {
      throw CodexCallException(CodexCallFailure.disconnected, method);
    }
    final id = ++_next;
    final answer = Completer<CodexAnswer>();
    _calls[id] = (method, answer);
    try {
      _send({'id': id, 'method': method, 'params': params});
      return await answer.future.timeout(timeout ?? callTimeout);
    } on TimeoutException {
      throw CodexCallException(CodexCallFailure.unanswered, method);
    } on WebSocketMessagesException {
      throw CodexCallException(CodexCallFailure.disconnected, method);
    } finally {
      _calls.remove(id);
    }
  }

  /// Answers [request]. Only a request this app understands is answered: any
  /// answer, an error too, takes it away from every other client.
  void reply(CodexServerRequest request, Map<String, Object?> result) =>
      _send({'id': request.id, 'result': result});

  Future<void> close() async {
    await _socket.close();
    _end();
  }

  void _send(Map<String, Object?> frame) => _socket.send(jsonEncode(frame));

  void _receive(String text) {
    // Frames of one burst may still come after a close.
    if (isClosed) return;
    final Object? frame;
    try {
      frame = jsonDecode(text);
    } on FormatException {
      return;
    }
    if (frame is! Map<String, Object?>) return;
    final order = ++_received;
    final id = frame['id'];
    if (frame['method'] case final String method) {
      final params = switch (frame['params']) {
        final Map<String, Object?> params => params,
        _ => const <String, Object?>{},
      };
      _messages.add(
        id == null
            ? CodexNotification(
                method,
                params,
                order: order,
                emittedAt: jsonMillis(frame['emittedAtMs']),
              )
            : CodexServerRequest(method, params, id, order: order),
      );
      return;
    }
    final (method, answer) = _calls[id] ?? (null, null);
    if (method == null || answer == null || answer.isCompleted) return;
    if (frame['result'] case final Map<String, Object?> result) {
      answer.complete((order: order, result: result));
    } else if (frame.containsKey('error')) {
      answer.completeError(
        _refusal(method, jsonObject(frame['error']) ?? const {}),
      );
    } else {
      // A null or bare result: the call was answered, with nothing to read.
      answer.complete((order: order, result: {'value': frame['result']}));
    }
  }

  static CodexCallException _refusal(
    String method,
    Map<String, Object?> error,
  ) {
    final message = switch (error['message']) {
      final String text => text,
      _ => null,
    };
    // An unknown method fails to parse as any variant, and so does an unknown
    // value inside a known one: only the first quotes the method itself.
    final unsupported =
        error['code'] == -32601 ||
        (error['code'] == -32600 &&
            (message?.contains('unknown variant `$method`') ?? false));
    return CodexCallException(
      unsupported ? CodexCallFailure.unsupported : CodexCallFailure.refused,
      method,
      message,
    );
  }

  void _end() {
    if (_done.isCompleted) return;
    _done.complete();
    for (final (method, answer) in _calls.values.toList()) {
      if (!answer.isCompleted) {
        answer.completeError(
          CodexCallException(CodexCallFailure.unanswered, method),
        );
      }
    }
    unawaited(_messages.close());
  }
}
