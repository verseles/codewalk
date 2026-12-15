import 'dart:async';
import 'dart:convert';

import 'package:codewalk_net/codewalk_net.dart';

/// Why a run of the Claude usage command gave no output to read.
enum OpenCodeClaudeUsageFailure {
  /// The server has no shell route.
  notOffered,

  /// The server refused this app's credentials.
  unauthorized,

  /// The command did not end within the deadline; it was stopped.
  timedOut,

  /// The output passed the bound.
  tooLarge,

  /// Any other refusal or answer that could not be read.
  failed,

  cancelled,
}

final class OpenCodeClaudeUsageException implements Exception {
  const OpenCodeClaudeUsageException(this.failure);

  final OpenCodeClaudeUsageFailure failure;

  @override
  String toString() => 'OpenCodeClaudeUsageException(${failure.name})';
}

/// What one run of the command left: its exit code and combined output.
final class OpenCodeClaudeUsageRun {
  const OpenCodeClaudeUsageRun({required this.exit, required this.output});

  final int? exit;
  final String output;
}

/// Asks Claude Code on the OpenCode server for its plan's usage (#616,
/// ADR-066 amendment). A Claude login connected through OpenCode's Claude
/// Agent stays with Claude Code on the server and hands out no token, so the
/// app runs one fixed command there through `POST /api/shell`: outside any
/// session, never sent to a model, and removed with its output once read.
/// No token crosses the connection.
final class OpenCodeClaudeUsageClient {
  OpenCodeClaudeUsageClient(
    this.transport, {
    this.deadline = const Duration(seconds: 30),
    this.poll = const Duration(milliseconds: 250),
    this.maxOutputBytes = 256 * 1024,
  }) {
    if (deadline <= Duration.zero ||
        poll <= Duration.zero ||
        maxOutputBytes <= 0) {
      throw ArgumentError('Claude usage bounds must be positive.');
    }
  }

  final EndpointHttpTransport transport;
  final Duration deadline;
  final Duration poll;
  final int maxOutputBytes;

  /// Fixed: nothing from the app or the server goes into it. It starts no
  /// MCP server and saves no Claude Code session.
  static const command =
      'claude -p /usage --output-format stream-json --verbose '
      '--no-session-persistence --strict-mcp-config';

  static final _shellId = RegExp(r'^sh_[A-Za-z0-9]{1,128}$');

  /// Runs the command and returns its output, or throws
  /// [OpenCodeClaudeUsageException].
  Future<OpenCodeClaudeUsageRun> run({
    RequestCancellation? cancellation,
  }) async {
    final local = RequestCancellation();
    final parent = cancellation?.onCancel.listen((_) => local.cancel());
    final ends = DateTime.now().add(deadline);
    String? id;
    try {
      final created = await _json(
        TransportRequest(
          method: 'POST',
          path: 'api/shell',
          headers: const {
            'accept': 'application/json',
            'content-type': 'application/json',
          },
          body: utf8.encode(
            jsonEncode({
              'command': command,
              'timeout': deadline.inMilliseconds,
              'metadata': {'codewalk': 'quota'},
            }),
          ),
        ),
        local,
      );
      id = _id(created);
      var info = _data(created);
      while (info['status'] == 'running') {
        if (DateTime.now().isAfter(ends)) {
          throw const OpenCodeClaudeUsageException(
            OpenCodeClaudeUsageFailure.timedOut,
          );
        }
        await Future<void>.delayed(poll);
        _checkCancelled(local, cancellation);
        info = _data(
          await _json(
            TransportRequest(method: 'GET', path: 'api/shell/$id'),
            local,
          ),
        );
      }
      if (info['status'] != 'exited') {
        throw const OpenCodeClaudeUsageException(
          OpenCodeClaudeUsageFailure.timedOut,
        );
      }
      final exit = info['exit'];
      final page = _data(
        await _json(
          TransportRequest(
            method: 'GET',
            path: Uri(
              path: 'api/shell/$id/output',
              queryParameters: {'limit': '$maxOutputBytes'},
            ).toString(),
          ),
          local,
        ),
      );
      final output = page['output'];
      final size = page['size'];
      if (output is! String) throw _failed;
      if (page['truncated'] == true || (size is num && size > maxOutputBytes)) {
        throw const OpenCodeClaudeUsageException(
          OpenCodeClaudeUsageFailure.tooLarge,
        );
      }
      return OpenCodeClaudeUsageRun(
        exit: exit is num ? exit.toInt() : null,
        output: output,
      );
    } on TransportException {
      _checkCancelled(local, cancellation);
      throw _failed;
    } finally {
      // The run and its output leave the server, even after a failure.
      if (id != null) unawaited(_remove(id));
      await parent?.cancel();
    }
  }

  static const _failed = OpenCodeClaudeUsageException(
    OpenCodeClaudeUsageFailure.failed,
  );

  void _checkCancelled(
    RequestCancellation local,
    RequestCancellation? cancellation,
  ) {
    if (cancellation?.isCancelled ?? false) {
      throw const OpenCodeClaudeUsageException(
        OpenCodeClaudeUsageFailure.cancelled,
      );
    }
  }

  Future<void> _remove(String id) async {
    try {
      final response = await transport
          .send(TransportRequest(method: 'DELETE', path: 'api/shell/$id'))
          .timeout(const Duration(seconds: 10));
      response.cancel();
    } on Object {
      // Kept by the server for a while; nothing else reads it.
    }
  }

  String _id(Map<Object?, Object?> body) {
    final id = _data(body)['id'];
    if (id is! String || !_shellId.hasMatch(id)) throw _failed;
    return id;
  }

  static Map<Object?, Object?> _data(Map<Object?, Object?> body) {
    final data = body['data'];
    if (data is! Map) throw _failed;
    return data;
  }

  Future<Map<Object?, Object?>> _json(
    TransportRequest request,
    RequestCancellation cancellation,
  ) async {
    final response = await transport.send(request, cancellation: cancellation);
    try {
      switch (response.statusCode) {
        case 200:
          break;
        case 401:
          throw const OpenCodeClaudeUsageException(
            OpenCodeClaudeUsageFailure.unauthorized,
          );
        case 404 || 405:
          throw const OpenCodeClaudeUsageException(
            OpenCodeClaudeUsageFailure.notOffered,
          );
        default:
          throw _failed;
      }
      final bytes = await response.readBytes(
        maxBytes: maxOutputBytes + 64 * 1024,
        inactivityTimeout: deadline,
      );
      final Object? json;
      try {
        json = jsonDecode(utf8.decode(bytes));
      } on FormatException {
        throw _failed;
      }
      if (json is! Map) throw _failed;
      return json;
    } finally {
      response.cancel();
    }
  }
}
