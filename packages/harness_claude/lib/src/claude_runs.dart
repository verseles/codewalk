import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'claude_cursor.dart';
import 'claude_initialize.dart';
import 'claude_probe.dart';
import 'claude_protocol.dart';
import 'claude_scripts.dart';
import 'claude_shell.dart';

/// Outcome of writing one line to a run.
enum ClaudeSendOutcome {
  written,

  /// The answer's request id is already in the input journal.
  alreadyAnswered,

  /// The run's pid is gone (or its boot/session no longer matches).
  dead,

  /// The write script refused the line (bad frame, length or newline).
  rejected,

  /// The channel ended before an exit status arrived; resending the same
  /// user uuid is safe.
  uncertain,
}

/// A failure reported by one of the server scripts or a local check.
final class ClaudeRunException implements Exception {
  const ClaudeRunException(this.message, {this.exitCode, this.stderr = ''});

  final String message;
  final int? exitCode;
  final String stderr;

  @override
  String toString() =>
      'ClaudeRunException($message${exitCode == null ? '' : ', exit $exitCode'})';
}

final class ClaudeMeta {
  const ClaudeMeta({
    required this.pid,
    required this.bootId,
    required this.sessionId,
    required this.runId,
    required this.started,
    required this.mode,
  });

  final int? pid;
  final String bootId;
  final String sessionId;
  final String runId;
  final String started;
  final String mode;

  static ClaudeMeta? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final json = Map<String, Object?>.from(raw);
    final pid = json['pid'];
    return ClaudeMeta(
      pid: pid is int ? pid : null,
      bootId: switch (json['boot']) {
        final String value => value,
        _ => '',
      },
      sessionId: switch (json['session']) {
        final String value => value,
        _ => '',
      },
      runId: switch (json['run']) {
        final String value => value,
        _ => '',
      },
      started: switch (json['started']) {
        final String value => value,
        _ => '',
      },
      mode: switch (json['mode']) {
        final String value => value,
        _ => '',
      },
    );
  }
}

final class ClaudeRunState {
  const ClaudeRunState({
    required this.meta,
    required this.alive,
    required this.outSize,
    this.inSize = 0,
    this.reason,
  });

  final ClaudeMeta? meta;
  final bool alive;
  final int outSize;
  final int inSize;
  final String? reason;
}

final class ClaudeStopResult {
  const ClaudeStopResult({
    required this.stopped,
    this.pid,
    this.reason,
    this.signal,
  });

  final bool stopped;
  final int? pid;
  final String? reason;
  final String? signal;
}

final class ClaudeRunInfo {
  const ClaudeRunInfo({
    required this.dir,
    required this.sessionId,
    required this.runId,
    required this.meta,
    required this.alive,
    required this.outSize,
  });

  final String dir;
  final String sessionId;
  final String runId;
  final ClaudeMeta? meta;
  final bool alive;

  /// The size of the output log; zero for an ended run, whose is not read.
  final int outSize;
}

/// One item emitted while following a run: a parsed log frame (with the
/// cursor after it), or a resync request. The reducer maps
/// [ClaudeResyncRequired] to its `ResyncRequired` event and refetches the
/// transcript snapshot with a fresh `initialize`.
sealed class ClaudeAttachmentEvent {
  const ClaudeAttachmentEvent();
}

final class ClaudeLogLineEvent extends ClaudeAttachmentEvent {
  const ClaudeLogLineEvent({
    required this.line,
    required this.frame,
    required this.cursor,
  });

  final String line;
  final ClaudeFrame frame;
  final ClaudeCursor cursor;
}

final class ClaudeResyncRequired extends ClaudeAttachmentEvent {
  const ClaudeResyncRequired({required this.reason});

  final String reason;
}

