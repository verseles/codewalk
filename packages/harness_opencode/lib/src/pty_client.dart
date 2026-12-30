import 'dart:async';
import 'dart:convert';

import 'package:codewalk_net/codewalk_net.dart';

/// Finite failure categories for OpenCode PTY HTTP and ticket-WebSocket calls.
enum OpenCodePtyFailure {
  notFound,
  refused,
  authRequired,
  unavailable,
  incompatibleResponse,
  cancelled,
  stale,
}

/// Safe exception that never echoes endpoint URLs, tickets, or raw server text.
final class OpenCodePtyException implements Exception {
  const OpenCodePtyException(this.failure);
  final OpenCodePtyFailure failure;

  @override
  String toString() => 'OpenCodePtyException(${failure.name})';
}

/// Canonical subset of OpenCode `Pty.Info` used by CodeWalk.
final class OpenCodePtyInfo {
  const OpenCodePtyInfo({
    required this.id,
    required this.title,
    required this.running,
    this.exitCode,
  });

  final String id;
  final String title;
  final bool running;
  final int? exitCode;
}

/// Short-lived single-use WebSocket ticket minted by `POST /api/pty/:id/connect-token`.
final class OpenCodePtyTicket {
  const OpenCodePtyTicket({
    required this.ticket,
    required this.expiresInSeconds,
  });

  final String ticket;
  final int expiresInSeconds;
}

/// Direct HTTP + ticket-WebSocket client for OpenCode v2 `/api/pty` routes (#291).
final class OpenCodePtyClient {
  OpenCodePtyClient(
    this.http, {
    this.webSocket,
    this.deadline = const Duration(seconds: 20),
    this.maxBodyBytes = 256 * 1024,
  }) {
    if (deadline <= Duration.zero || maxBodyBytes <= 0) {
      throw ArgumentError('PTY client bounds must be positive.');
    }
  }

  static const ticketHeaderName = 'x-opencode-ticket';
  static const ticketHeaderValue = '1';

  final EndpointHttpTransport http;
  final EndpointWebSocketTransport? webSocket;
  final Duration deadline;
  final int maxBodyBytes;

  Future<OpenCodePtyInfo> create({
    required String directory,
    String? title,
    Map<String, String> environment = const {},
    RequestCancellation? cancellation,
  }) async {
    _requireDirectory(directory);
    final path = Uri(
      path: 'api/pty',
      queryParameters: {'location[directory]': directory},
    ).toString();
    final payload = <String, Object?>{
      if (title != null && title.trim().isNotEmpty) 'title': title.trim(),
      if (environment.isNotEmpty) 'env': environment,
    };
    final json = await _sendJson(
      method: 'POST',
      path: path,
      body: payload,
      cancellation: cancellation,
    );
    return _parseInfo(_unwrapData(json));
  }

  Future<OpenCodePtyInfo> get({
    required String directory,
    required String ptyId,
    RequestCancellation? cancellation,
  }) async {
    _requireDirectory(directory);
    _requirePtyId(ptyId);
    final path = Uri(
      pathSegments: ['api', 'pty', ptyId],
      queryParameters: {'location[directory]': directory},
    ).toString();
    final json = await _sendJson(
      method: 'GET',
      path: path,
      cancellation: cancellation,
    );
    return _parseInfo(_unwrapData(json));
  }

  Future<OpenCodePtyInfo> resize({
    required String directory,
    required String ptyId,
    required int cols,
    required int rows,
    RequestCancellation? cancellation,
  }) async {
    _requireDirectory(directory);
    _requirePtyId(ptyId);
    if (cols < 1 || rows < 1) {
      throw ArgumentError('PTY dimensions must be positive.');
    }
    final path = Uri(
      pathSegments: ['api', 'pty', ptyId],
      queryParameters: {'location[directory]': directory},
    ).toString();
    final json = await _sendJson(
      method: 'PUT',
      path: path,
      body: {
        'size': {'cols': cols, 'rows': rows},
      },
      cancellation: cancellation,
    );
    return _parseInfo(_unwrapData(json));
  }

