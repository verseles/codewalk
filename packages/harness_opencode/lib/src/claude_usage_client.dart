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

  /// The server could not be reached, or the connection dropped.
  unreachable,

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
  /// [OpenCodeClaudeUsageException]. One deadline bounds the whole read;
  /// the run is removed from the server before this returns, also after a
  /// failure or a cancellation.
  Future<OpenCodeClaudeUsageRun> run({
    RequestCancellation? cancellation,
  }) async {
    if (cancellation?.isCancelled ?? false) throw _cancelled;
    final local = RequestCancellation();
    // Wakes a poll's wait as soon as the caller cancels.
    final stopped = Completer<void>();
    final parent = cancellation?.onCancel.listen((_) {
      local.cancel();
      if (!stopped.isCompleted) stopped.complete();
    });
    final ends = DateTime.now().add(deadline);
    String? id;
    try {
      // The creation is not cancelled midway: a run the server started
      // without telling its id could not be removed.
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
        RequestCancellation(),
        ends,
        creating: true,
      );
      id = _id(created);
      // A cancel during the creation ends the read here; the run goes.
      _checkCancelled(cancellation);
      var info = _data(created);
      while (info['status'] == 'running') {
        _checkCancelled(cancellation);
        if (!DateTime.now().isBefore(ends)) throw _timedOut;
        final left = ends.difference(DateTime.now());
        await Future.any([
          Future<void>.delayed(left < poll ? left : poll),
          stopped.future,
        ]);
        _checkCancelled(cancellation);
        info = _data(
          await _json(
            TransportRequest(method: 'GET', path: 'api/shell/$id'),
            local,
            ends,
          ),
        );
      }
      if (info['status'] != 'exited') {
        throw info['status'] == 'timeout' ? _timedOut : _failed;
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
          ends,
          // JSON escapes some characters in more bytes than they take.
          maxBytes: maxOutputBytes * 2 + 64 * 1024,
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
      _checkCancelled(cancellation);
      return OpenCodeClaudeUsageRun(
        exit: exit is num ? exit.toInt() : null,
        output: output,
      );
    } on OpenCodeClaudeUsageException {
      // A cancel says so, whatever else went wrong after it.
      _checkCancelled(cancellation);
      rethrow;
    } on TransportException catch (error) {
      _checkCancelled(cancellation);
      throw switch (error.failure) {
        TransportFailure.timeout => _timedOut,
        TransportFailure.connection ||
        TransportFailure.closed => const OpenCodeClaudeUsageException(
          OpenCodeClaudeUsageFailure.unreachable,
        ),
        TransportFailure.bodyTooLarge ||
        TransportFailure.bufferOverflow => const OpenCodeClaudeUsageException(
          OpenCodeClaudeUsageFailure.tooLarge,
        ),
        _ => _failed,
      };
    } finally {
      local.cancel();
      await parent?.cancel();
      // The run and its output leave the server, even after a failure.
      if (id != null) await _remove(id);
    }
  }

  static const _failed = OpenCodeClaudeUsageException(
    OpenCodeClaudeUsageFailure.failed,
  );
  static const _timedOut = OpenCodeClaudeUsageException(
    OpenCodeClaudeUsageFailure.timedOut,
  );
  static const _cancelled = OpenCodeClaudeUsageException(
    OpenCodeClaudeUsageFailure.cancelled,
  );

  void _checkCancelled(RequestCancellation? cancellation) {
    if (cancellation?.isCancelled ?? false) throw _cancelled;
  }

  /// Bounded on its own, apart from the read's deadline.
  Future<void> _remove(String id) async {
    // Its own cancellation: a removal that takes too long is let go, and an
    // answer that comes after that is dropped at once.
    final cancellation = RequestCancellation();
    final sent = transport.send(
      TransportRequest(method: 'DELETE', path: 'api/shell/$id'),
      cancellation: cancellation,
    );
    try {
      final response = await sent.timeout(const Duration(seconds: 5));
      response.cancel();
    } on TimeoutException {
      cancellation.cancel();
      unawaited(
        sent.then(
          (late) => late.cancel(),
          onError: (Object _) {
            // Already gone.
          },
        ),
      );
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

  /// One request and its JSON answer within what is left of [ends].
  Future<Map<Object?, Object?>> _json(
    TransportRequest request,
    RequestCancellation cancellation,
    DateTime ends, {
    bool creating = false,
    int? maxBytes,
  }) async {
    final left = ends.difference(DateTime.now());
    if (left <= Duration.zero) throw _timedOut;
    try {
      return await _answer(
        request,
        cancellation,
        left,
        creating: creating,
        maxBytes: maxBytes ?? 64 * 1024,
      ).timeout(left);
    } on TimeoutException {
      cancellation.cancel();
      throw _timedOut;
    }
  }

  Future<Map<Object?, Object?>> _answer(
    TransportRequest request,
    RequestCancellation cancellation,
    Duration left, {
    required bool creating,
    required int maxBytes,
  }) async {
    final response = await transport.send(request, cancellation: cancellation);
    try {
      switch (response.statusCode) {
        case 200:
          break;
        case 401:
          throw const OpenCodeClaudeUsageException(
            OpenCodeClaudeUsageFailure.unauthorized,
          );
        // Only a server without the route says so when asked to start; a run
        // gone afterwards is a failure.
        case 404 || 405 when creating:
          throw const OpenCodeClaudeUsageException(
            OpenCodeClaudeUsageFailure.notOffered,
          );
        default:
          throw _failed;
      }
      final bytes = await response.readBytes(
        maxBytes: maxBytes,
        inactivityTimeout: left,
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
