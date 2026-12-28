import 'dart:async';
import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';

import 'claude_json.dart';
import 'claude_shell.dart';

/// A Claude Code that is given no prompt: it reads the project's
/// configuration, starts its MCP servers and answers about them (#725). It
/// costs no tokens, writes no conversation and runs none of the user's hooks.
///
/// Arguments: Claude Code, project directory. It ends with its stdin.
const claudeMcpScript = r'''set -u
[ "$#" -eq 2 ] || exit 64
claude=$1
case "$1" in /*) ;; *) exit 64 ;; esac
case "$2" in /*) ;; *) exit 66 ;; esac
cd "$2" || exit 66
set -- -p --input-format stream-json --output-format stream-json --verbose
set -- "$@" --no-session-persistence --settings '{"disableAllHooks":true}'
unset CODEWALK_LOCAL CODEWALK_STATE_HOME CODEWALK_SCOPE
exec "$claude" "$@"
''';

enum ClaudeMcpFailure {
  folderMissing,

  /// It ended, or could not start.
  ended,
  timeout,

  /// This Claude Code does not know the request.
  unsupported,
}

final class ClaudeMcpException implements Exception {
  const ClaudeMcpException(this.failure);
  final ClaudeMcpFailure failure;
  @override
  String toString() => 'ClaudeMcpException(${failure.name})';
}

/// What came of turning an MCP server on or off.
enum ClaudeMcpChange {
  done,
  refused,

  /// Not known whether Claude Code did it.
  uncertain,
  notSent,
}

typedef ClaudeMcpAnswer = ({ClaudeMcpChange change, String? detail});

/// The MCP servers of one project, as a Claude Code of its own tells them
/// while this is open. What is turned on or off is kept by Claude Code in the
/// project's settings, so conversations started later follow it.
final class ClaudeMcp {
  ClaudeMcp(
    this._shell, {
    required this.claudePath,
    required this.directory,
    this.deadline = const Duration(seconds: 30),
    this.warmUp = const Duration(seconds: 2),
    this.settle = const Duration(seconds: 5),
    this.pace = const Duration(milliseconds: 500),
    this.idle = const Duration(minutes: 5),
  });

  final ClaudeShell _shell;
  final String claudePath;
  final String directory;
  final Duration deadline;

  /// The servers of the user's account are known only a while after the start.
  final Duration warmUp;

  /// How long one read waits for the servers that are starting.
  final Duration settle;
  final Duration pace;

  /// Unused for this long, the process ends; the next read starts another.
  final Duration idle;

  _Running? _running;
  Future<_Running>? _starting;
  Timer? _rest;
  int _uses = 0;
  bool _closed = false;

  Future<T> _use<T>(Future<T> Function() work) async {
    _rest?.cancel();
    _uses++;
    try {
      return await work();
    } finally {
      if (--_uses == 0 && _running != null) {
        _closed || _running!.ended ? _end() : _rest = Timer(idle, _end);
      }
    }
  }

  void _end() {
    _rest?.cancel();
    _running?.end();
    _running = null;
  }

  Future<_Running> _ready() async {
    if (_closed) throw const ClaudeMcpException(ClaudeMcpFailure.ended);
    if (_running case final running? when !running.ended) return running;
    return _starting ??= _start().whenComplete(() => _starting = null);
  }

  Future<_Running> _start() async {
    final running = _Running(
      await _shell.start(claudeMcpScript, [claudePath, directory]),
    );
    try {
      await running.ask({'subtype': 'initialize'}, deadline);
      if (_closed) throw const ClaudeMcpException(ClaudeMcpFailure.ended);
    } on Object {
      running.end();
      rethrow;
    }
    return _running = running;
  }

  /// Every MCP server Claude Code has for the project. Those still starting
  /// after a while are told as such.
  Future<List<McpServer>> list() => _use(() async {
    final running = await _ready();
    final waited = Stopwatch()..start();
    while (true) {
      final servers = await _status(running);
      final still = servers.any((s) => s['status'] == 'pending');
      if (waited.elapsed >= settle || !still && running.age.elapsed >= warmUp) {
        return List.unmodifiable(servers.map(_server));
      }
      await Future<void>.delayed(pace);
      if (_closed) throw const ClaudeMcpException(ClaudeMcpFailure.ended);
    }
  });

  /// The state of [name], waited for while a new process may not know it yet.
  Future<String?> _stateOf(_Running running, String name) async {
    while (true) {
      final servers = await _status(running);
      final found = servers.where((s) => s['name'] == name).firstOrNull;
      if (found != null || running.age.elapsed >= warmUp) {
        return nonempty(found?['status']);
      }
      await Future<void>.delayed(pace);
    }
  }

  Future<List<ClaudeJson>> _status(_Running running) async {
    final ClaudeJson answer;
    try {
      answer = await running.ask({'subtype': 'mcp_status'}, deadline);
    } on ClaudeMcpException catch (error) {
      // One that does not answer is not asked again.
      if (error.failure == ClaudeMcpFailure.timeout) running.end();
      rethrow;
    }
    final servers = object(answer['response'])['mcpServers'];
    if (answer['subtype'] != 'success' || servers is! List<Object?>) {
      throw const ClaudeMcpException(ClaudeMcpFailure.unsupported);
    }
    return [
      for (final server in objects(servers))
        if (nonempty(server['name']) != null) server,
    ];
  }