  Future<void> remove({
    required String directory,
    required String ptyId,
    RequestCancellation? cancellation,
  }) async {
    _requireDirectory(directory);
    _requirePtyId(ptyId);
    final path = Uri(
      pathSegments: ['api', 'pty', ptyId],
      queryParameters: {'location[directory]': directory},
    ).toString();
    final response = await _sendRaw(
      method: 'DELETE',
      path: path,
      cancellation: cancellation,
    );
    try {
      if (response.statusCode == 204 || response.statusCode == 200) {
        return;
      }
      throw OpenCodePtyException(_statusFailure(response.statusCode));
    } finally {
      response.cancel();
    }
  }

  Future<OpenCodePtyTicket> mintConnectToken({
    required String directory,
    required String ptyId,
    RequestCancellation? cancellation,
  }) async {
    _requireDirectory(directory);
    _requirePtyId(ptyId);
    final path = Uri(
      pathSegments: ['api', 'pty', ptyId, 'connect-token'],
      queryParameters: {'location[directory]': directory},
    ).toString();
    final json = await _sendJson(
      method: 'POST',
      path: path,
      headers: const {ticketHeaderName: ticketHeaderValue},
      cancellation: cancellation,
    );
    final data = _unwrapData(json);
    if (data is! Map<String, Object?>) {
      throw const OpenCodePtyException(OpenCodePtyFailure.incompatibleResponse);
    }
    final ticket = data['ticket'];
    final expiresIn = data['expires_in'];
    if (ticket is! String ||
        ticket.isEmpty ||
        expiresIn is! num ||
        !expiresIn.isFinite ||
        expiresIn <= 0) {
      throw const OpenCodePtyException(OpenCodePtyFailure.incompatibleResponse);
    }
    return OpenCodePtyTicket(
      ticket: ticket,
      expiresInSeconds: expiresIn.round(),
    );
  }

  /// Mints a fresh single-use ticket and connects to `/api/pty/:id/connect`.
  /// Retries once with a fresh ticket if the socket upgrade fails with 403;
  /// a second 403 surfaces [OpenCodePtyFailure.refused]. Never caches tickets
  /// or exposes the ticket-bearing URI in exceptions.
  Future<EndpointWebSocket> connectSocket({
    required String directory,
    required String ptyId,
    int? cursor,
    RequestCancellation? cancellation,
  }) async {
    final ws = webSocket;
    if (ws == null) {
      throw const OpenCodePtyException(OpenCodePtyFailure.unavailable);
    }
    _requireDirectory(directory);
    _requirePtyId(ptyId);
    for (var attempt = 0; attempt < 2; attempt++) {
      final token = await mintConnectToken(
        directory: directory,
        ptyId: ptyId,
        cancellation: cancellation,
      );
      final query = <String, String>{
        'location[directory]': directory,
        if (cursor != null) 'cursor': '$cursor',
        'ticket': token.ticket,
      };
      final path = Uri(
        pathSegments: ['api', 'pty', ptyId, 'connect'],
        queryParameters: query,
      ).toString();
      try {
        return await ws.connect(path, cancellation: cancellation);
      } on TransportException catch (error) {
        if (error.failure == TransportFailure.cancelled) {
          throw const OpenCodePtyException(OpenCodePtyFailure.cancelled);
        }
        if (error.statusCode == 404) {
          throw const OpenCodePtyException(OpenCodePtyFailure.notFound);
        }
        if (error.statusCode == 401) {
          throw const OpenCodePtyException(OpenCodePtyFailure.authRequired);
        }
        if (error.statusCode == 403) {
          if (attempt == 0) continue;
          throw const OpenCodePtyException(OpenCodePtyFailure.refused);
        }
        throw const OpenCodePtyException(OpenCodePtyFailure.unavailable);
      }
    }
    throw const OpenCodePtyException(OpenCodePtyFailure.refused);
  }