/// One follower of a run's `out.jsonl`. [cursor] only moves past complete
/// lines; closing the attachment stops this follower, and a later [attach]
/// with [cursor] continues with nothing lost or repeated.
final class ClaudeAttachment {
  ClaudeAttachment._(this._run, ClaudeProcess process, ClaudeCursor cursor)
    : _cursor = cursor,
      _splitter = ClaudeLineSplitter(offset: cursor.offset) {
    _process = process;
    _events = StreamController<ClaudeAttachmentEvent>(onListen: _resumeOutput);
    _outSub = process.stdout.listen(_onBytes, onError: (Object _) {});
    _outSub.pause();
    _errSub = process.stderr.listen((_) {}, onError: (Object _) {});
    _outDone = _outSub.asFuture<void>();
    _errDone = _errSub.asFuture<void>();
    unawaited(_finishWhenDone(process));
  }

  ClaudeAttachment._synthetic(
    this._run,
    ClaudeCursor cursor,
    String reason, {
    int exitCode = 5,
  }) : _cursor = cursor,
       _splitter = ClaudeLineSplitter(offset: cursor.offset) {
    _events = StreamController<ClaudeAttachmentEvent>();
    _syntheticExit = exitCode;
    scheduleMicrotask(() {
      if (!_events.isClosed) {
        _events.add(ClaudeResyncRequired(reason: reason));
        _events.close();
      }
      if (!_initialized.isCompleted) _initialized.complete(null);
      if (!_done.isCompleted) _done.complete();
      if (!_exitCode.isCompleted) _exitCode.complete(_syntheticExit);
    });
  }

  final ClaudeRun _run;
  late final StreamController<ClaudeAttachmentEvent> _events;
  final Completer<ClaudeInitialize?> _initialized =
      Completer<ClaudeInitialize?>();
  final Completer<void> _done = Completer<void>();
  final Completer<int?> _exitCode = Completer<int?>();

  ClaudeProcess? _process;
  late final StreamSubscription<List<int>> _outSub;
  late final StreamSubscription<List<int>> _errSub;
  late final Future<void> _outDone;
  late final Future<void> _errDone;
  ClaudeCursor _cursor;
  final ClaudeLineSplitter _splitter;
  String? _initializeRequestId;
  int? _syntheticExit;
  bool _resynced = false;
  bool _closed = false;

  /// Frames and resync signals, in log order.
  Stream<ClaudeAttachmentEvent> get events => _events.stream;

  /// The cursor after the last complete line emitted so far.
  ClaudeCursor get cursor => _cursor;

  /// The initialize answer after attaching, or null when absent or disabled.
  Future<ClaudeInitialize?> get initialized => _initialized.future;

  /// Ends when this follower exits or is closed.
  Future<void> get done => _done.future;

  Future<int?> get exitCode => _exitCode.future;

  void _onBytes(List<int> bytes) {
    if (_events.isClosed) return;
    for (final line in _splitter.add(bytes)) {
      if (line.text == _resyncMarker) {
        _splitter.retreat(line.byteLength);
        _cursor = ClaudeCursor(runId: _run.runId, offset: _splitter.offset);
        _resynced = true;
        _events.add(const ClaudeResyncRequired(reason: 'run-or-file-changed'));
        continue;
      }
      _cursor = ClaudeCursor(runId: _run.runId, offset: line.offsetAfter);
      final frame = ClaudeFrame.parse(line.text);
      _events.add(
        ClaudeLogLineEvent(line: line.text, frame: frame, cursor: _cursor),
      );
      _maybeInitialize(frame);
    }
  }

  void _maybeInitialize(ClaudeFrame frame) {
    if (_initialized.isCompleted ||
        frame is! ControlAnswer ||
        frame.requestId != _initializeRequestId) {
      return;
    }
    _initialized.complete(ClaudeInitialize.fromAnswer(frame));
  }

  void _resumeOutput() {
    if (_outSub.isPaused) _outSub.resume();
  }

  Future<void> _finishWhenDone(ClaudeProcess process) async {
    int? code;
    try {
      await Future.wait([_outDone, _errDone]);
    } on Object {
      // The stream ending is enough; the exit status is next.
    }
    try {
      code = await process.exitCode;
    } on Object {
      code = null;
    }
    _finish(code);
  }

