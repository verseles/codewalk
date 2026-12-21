import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'antigravity_acp.dart';
import 'antigravity_cursor.dart';
import 'antigravity_probe.dart';
import 'antigravity_scripts.dart';
import 'antigravity_shell.dart';

final _random = Random.secure();
String antigravityNewId() => List.generate(
  16,
  (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
).join();

enum AntigravitySendOutcome {
  written,
  rejected,
  alreadyAnswered,
  dead,
  uncertain,
}

final class AntigravityRunException implements Exception {
  const AntigravityRunException(this.operation, this.exitCode);
  final String operation;
  final int? exitCode;
  @override
  String toString() => 'Antigravity $operation failed ($exitCode)';
}

final class AntigravityRunState {
  AntigravityRunState._(AcpJson data)
    : sessionId = data['session'] as String,
      runId = data['run'] as String,
      pid = data['pid'] as int,
      started = DateTime.parse(data['started'] as String),
      lastActivity = DateTime.fromMillisecondsSinceEpoch(
        (data['activity'] as int) * 1000,
        isUtc: true,
      ),
      alive = data['alive'] as bool,
      inSize = data['inSize'] as int,
      outSize = data['outSize'] as int {
    _validate(sessionId, runId);
  }
  final String sessionId, runId;
  final int pid, inSize, outSize;
  final DateTime started, lastActivity;
  final bool alive;
}

void _validate(String session, String run) {
  if (!isAntigravityId(session) || !isAntigravityId(run)) {
    throw ArgumentError('Invalid Antigravity id');
  }
}

Future<AntigravityProbe> runAntigravityProbe(AntigravityShell shell) async {
  final result = await shell.run(
    antigravityProbeScript,
    const [],
    timeout: const Duration(seconds: 20),
  );
  if (result.exitCode != 0) {
    throw AntigravityRunException('probe', result.exitCode);
  }
  final json = jsonDecode(result.stdoutText);
  if (json is! AcpJson) throw const FormatException('Invalid probe');
  return AntigravityProbe.fromJson(json);
}

final class AntigravityRuns {
  AntigravityRuns({required this.shell, String? stateRoot}) : _root = stateRoot;
  final AntigravityShell shell;
  String? _root;
  Future<AntigravityProbe> probe() => runAntigravityProbe(shell);
  Future<String> stateRoot() async {
    final root = _root ??= (await probe()).stateRoot;
    if (root == null || !root.startsWith('/')) {
      throw const FormatException('Invalid state root');
    }
    return root;
  }

  Future<String> _read(String script, List<String> args) async {
    final result = await shell.run(
      script,
      args,
      timeout: const Duration(seconds: 30),
    );
    if (result.exitCode != 0) {
      throw AntigravityRunException('state', result.exitCode);
    }
    return result.stdoutText;
  }

  Future<void> own(String sessionId, String directory) async {
    await _read(antigravityOwnScript, [sessionId, directory]);
  }

  Future<Set<String>> owned([String? sessionId]) async => const LineSplitter()
      .convert(await _read(antigravityOwnedScript, [?sessionId]))
      .toSet();
  Future<Set<String>> held(Iterable<String> sessionIds) async {
    final ids = sessionIds.where(isAntigravityId).toSet().toList();
    final result = <String>{};
    for (var i = 0; i < ids.length; i += 200) {
      final end = i + 200 < ids.length ? i + 200 : ids.length;
      result.addAll(
        const LineSplitter().convert(
          await _read(antigravityHeldScript, ids.sublist(i, end)),
        ),
      );
    }
    return result;
  }

  Future<Map<String, String>> directories() async {
    final pairs = (await _read(
      antigravityDirectoriesScript,
      const [],
    )).split('\x00');
    return {
      for (var i = 0; i + 1 < pairs.length; i += 2) pairs[i]: pairs[i + 1],
    };
  }

  Future<List<AntigravityRunState>> listRuns([String? sessionId]) async => [
    for (final line in const LineSplitter().convert(
      await _read(antigravityStatusScript, [?sessionId]),
    ))
      AntigravityRunState._(jsonDecode(line) as AcpJson),
  ];
  Future<List<String>> prune({int days = 7}) async => const LineSplitter()
      .convert(await _read(antigravityPruneScript, ['$days']));

  Future<AntigravityRun> launch({
    required String agyPath,
    required String sessionId,
    required String projectDir,
    String? runId,
    int historyLength = 0,
  }) async {
    final id = runId ?? antigravityNewId();
    _validate(sessionId, id);
    final result = await shell.run(antigravityLaunchScript, [
      agyPath,
      sessionId,
      id,
      projectDir,
      '$historyLength',
    ], timeout: const Duration(seconds: 30));
    if (result.exitCode == 4) {
      final live = (await listRuns(
        sessionId,
      )).where((r) => r.alive && r.sessionId == sessionId).firstOrNull;
      if (live != null) return open(sessionId: sessionId, runId: live.runId);
    }
    if (result.exitCode != 0) {
      throw AntigravityRunException('launch', result.exitCode);
    }
    final info = jsonDecode(result.stdoutText);
    if (info is! AcpJson || info['run'] != id || info['pid'] is! int) {
      throw const FormatException('Invalid launch response');
    }
    return AntigravityRun._(shell, sessionId, id, true);
  }

  Future<AntigravityRun> open({
    required String sessionId,
    required String runId,
  }) async {
    _validate(sessionId, runId);
    return AntigravityRun._(shell, sessionId, runId, false);
  }
}

final class AntigravityRun {
  AntigravityRun._(this._shell, this.sessionId, this.runId, this.launched);
  final AntigravityShell _shell;
  final String sessionId, runId;
  final bool launched;

  Future<AntigravityRunState> state() async {
    final result = await _shell.run(antigravityStatusScript, [
      sessionId,
      runId,
    ], timeout: const Duration(seconds: 15));
    if (result.exitCode != 0) {
      throw AntigravityRunException('status', result.exitCode);
    }
    final state = AntigravityRunState._(
      jsonDecode(result.stdoutText) as AcpJson,
    );
    if (state.sessionId != sessionId || state.runId != runId) {
      throw const FormatException('Run changed');
    }
    return state;
  }

  Future<AntigravitySendOutcome> sendLine(String json) => _write(json, null);
  Future<AntigravitySendOutcome> sendAnswer(Object rpcId, String json) =>
      _write(json, rpcId);
  Future<AntigravitySendOutcome> _write(String line, Object? answer) async {
    if (line.contains('\n') || line.contains('\r')) {
      return AntigravitySendOutcome.rejected;
    }
    try {
      final msg = AcpMessage.parse(line);
      if (msg is AcpResponse ? msg.id != answer : answer != null) {
        return AntigravitySendOutcome.rejected;
      }
      final result = await antigravityWrite(_shell, sessionId, runId, msg);
      return switch (result.exitCode) {
        0 => AntigravitySendOutcome.written,
        2 || 6 || 8 || 64 => AntigravitySendOutcome.rejected,
        3 => AntigravitySendOutcome.alreadyAnswered,
        4 => AntigravitySendOutcome.dead,
        _ => AntigravitySendOutcome.uncertain,
      };
    } on FormatException {
      return AntigravitySendOutcome.rejected;
    } on ArgumentError {
      return AntigravitySendOutcome.rejected;
    } on Object {
      return AntigravitySendOutcome.uncertain;
    }
  }

  Future<bool> stop({AntigravityRunState? ifUnchanged}) async {
    final result = await _shell.run(antigravityStopScript, [
      sessionId,
      runId,
      if (ifUnchanged != null) ...[
        '${ifUnchanged.inSize}',
        '${ifUnchanged.outSize}',
      ],
    ], timeout: const Duration(seconds: 25));
    if (result.exitCode == 4 || result.exitCode == 6) return false;
    if (result.exitCode != 0) {
      throw AntigravityRunException('stop', result.exitCode);
    }
    return true;
  }

  Future<AntigravityAttachment> attach({AntigravityCursor? cursor}) async {
    final start = cursor ?? AntigravityCursor(runId: runId, offset: 0);
    final process = start.runId != runId
        ? null
        : await _shell.start(antigravityFollowScript, [
            sessionId,
            runId,
            '${start.offset}',
          ]);
    return AntigravityAttachment._(start, process);
  }

  /// Merge by the stdout offset observed under the writer lock, before each
  /// stdin record reached agy. Never advance past a partial output record.
  Future<AntigravityJournal> journal([AntigravityJournal? after]) async {
    final i = after?.inSize ?? 0,
        o = after?.outSize ?? 0,
        x = after?._indexSize ?? 0;
    final result = await _shell.run(antigravityJournalScript, [
      sessionId,
      runId,
      '$i',
      '$o',
      '$x',
    ], timeout: const Duration(seconds: 30));
    if (result.exitCode != 0) {
      throw AntigravityRunException('journal', result.exitCode);
    }
    final bytes = result.stdout;
    final end = bytes.indexOf(10);
    if (end < 0) throw const FormatException('Missing journal header');
    final sizes = ascii
        .decode(bytes.sublist(0, end))
        .split(' ')
        .map(int.parse)
        .toList();
    final [input, output, index, base] = sizes;
    final inputStart = end + 1 + index - x;
    final outputStart = inputStart + input - i;
    if (bytes.length != outputStart + output - o) {
      throw const FormatException('Short journal');
    }
    final offsets = const LineSplitter()
        .convert(ascii.decode(bytes.sublist(end + 1, inputStart)))
        .map(int.parse)
        .toList();
    final sent = const LineSplitter().convert(
      utf8.decode(bytes.sublist(inputStart, outputStart)),
    );
    if (offsets.length != sent.length || offsets.any((n) => n > output)) {
      throw const FormatException('Journal mismatch');
    }
    final splitter = AntigravityLineSplitter(offset: o);
    final lines = splitter.add(bytes.sublist(outputStart));
    var n = 0;
    final entries = <({AcpMessage message, bool sent})>[];
    void inputs(int until) {
      while (n < sent.length && offsets[n] <= until) {
        entries.add((message: AcpMessage.parse(sent[n++]), sent: true));
      }
    }

    for (final line in lines) {
      inputs(line.offsetAfter - line.byteLength);
      entries.add((message: AcpMessage.parse(line.text), sent: false));
    }
    inputs(output);
    return AntigravityJournal._(input, splitter.offset, index, base, entries);
  }
}

final class AntigravityJournal {
  AntigravityJournal._(
    this.inSize,
    this.outSize,
    this._indexSize,
    this.historyLength,
    this.entries,
  );
  final int inSize, outSize, _indexSize, historyLength;
  final List<({AcpMessage message, bool sent})> entries;

  /// Avoid retaining prompt images and the full output log between reads.
  AntigravityJournal get position => AntigravityJournal._(
    inSize,
    outSize,
    _indexSize,
    historyLength,
    const [],
  );
}

sealed class AntigravityAttachmentEvent {}

final class AntigravityLogLineEvent extends AntigravityAttachmentEvent {
  AntigravityLogLineEvent(this.message, this.cursor);
  final AcpMessage message;
  final AntigravityCursor cursor;
}

final class AntigravityResyncRequired extends AntigravityAttachmentEvent {}

final class AntigravityAttachment {
  AntigravityAttachment._(this._cursor, this._process) {
    unawaited(_read());
  }
  final AntigravityProcess? _process;
  final _events = StreamController<AntigravityAttachmentEvent>();
  Stream<AntigravityAttachmentEvent> get events => _events.stream;
  AntigravityCursor _cursor;
  AntigravityCursor get cursor => _cursor;
  final _done = Completer<void>();
  Future<void> get done => _done.future;
  bool _closed = false;
  Future<void> _read() async {
    final p = _process;
    try {
      if (p == null) {
        _events.add(AntigravityResyncRequired());
        return;
      }
      unawaited(p.stderr.drain<void>().catchError((Object _) {}));
      final splitter = AntigravityLineSplitter(offset: cursor.offset);
      var resync = false;
      await for (final bytes in p.stdout) {
        if (_closed) break;
        for (final line in splitter.add(bytes)) {
          if (line.text == '{"codewalk":"resync"}') {
            resync = true;
            _events.add(AntigravityResyncRequired());
            continue;
          }
          final msg = AcpMessage.parse(line.text);
          _cursor = AntigravityCursor(
            runId: cursor.runId,
            offset: line.offsetAfter,
          );
          _events.add(AntigravityLogLineEvent(msg, cursor));
        }
      }
      if (await p.exitCode == 5 && !resync && !_closed) {
        _events.add(AntigravityResyncRequired());
      }
    } on Object catch (error, stack) {
      if (!_closed) _events.addError(error, stack);
    } finally {
      if (!_closed) p?.kill();
      _closed = true;
      unawaited(_events.close());
      _done.complete();
    }
  }

  Future<void> close() async {
    if (!_closed) {
      _closed = true;
      _process?.kill();
    }
    await done;
  }
}