  Future<Map<String, Object?>> _sendJson({
    required String method,
    required String path,
    Map<String, String> headers = const {},
    Map<String, Object?>? body,
    RequestCancellation? cancellation,
  }) async {
    final response = await _sendRaw(
      method: method,
      path: path,
      headers: headers,
      body: body,
      cancellation: cancellation,
    );
    if (response.statusCode < 200 || response.statusCode >= 300) {
      response.cancel();
      throw OpenCodePtyException(_statusFailure(response.statusCode));
    }
    try {
      final raw = await response.readBytes(maxBytes: maxBodyBytes);
      final decoded = jsonDecode(utf8.decode(raw));
      if (decoded is! Map<String, Object?>) {
        throw const OpenCodePtyException(
          OpenCodePtyFailure.incompatibleResponse,
        );
      }
      return decoded;
    } on OpenCodePtyException {
      rethrow;
    } on TransportException catch (error) {
      throw _transportError(error);
    } on Object {
      throw const OpenCodePtyException(OpenCodePtyFailure.incompatibleResponse);
    }
  }

  Future<TransportResponse> _sendRaw({
    required String method,
    required String path,
    Map<String, String> headers = const {},
    Map<String, Object?>? body,
    RequestCancellation? cancellation,
  }) async {
    if (cancellation?.isCancelled ?? false) {
      throw const OpenCodePtyException(OpenCodePtyFailure.cancelled);
    }
    final local = RequestCancellation();
    final sub = cancellation?.onCancel.listen((_) => local.cancel());
    final timer = Timer(deadline, local.cancel);
    try {
      final requestHeaders = <String, String>{
        'accept': 'application/json',
        if (body != null) 'content-type': 'application/json',
        ...headers,
      };
      final request = TransportRequest(
        method: method,
        path: path,
        headers: requestHeaders,
        body: body == null ? null : utf8.encode(jsonEncode(body)),
      );
      return await http.send(request, cancellation: local);
    } on TransportException catch (error) {
      if (cancellation?.isCancelled ?? false) {
        throw const OpenCodePtyException(OpenCodePtyFailure.cancelled);
      }
      throw _transportError(error);
    } finally {
      timer.cancel();
      await sub?.cancel();
    }
  }

  static Object? _unwrapData(Map<String, Object?> envelope) {
    if (!envelope.containsKey('data')) {
      throw const OpenCodePtyException(OpenCodePtyFailure.incompatibleResponse);
    }
    return envelope['data'];
  }

  static OpenCodePtyInfo _parseInfo(Object? data) {
    if (data is! Map<String, Object?>) {
      throw const OpenCodePtyException(OpenCodePtyFailure.incompatibleResponse);
    }
    final id = data['id'];
    final title = data['title'];
    final status = data['status'];
    final exitCode = data['exitCode'];
    if (id is! String ||
        id.isEmpty ||
        title is! String ||
        (status != 'running' && status != 'exited') ||
        (exitCode != null && exitCode is! int)) {
      throw const OpenCodePtyException(OpenCodePtyFailure.incompatibleResponse);
    }
    return OpenCodePtyInfo(
      id: id,
      title: title,
      running: status == 'running',
      exitCode: exitCode as int?,
    );
  }

  static void _requireDirectory(String directory) {
    if (directory.trim().isEmpty) {
      throw ArgumentError.value(directory, 'directory', 'Must not be empty.');
    }
  }

  static void _requirePtyId(String ptyId) {
    if (ptyId.isEmpty ||
        ptyId.contains('/') ||
        ptyId.contains('\\') ||
        ptyId.contains('..') ||
        ptyId.contains(RegExp(r'\s'))) {
      throw ArgumentError.value(ptyId, 'ptyId', 'Invalid PTY identifier.');
    }
  }

  static OpenCodePtyFailure _statusFailure(int statusCode) =>
      switch (statusCode) {
        401 => OpenCodePtyFailure.authRequired,
        403 => OpenCodePtyFailure.refused,
        404 => OpenCodePtyFailure.notFound,
        _ => OpenCodePtyFailure.unavailable,
      };

  static OpenCodePtyException _transportError(TransportException error) =>
      switch (error.failure) {
        TransportFailure.cancelled => const OpenCodePtyException(
          OpenCodePtyFailure.cancelled,
        ),
        TransportFailure.invalidResponse ||
        TransportFailure.unsupportedContentType => const OpenCodePtyException(
          OpenCodePtyFailure.incompatibleResponse,
        ),
        _ => const OpenCodePtyException(OpenCodePtyFailure.unavailable),
      };
}