  void _finish(int? code) {
    if (_done.isCompleted) return;
    if (!_resynced && code == 5 && !_events.isClosed) {
      _resynced = true;
      _events.add(const ClaudeResyncRequired(reason: 'run-or-file-changed'));
    }
    if (!_initialized.isCompleted) _initialized.complete(null);
    if (!_events.isClosed) unawaited(_events.close());
    if (!_exitCode.isCompleted) _exitCode.complete(code);
    _done.complete();
  }

  Future<void> _startInitialize() async {
    await Future<void>.delayed(Duration.zero);
    if (_resynced || _closed) {
      if (!_initialized.isCompleted) _initialized.complete(null);
      return;
    }
    final id = claudeNewId();
    _initializeRequestId = id;
    final outcome = await _run.send(controlLine(id, 'initialize'));
    if (outcome != ClaudeSendOutcome.written && !_initialized.isCompleted) {
      _initialized.complete(null);
    }
  }

  void _completeNoInitialize() {
    if (!_initialized.isCompleted) _initialized.complete(null);
  }

  /// Stops this follower (kills its `tail`). The run keeps going.
  Future<void> close() async {
    if (_syntheticExit != null) return _done.future;
    if (_closed) return _done.future;
    _closed = true;
    _resumeOutput();
    final process = _process;
    if (process != null) {
      try {
        process.kill();
      } on Object {
        // Already gone.
      }
      try {
        await process.stdin.close();
      } on Object {
        // Already closed.
      }
    }
    try {
      await _done.future.timeout(const Duration(seconds: 5));
    } on TimeoutException {
      _finish(null);
    }
  }
}

const _resyncMarker = '{"codewalk":"resync"}';

/// Launching and managing Claude Code runs on one server.
final class ClaudeRuns {
  ClaudeRuns({required this.shell, String? stateRoot})
    : _stateRoot = stateRoot == null ? null : _normalizeRoot(stateRoot);

  final ClaudeShell shell;
  String? _stateRoot;

  /// Takes the state root from a [probe] of this server made elsewhere, so the
  /// first launch or opening does not run another.
  void learn(ClaudeProbe probe) {
    if (probe.stateRoot.isEmpty) return;
    _stateRoot = _normalizeRoot(probe.stateRoot);
  }

  /// Asks the server probe for its state root when none was supplied.
  Future<String> stateRoot() async {
    final known = _stateRoot;
    if (known != null) return known;
    final probe = await this.probe();
    if (probe.stateRoot.isEmpty) {
      throw const ClaudeRunException('probe did not report a state root');
    }
    return _stateRoot = _normalizeRoot(probe.stateRoot);
  }

  Future<ClaudeProbe> probe() async {
    final result = await shell.run(claudeProbeScript, const []);
    if (result.exitCode != 0) {
      throw ClaudeRunException(
        'probe failed',
        exitCode: result.exitCode,
        stderr: result.stderrText,
      );
    }
    return ClaudeProbe.fromJson(_decodeObject(result.stdoutText, 'probe'));
  }

  /// Runs `<claude> agents --json --all` and returns its JSON text.
  Future<String> agents(String claudePath) async {
    _validatePath(claudePath, 'claude path');
    final result = await shell.run(claudeAgentsScript, [
      claudePath,
    ], timeout: const Duration(seconds: 20));
    if (result.exitCode != 0) {
      throw ClaudeRunException(
        'agents command failed',
        exitCode: result.exitCode,
        stderr: result.stderrText,
      );
    }
    return result.stdoutText;
  }