  /// Turns [name] on or off for the project, or tries again one that is on
  /// and failed. Nothing is sent when it is already so.
  Future<ClaudeMcpAnswer> setEnabled(String name, {required bool enabled}) =>
      _use(() async {
        const notSent = (change: ClaudeMcpChange.notSent, detail: null);
        final _Running running;
        final String? status;
        try {
          running = await _ready();
          status = await _stateOf(running, name);
        } on Object {
          return notSent;
        }
        if (status == null) return notSent;
        final on = status != 'disabled';
        if (on == enabled && !(enabled && status == 'failed')) {
          return (change: ClaudeMcpChange.done, detail: null);
        }
        try {
          final answer = await running.ask(
            on == enabled
                ? {'subtype': 'mcp_reconnect', 'serverName': name}
                : {
                    'subtype': 'mcp_toggle',
                    'serverName': name,
                    'enabled': enabled,
                  },
            deadline,
          );
          if (answer['subtype'] == 'success') {
            return (change: ClaudeMcpChange.done, detail: null);
          }
          // It may be on now and not connect, which its state then tells.
          if (on != enabled) {
            final now = await _stateOf(running, name);
            if (now != null && (now != 'disabled') == enabled) {
              return (change: ClaudeMcpChange.done, detail: null);
            }
          }
          return (
            change: ClaudeMcpChange.refused,
            detail: _problem(answer['error']),
          );
        } on Object {
          return (change: ClaudeMcpChange.uncertain, detail: null);
        }
      });

  /// Ends the process, once what was asked of it has its answer.
  void close() {
    _closed = true;
    if (_uses == 0) _end();
  }
}

/// Only its name, state and error: the configuration may hold secrets.
McpServer _server(ClaudeJson json) => McpServer(
  name: nonempty(json['name'])!,
  title: switch (nonempty(object(json['serverInfo'])['title'])) {
    final title? => redactApprovalText(title),
    null => null,
  },
  status: switch (json['status']) {
    'connected' => const OpenValue.known(McpServerStatus.connected),
    'pending' => const OpenValue.known(McpServerStatus.starting),
    'disabled' => const OpenValue.known(McpServerStatus.disabled),
    'failed' => const OpenValue.known(McpServerStatus.failed),
    'needs-auth' => const OpenValue.known(McpServerStatus.needsSignIn),
    final String other when other.isNotEmpty => OpenValue.unknown(other),
    _ => OpenValue.unknown('?'),
  },
  problem: _problem(json['error']),
  signIn: json['status'] == 'needs-auth'
      ? McpSignInSupport.elsewhere
      : McpSignInSupport.none,
);

final _urlTail = RegExp(r'''(https?://[^\s"'<>?#]*)[?#][^\s"'<>]*''');

String? _problem(Object? error) => switch (nonempty(error)) {
  final text? => safeText(
    text.trim().replaceAllMapped(_urlTail, (match) => match[1]!),
    2000,
  ),
  null => null,
};

final class _Running {
  _Running(this._process) {
    _process.stderr.listen((_) {}, onError: (Object _) {});
    _process.stdout
        .cast<List<int>>()
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .listen(_line, onError: (Object _) => _lost(), onDone: _lost);
  }

  final ClaudeProcess _process;
  final age = Stopwatch()..start();
  final _waiting = <String, Completer<ClaudeJson>>{};
  int _next = 0;
  bool ended = false;

  void _line(String line) {
    if (!line.contains('"control_response"')) return;
    final Object? json;
    try {
      json = jsonDecode(line);
    } on FormatException {
      return;
    }
    if (object(json)['type'] != 'control_response') return;
    final answer = object(object(json)['response']);
    _waiting.remove(answer['request_id'])?.complete(answer);
  }

  Future<void> _lost() async {
    if (ended && _waiting.isEmpty) return;
    ended = true;
    int? code;
    try {
      code = await _process.exitCode.timeout(const Duration(seconds: 2));
    } on Object {
      // It is gone either way.
    }
    final waiting = _waiting.values.toList();
    _waiting.clear();
    for (final one in waiting) {
      one.completeError(
        ClaudeMcpException(
          code == 66 ? ClaudeMcpFailure.folderMissing : ClaudeMcpFailure.ended,
        ),
      );
    }
  }

  Future<ClaudeJson> ask(ClaudeJson request, Duration deadline) {
    if (ended) throw const ClaudeMcpException(ClaudeMcpFailure.ended);
    final id = 'mcp-${_next++}';
    final answer = _waiting[id] = Completer<ClaudeJson>();
    try {
      _process.stdin.add(
        utf8.encode(
          '${jsonEncode({'type': 'control_request', 'request_id': id, 'request': request})}\n',
        ),
      );
    } on Object {
      _waiting.remove(id);
      throw const ClaudeMcpException(ClaudeMcpFailure.ended);
    }
    return answer.future.timeout(
      deadline,
      onTimeout: () {
        _waiting.remove(id);
        throw const ClaudeMcpException(ClaudeMcpFailure.timeout);
      },
    );
  }

  void end() {
    ended = true;
    unawaited(_stop());
  }

  Future<void> _stop() async {
    try {
      await _process.stdin.close();
      await _process.exitCode.timeout(const Duration(seconds: 5));
    } on Object {
      try {
        _process.kill();
      } on Object {
        // Its connection went away with it.
      }
    }
  }
}
