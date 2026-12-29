import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:codewalk_core/projection_json.dart';
import 'package:codewalk_ssh/detached.dart';

import 'omp_entries.dart';
import 'omp_list.dart';
import 'omp_models.dart';
import 'omp_probe.dart';
import 'omp_scripts.dart';
import 'omp_scripts_runs.dart';
import 'omp_write_script.dart';

final _idPattern = RegExp(r'^[A-Za-z0-9-]{1,64}$');
final _random = Random.secure();

bool isOmpId(String value) => _idPattern.hasMatch(value);

String ompNewRunId() => List.generate(
  16,
  (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
).join();

/// Mints a random UUID v4 for `--session-id`.
String ompNewSessionId() {
  final bytes = List<int>.generate(16, (_) => _random.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  String h(int i) => bytes[i].toRadixString(16).padLeft(2, '0');
  return '${h(0)}${h(1)}${h(2)}${h(3)}-'
      '${h(4)}${h(5)}-${h(6)}${h(7)}-${h(8)}${h(9)}-'
      '${h(10)}${h(11)}${h(12)}${h(13)}${h(14)}${h(15)}';
}

enum OmpSendOutcome {
  written,
  rejected,
  alreadyAnswered,
  dead,
  uncertain,
  stale,
  approvalMismatch,
  checkUnverifiable,
  withdrawn,
}

final class OmpRunException implements Exception {
  const OmpRunException(this.operation, this.exitCode);
  final String operation;
  final int? exitCode;

  @override
  String toString() => 'omp $operation failed ($exitCode)';
}

final class OmpHeldExternallyException extends OmpRunException {
  const OmpHeldExternallyException() : super('lease', 9);
}

final class OmpDaemonUnavailableException extends OmpRunException {
  const OmpDaemonUnavailableException()
    : super('daemon', ompDaemonUnavailableCode);
}

final class OmpRunState {
  OmpRunState._(Json data)
    : sessionId = data['session'] as String,
      runId = data['run'] as String,
      pid = data['pid'] as int,
      started = DateTime.parse(data['started'] as String),
      lastActivity = DateTime.fromMillisecondsSinceEpoch(
        (data['activity'] as int) * 1000,
        isUtc: true,
      ),
      alive = data['alive'] as bool,
      ready = data['ready'] != false,
      everYolo = data['everYolo'] == true || data['approval'] == 'yolo',
      approvalYolo = data['approval'] == 'yolo',
      inSize = data['inSize'] as int,
      outSize = data['outSize'] as int {
    if (!isOmpId(sessionId) || !isOmpId(runId)) {
      throw ArgumentError('Invalid omp run id');
    }
  }

  final String sessionId;
  final String runId;
  final int pid;
  final int inSize;
  final int outSize;
  final DateTime started;
  final DateTime lastActivity;
  final bool alive;
  final bool ready;
  final bool everYolo;
  final bool approvalYolo;
}

typedef OmpSessionState = ({
  bool owned,
  bool held,
  bool approvalYolo,
  String? directory,
  String? sourceSession,
  String? selection,
  List<OmpRunState> runs,
});

typedef OmpJournal = ({
  int input,
  int output,
  int index,
  int base,
  bool alive,
  List<RunJournalLine> lines,
});

Future<OmpProbe> runOmpProbe(HostShell shell) async {
  final result = await shell.run(
    ompProbeScript,
    const [],
    timeout: const Duration(seconds: 20),
  );
  if (result.exitCode != 0) throw OmpRunException('probe', result.exitCode);
  final json = jsonDecode(result.stdoutText);
  if (json is! Json) throw const FormatException('Invalid omp probe');
  return OmpProbe.fromJson(json);
}

final class OmpRuns {
  OmpRuns({required this.shell});
  final HostShell shell;

  Future<OmpProbe> probe() => runOmpProbe(shell);

  Future<OmpModels?> discoverModels(String ompPath) =>
      OmpModels.discover(shell, ompPath);

  Future<List<OmpListedSession>> listSessions({String? directory}) async {
    final result = await shell.run(
      ompListScript,
      const [],
      timeout: const Duration(seconds: 30),
    );
    if (result.exitCode != 0) throw OmpRunException('list', result.exitCode);
    final items = parseOmpSessionList(result.stdoutText);
    if (directory == null || directory.isEmpty) return items;
    return List.unmodifiable(items.where((i) => i.directory == directory));
  }

  /// Reads a saved session file without starting `omp`. Returns null when absent.
  Future<OmpSessionFile?> readFile(
    String sessionId, {
    int maxBytes = 32 * 1024 * 1024,
  }) async {
    if (!isOmpId(sessionId)) throw ArgumentError('Invalid omp session id');
    final result = await shell.run(ompReadScript, [
      sessionId,
      '$maxBytes',
    ], timeout: const Duration(seconds: 30));
    if (result.exitCode == 5) return null;
    if (result.exitCode != 0) throw OmpRunException('read', result.exitCode);
    final lines = const LineSplitter().convert(result.stdoutText);
    if (lines.length < 2) throw const FormatException('Invalid omp read');
    final header = lines.first.split(' ');
    final partial = header.length >= 2 && header[1] == '1';
    return OmpSessionFile.parse(lines.skip(2).join('\n'), partial: partial);
  }

  /// Cheaply reads the tail of a saved session file to refresh `lastEntryId`.
  Future<String?> lastEntryId(String sessionId) async {
    if (!isOmpId(sessionId)) throw ArgumentError('Invalid omp session id');
    final result = await shell.run(ompLastEntryScript, [
      sessionId,
    ], timeout: const Duration(seconds: 15));
    if (result.exitCode != 0) return null;
    return OmpSessionFile.parse(result.stdoutText, partial: true).lastEntryId;
  }

  Future<void> own(
    String ompPath,
    String sessionId,
    String directory, {
    String? sourceSession,
  }) async {
    final result = await shell.run(ompOwnScript, [
      ompPath,
      sessionId,
      directory,
      ?sourceSession,
    ], timeout: const Duration(seconds: 25));
    if (result.exitCode == 9) throw const OmpHeldExternallyException();
    if (result.exitCode != 0) throw OmpRunException('own', result.exitCode);
  }

  Future<Set<String>> owned([String? sessionId]) async {
    final result = await shell.run(ompOwnedScript, [
      ?sessionId,
    ], timeout: const Duration(seconds: 20));
    if (result.exitCode != 0) throw OmpRunException('owned', result.exitCode);
    return const LineSplitter().convert(result.stdoutText).toSet();
  }

  Future<Map<String, String>> directories() async {
    final result = await shell.run(
      ompDirectoriesScript,
      const [],
      timeout: const Duration(seconds: 20),
    );
    if (result.exitCode != 0) {
      throw OmpRunException('directories', result.exitCode);
    }
    final parts = result.stdoutText.split('\x00');
    return {
      for (var i = 0; i + 1 < parts.length; i += 2)
        if (parts[i].isNotEmpty && parts[i + 1].isNotEmpty)
          parts[i]: parts[i + 1],
    };
  }

  Future<void> saveSelection(String sessionId, String json) async {
    final result = await shell.run(ompSelectionScript, [
      sessionId,
      json,
    ], timeout: const Duration(seconds: 15));
    if (result.exitCode != 0) {
      throw OmpRunException('selection', result.exitCode);
    }
  }

  Future<void> clearSelection(String sessionId) async {
    await shell.run(ompDeleteSelectionScript, [
      sessionId,
    ], timeout: const Duration(seconds: 15));
  }

  Future<void> setApproval(
    String sessionId, {
    required bool yolo,
    String? runId,
  }) async {
    final result = await shell.run(ompApprovalScript, [
      sessionId,
      yolo ? 'yolo' : 'always-ask',
      ?runId,
    ], timeout: const Duration(seconds: 15));
    if (result.exitCode != 0) {
      throw OmpRunException('approval', result.exitCode);
    }
  }

  Future<OmpSessionState> sessionState(String ompPath, String sessionId) async {
    if (!isOmpId(sessionId)) throw ArgumentError('Invalid omp session id');
    final result = await shell.run(ompSessionScript, [
      ompPath,
      sessionId,
    ], timeout: const Duration(seconds: 25));
    if (result.exitCode != 0) throw OmpRunException('session', result.exitCode);
    final raw = result.stdoutText;
    final nl = raw.indexOf('\n');
    if (nl < 0) throw const FormatException('Invalid omp session state');
    final flags = raw.substring(0, nl).trim().split(' ');
    final owned = flags.isNotEmpty && flags[0] == '1';
    final held = flags.length > 1 && flags[1] == '1';
    final yolo = flags.length > 2 && flags[2] == 'yolo';
    final rest = raw.substring(nl + 1).split('\x00');
    String? opt(int idx) =>
        idx < rest.length && rest[idx].isNotEmpty ? rest[idx] : null;
    final runs = <OmpRunState>[];
    if (rest.length > 3) {
      for (final line in const LineSplitter().convert(rest.sublist(3).join())) {
        if (line.trim().isEmpty) continue;
        final obj = jsonDecode(line);
        if (obj is Json) runs.add(OmpRunState._(obj));
      }
    }
    return (
      owned: owned,
      held: held,
      approvalYolo: yolo,
      directory: opt(0),
      sourceSession: opt(1),
      selection: opt(2),
      runs: List<OmpRunState>.unmodifiable(runs),
    );
  }

  Future<List<OmpRunState>> status([String? sessionId, String? runId]) async {
    final result = await shell.run(ompStatusScript, [
      ?sessionId,
      ?runId,
    ], timeout: const Duration(seconds: 20));
    if (result.exitCode == 4 && runId != null) return const [];
    if (result.exitCode != 0) throw OmpRunException('status', result.exitCode);
    final runs = <OmpRunState>[];
    for (final line in const LineSplitter().convert(result.stdoutText)) {
      if (line.trim().isEmpty) continue;
      final obj = jsonDecode(line);
      if (obj is Json) runs.add(OmpRunState._(obj));
    }
    return List.unmodifiable(runs);
  }

  Future<OmpRunState> launch({
    required String ompPath,
    required String sessionId,
    required String runId,
    required String directory,
    required int base,
    required bool approvalYolo,
    required String launchMode,
    String sourceId = '',
    String model = '',
    String thinking = '',
  }) async {
    final result = await shell.run(ompLaunchScript, [
      ompPath,
      sessionId,
      runId,
      directory,
      '$base',
      approvalYolo ? 'yolo' : 'always-ask',
      launchMode,
      sourceId,
      model,
      thinking,
    ], timeout: const Duration(seconds: 45));
    if (result.exitCode == 9) throw const OmpHeldExternallyException();
    if (result.exitCode == ompDaemonUnavailableCode) {
      throw const OmpDaemonUnavailableException();
    }
    if (result.exitCode != 0) throw OmpRunException('launch', result.exitCode);
    final runs = await status(sessionId, runId);
    if (runs.isEmpty) throw const OmpRunException('launch', ompEndedAtOnce);
    return runs.first;
  }

  Future<OmpSendOutcome> write(
    String sessionId,
    String runId,
    String line, {
    bool urgent = false,
    String? answerId,
    String? checkSinceId,
    bool requireAlwaysAsk = false,
  }) async => (await writeTracked(
    sessionId,
    runId,
    line,
    urgent: urgent,
    answerId: answerId,
    checkSinceId: checkSinceId,
    requireAlwaysAsk: requireAlwaysAsk,
  )).outcome;

  Future<({OmpSendOutcome outcome, int writtenBytes})> writeTracked(
    String sessionId,
    String runId,
    String line, {
    bool urgent = false,
    String? answerId,
    String? checkSinceId,
    bool requireAlwaysAsk = false,
  }) async {
    final result = await ompWrite(
      shell,
      sessionId,
      runId,
      line,
      urgent: urgent,
      answerId: answerId,
      checkSinceId: checkSinceId,
      requireAlwaysAsk: requireAlwaysAsk,
    );
    final outcome = switch (result.exitCode) {
      0 => OmpSendOutcome.written,
      2 || 64 => OmpSendOutcome.rejected,
      3 => OmpSendOutcome.alreadyAnswered,
      4 || 8 => OmpSendOutcome.dead,
      10 => OmpSendOutcome.stale,
      11 => OmpSendOutcome.approvalMismatch,
      12 => OmpSendOutcome.checkUnverifiable,
      _ => OmpSendOutcome.uncertain,
    };
    final reported = outcome == OmpSendOutcome.written
        ? int.tryParse(result.stdoutText.trim())
        : null;
    final writtenBytes =
        reported ??
        (outcome == OmpSendOutcome.written ? utf8.encode(line).length + 1 : 0);
    return (outcome: outcome, writtenBytes: writtenBytes);
  }

  Future<OmpJournal> journal(
    String sessionId,
    String runId, {
    int inOffset = 0,
    int outOffset = 0,
    int offOffset = 0,
  }) async {
    final result = await shell.run(ompJournalScript, [
      sessionId,
      runId,
      '$inOffset',
      '$outOffset',
      '$offOffset',
    ], timeout: const Duration(seconds: 30));
    if (result.exitCode != 0) throw OmpRunException('journal', result.exitCode);
    final parsed = decodeRunJournal(
      result.stdout,
      input: inOffset,
      output: outOffset,
      index: offOffset,
    );
    final runs = await status(sessionId, runId);
    return (
      input: parsed.input,
      output: parsed.output,
      index: parsed.index,
      base: parsed.base,
      alive: runs.any((r) => r.alive),
      lines: parsed.lines,
    );
  }

  Future<HostShellProcess> follow(
    String sessionId,
    String runId,
    int outOffset,
  ) => shell.start(ompFollowScript, [sessionId, runId, '$outOffset']);

  Future<bool> stop(
    String sessionId,
    String runId, {
    int? inSize,
    int? outSize,
  }) async {
    final result = await shell.run(ompStopScript, [
      sessionId,
      runId,
      if (inSize != null && outSize != null) ...['$inSize', '$outSize'],
    ], timeout: const Duration(seconds: 25));
    if (result.exitCode == 6) return false;
    if (result.exitCode != 0 && result.exitCode != 4) {
      throw OmpRunException('stop', result.exitCode);
    }
    return result.exitCode == 0;
  }

  Future<void> prune({int retentionDays = 14}) async {
    await shell.run(ompPruneScript, [
      '$retentionDays',
    ], timeout: const Duration(seconds: 30));
  }
}