  Future<ClaudeRun> launch({
    required String claudePath,
    required String sessionId,
    required String runId,
    bool resume = false,
    String? resumeAt,
    String permissionMode = 'default',
    bool skipPermissions = false,
    String? model,
    String? effort,
    String? agent,
    required String projectDir,
  }) async {
    _validatePath(claudePath, 'claude path');
    if (!isClaudeUuid(sessionId)) {
      throw ArgumentError.value(sessionId, 'sessionId', 'not a UUID');
    }
    if (!isClaudeUuid(runId)) {
      throw ArgumentError.value(runId, 'runId', 'not a UUID');
    }
    if (resumeAt != null && !isClaudeUuid(resumeAt)) {
      throw ArgumentError.value(resumeAt, 'resumeAt', 'not a UUID');
    }
    if (!claudeLaunchModes.contains(permissionMode)) {
      throw ArgumentError.value(
        permissionMode,
        'permissionMode',
        'not allowed',
      );
    }
    if (model != null && !isClaudeLaunchToken(model)) {
      throw ArgumentError.value(model, 'model', 'not allowed');
    }
    if (effort != null && !claudeLaunchEfforts.contains(effort)) {
      throw ArgumentError.value(effort, 'effort', 'not allowed');
    }
    if (agent != null && !isClaudeLaunchToken(agent)) {
      throw ArgumentError.value(agent, 'agent', 'not allowed');
    }
    if (!claudeIsAbsolute(projectDir) || projectDir.contains('\u0000')) {
      throw ArgumentError.value(
        projectDir,
        'projectDir',
        'not an absolute path',
      );
    }
    final root = await stateRoot();
    final initializeId = claudeNewId();
    final result = await shell.run(claudeLaunchScript, [
      claudePath,
      sessionId,
      runId,
      resume ? 'resume' : 'session-id',
      permissionMode,
      model ?? '',
      effort ?? '',
      agent ?? '',
      projectDir,
      skipPermissions ? 'skip' : '',
      resumeAt ?? '',
      controlLine(initializeId, 'initialize').trimRight(),
    ]);
    final exitCode = result.exitCode;
    if (exitCode == null) {
      throw ClaudeRunException(
        'launch status unknown',
        stderr: result.stderrText,
      );
    }
    if (exitCode != 0) {
      throw ClaudeRunException(
        result.stderrText.trim().isEmpty
            ? 'launch failed'
            : result.stderrText.trim(),
        exitCode: exitCode,
        stderr: result.stderrText,
      );
    }
    final answer = _decodeObject(result.stdoutText, 'launch');
    final pid = answer['pid'];
    final boot = answer['boot'];
    final run = answer['run'];
    if (pid is! int || boot is! String || run is! String) {
      throw const ClaudeRunException('launch returned an invalid answer');
    }
    if (run != runId) {
      throw const ClaudeRunException('launch returned another run id');
    }
    return ClaudeRun._(
      runs: this,
      sessionId: sessionId,
      runId: runId,
      runDir: '$root/$sessionId/$runId',
      pid: pid,
      bootId: boot,
      claudePath: claudePath,
      projectDir: projectDir,
      permissionMode: permissionMode,
    ).._initializeId = initializeId;
  }

  /// A handle for a run that already exists on the server.
  Future<ClaudeRun> open({
    required String sessionId,
    required String runId,
  }) async {
    if (!isClaudeUuid(sessionId)) {
      throw ArgumentError.value(sessionId, 'sessionId', 'not a UUID');
    }
    if (!isClaudeUuid(runId)) {
      throw ArgumentError.value(runId, 'runId', 'not a UUID');
    }
    final root = await stateRoot();
    return ClaudeRun._(
      runs: this,
      sessionId: sessionId,
      runId: runId,
      runDir: '$root/$sessionId/$runId',
    );
  }

  Future<List<ClaudeRunInfo>> listRuns({Duration? timeout}) async {
    final result = await shell.run(
      claudeRunsScript,
      const [],
      timeout: timeout,
    );
    if (result.exitCode != 0) {
      throw ClaudeRunException(
        'runs failed',
        exitCode: result.exitCode,
        stderr: result.stderrText,
      );
    }
    final answer = _decodeObject(result.stdoutText, 'runs');
    final rows = answer['runs'];
    if (rows is! List<Object?>) {
      throw const ClaudeRunException('runs returned an invalid answer');
    }
    return [
      for (final row in rows)
        if (row is Map) _runInfo(Map<String, Object?>.from(row)),
    ];
  }

  ClaudeRunInfo _runInfo(ClaudeJson json) {
    final outSize = json['outSize'];
    return ClaudeRunInfo(
      dir: switch (json['dir']) {
        final String value => value,
        _ => '',
      },
      sessionId: switch (json['session']) {
        final String value => value,
        _ => '',
      },
      runId: switch (json['run']) {
        final String value => value,
        _ => '',
      },
      meta: ClaudeMeta.fromJson(json['meta']),
      alive: json['alive'] == true,
      outSize: outSize is int ? outSize : 0,
    );
  }

  Future<List<String>> prune() async {
    final result = await shell.run(claudePruneScript, const []);
    if (result.exitCode != 0) {
      throw ClaudeRunException(
        'prune failed',
        exitCode: result.exitCode,
        stderr: result.stderrText,
      );
    }
    final answer = _decodeObject(result.stdoutText, 'prune');
    final rows = answer['pruned'];
    if (rows is! List<Object?>) {
      throw const ClaudeRunException('prune returned an invalid answer');
    }
    return [
      for (final row in rows)
        if (row is String) row,
    ];
  }
}

/// A launched (or discovered) Claude Code run, with its server operations.
final class ClaudeRun {
  ClaudeRun._({
    required this.runs,
    required this.sessionId,
    required this.runId,
    required this.runDir,
    this.pid,
    this.bootId,
    this.claudePath,
    this.projectDir,
    this.permissionMode,
  });

  final ClaudeRuns runs;
  final String sessionId;
  final String runId;
  final String runDir;
  final int? pid;
  final String? bootId;
  final String? claudePath;
  final String? projectDir;
  final String? permissionMode;

  /// The `initialize` this run was launched with, until a follower takes it:
  /// it reads the answer from the start of the log.
  String? _initializeId;

  ClaudeRunState _stateFrom(ClaudeJson json) {
    final meta = ClaudeMeta.fromJson(json['meta']);
    final alive = json['alive'] == true;
    final outSize = json['outSize'];
    final inSize = json['inSize'];
    final reason = json['reason'];
    return ClaudeRunState(
      meta: meta,
      alive: alive,
      outSize: outSize is int ? outSize : 0,
      inSize: inSize is int ? inSize : 0,
      reason: reason is String ? reason : null,
    );
  }

  /// Reads meta, liveness and out.jsonl size on the server.
  Future<ClaudeRunState> state({Duration? timeout}) async {
    final result = await runs.shell.runWithin(timeout, claudeStateScript, [
      runDir,
    ]);
    if (result.stdoutText.trim().isEmpty) {
      throw ClaudeRunException(
        'state failed',
        exitCode: result.exitCode,
        stderr: result.stderrText,
      );
    }
    return _stateFrom(_decodeObject(result.stdoutText, 'state'));
  }

  /// Sends one whole line as a user/control line.
  Future<ClaudeSendOutcome> sendLine(String line) => send(line);

  /// Sends one control_response answer, compare-and-set on [requestId].
  Future<ClaudeSendOutcome> sendAnswer(String requestId, String line) {
    if (!isClaudeToken(requestId)) {
      throw ArgumentError.value(requestId, 'requestId', 'invalid request id');
    }
    return send(line, answerRequestId: requestId);
  }

  Future<ClaudeSendOutcome> send(String line, {String? answerRequestId}) async {
    if (answerRequestId != null && !isClaudeToken(answerRequestId)) {
      throw ArgumentError.value(
        answerRequestId,
        'answerRequestId',
        'invalid request id',
      );
    }
    final bytes = utf8.encode(line);
    final kind = answerRequestId == null ? 'line' : 'answer';
    final ClaudeShellResult result;
    try {
      result = await runs.shell.run(
        claudeWriteScript,
        [runDir, bytes.length.toString(), kind, answerRequestId ?? ''],
        stdin: bytes,
        timeout: const Duration(seconds: 30),
      );
    } on Object {
      return ClaudeSendOutcome.uncertain;
    }
    return switch (result.exitCode) {
      0 => ClaudeSendOutcome.written,
      2 || 64 => ClaudeSendOutcome.rejected,
      3 => ClaudeSendOutcome.alreadyAnswered,
      4 => ClaudeSendOutcome.dead,
      _ => ClaudeSendOutcome.uncertain,
    };
  }

  /// Sends SIGTERM only when pid, boot id and [sessionId] all match.
  Future<ClaudeStopResult> stop({
    String? sessionId,
    int? expectedInSize,
  }) async {
    final target = sessionId ?? this.sessionId;
    if (!isClaudeUuid(target)) {
      throw ArgumentError.value(target, 'sessionId', 'not a UUID');
    }
    final args = [
      runDir,
      target,
      if (expectedInSize != null) '$expectedInSize',
    ];
    final result = await runs.shell.run(claudeStopScript, args);
    if (result.stdoutText.trim().isEmpty) {
      return ClaudeStopResult(
        stopped: false,
        reason: 'exit-${result.exitCode}',
      );
    }
    final json = _decodeObject(result.stdoutText, 'stop');
    final pid = json['pid'];
    return ClaudeStopResult(
      stopped: json['stopped'] == true,
      pid: pid is int ? pid : null,
      reason: switch (json['reason']) {
        final String value => value,
        _ => null,
      },
      signal: switch (json['signal']) {
        final String value => value,
        _ => null,
      },
    );
  }

  /// Starts a follower at [cursor] (same run id) or at byte zero.
  ///
  /// A previous run id, a missing run or a log shorter than the cursor yields
  /// one [ClaudeResyncRequired] instead of a blind continue. When
  /// [initialize] is true, a fresh `initialize` control request is sent
  /// after the follower starts, unless the launch sent one; its answer is
  /// [ClaudeAttachment.initialized] and its wrapper lists pending permission
  /// requests. This returns before the request is written.
  Future<ClaudeAttachment> attach({
    ClaudeCursor? cursor,
    bool initialize = true,
  }) async {
    if (cursor != null) {
      if (cursor.runId != runId) {
        return ClaudeAttachment._synthetic(this, cursor, 'run-changed');
      }
      final current = await state();
      if (current.meta == null ||
          current.meta!.runId != runId ||
          cursor.offset > current.outSize) {
        return ClaudeAttachment._synthetic(this, cursor, 'run-or-file-changed');
      }
    }
    final offset = cursor?.offset ?? 0;
    final base = ClaudeCursor(runId: runId, offset: offset);
    final process = await runs.shell.start(claudeFollowScript, [
      runDir,
      runId,
      offset.toString(),
    ]);
    final attachment = ClaudeAttachment._(this, process, base);
    final launched = cursor == null ? _initializeId : null;
    _initializeId = null;
    if (initialize && launched != null) {
      attachment._initializeRequestId = launched;
    } else if (initialize) {
      unawaited(attachment._startInitialize());
    } else {
      attachment._completeNoInitialize();
    }
    return attachment;
  }
}

String _normalizeRoot(String root) {
  if (root.isEmpty) throw ArgumentError.value(root, 'stateRoot', 'empty');
  var value = root;
  while (value.length > 1 && value.endsWith('/')) {
    value = value.substring(0, value.length - 1);
  }
  return value;
}

void _validatePath(String path, String name) {
  if (!claudeIsAbsolute(path) || path.contains('\u0000')) {
    throw ArgumentError.value(path, name, 'must be an absolute path');
  }
}

ClaudeJson _decodeObject(String text, String what) {
  final trimmed = text.trim();
  if (trimmed.isEmpty) {
    throw ClaudeRunException('$what returned nothing');
  }
  final decoded = jsonDecode(trimmed);
  if (decoded is! Map) {
    throw ClaudeRunException('$what returned a non-object');
  }
  return Map<String, Object?>.from(decoded);
}

final _random = Random.secure();

/// A random v4 UUID for app-minted message and request ids.
String claudeNewId() {
  final bytes = List<int>.generate(16, (_) => _random.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  String hex(int from, int to) => [
    for (var index = from; index < to; index++)
      bytes[index].toRadixString(16).padLeft(2, '0'),
  ].join();
  return '${hex(0, 4)}-${hex(4, 6)}-${hex(6, 8)}-${hex(8, 10)}-${hex(10, 16)}';
}
