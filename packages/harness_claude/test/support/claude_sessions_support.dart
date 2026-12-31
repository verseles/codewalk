import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:harness_claude/harness_claude.dart';

import 'claude_harness.dart';

const sessionHost = HostId('host');
const sessionHarness = HarnessInstanceId('claude');
const sessionHarnessRef = HarnessRef(sessionHost, sessionHarness);

TestHarness makeSessionsHarness(
  ({String name, String path}) shell, {
  Map<String, String> extraEnv = const {},
  String? projectName,
}) {
  final harness = TestHarness.create(
    shell,
    extraEnv: {'CODEWALK_CLAUDE_WATCHDOG_INTERVAL': '0.1', ...extraEnv},
    projectName: projectName,
  );
  return harness;
}

ClaudeRuns sessionsRuns(
  TestHarness harness, {
  Map<String, String> extraEnv = const {},
}) => ClaudeRuns(
  shell: LocalClaudeShell(
    sh: harness.shellInfo.path,
    environment: {
      ...harness.env,
      'CODEWALK_CLAUDE_WATCHDOG_INTERVAL': '0.1',
      ...extraEnv,
    },
  ),
  stateRoot: harness.stateRoot,
);

/// The ownership and run checks, and the idle sweep, tick only with
/// [startTimers], for the tests about what a tick finds. At these intervals
/// each session runs shell scripts without a pause, and on a loaded host they
/// take the time the test's own steps need (#642).
ClaudeSessions makeSessions(
  TestHarness harness,
  ClaudeHistoryPages history, {
  Map<String, String> extraEnv = const {},
  ClaudeRuns? runs,
  ClaudeRememberImage? rememberImage,
  Future<String?> Function(String directory)? resolveLaunchDirectory,
  String version = '2.1.350',
  int maxSessions = 64,
  DateTime Function()? now,
  Duration stopRequestTimeout = const Duration(milliseconds: 500),
  Duration controlAnswerTimeout = const Duration(seconds: 4),
  Duration attachRetryDelay = const Duration(milliseconds: 20),
  Duration uncertainRetryDelay = const Duration(milliseconds: 20),
  Duration idleUnwatchedLimit = const Duration(hours: 2),
  Duration idleSweepInterval = const Duration(minutes: 10),
  int rotateOutBytes = 64 * 1024 * 1024,
  Duration ownershipInterval = const Duration(milliseconds: 100),
  Duration runCheckInterval = const Duration(milliseconds: 100),
  bool startTimers = false,
  bool Function(SessionRef ref)? skipPermissions,
  void Function(RateLimitEvent event)? onLimits,
}) => ClaudeSessions(
  runs: runs ?? sessionsRuns(harness, extraEnv: extraEnv),
  harness: sessionHarnessRef,
  history: history,
  claudePath: harness.claudePath,
  resolveLaunchDirectory: resolveLaunchDirectory,
  rememberImage: rememberImage,
  version: version,
  maxSessions: maxSessions,
  now: now,
  stopRequestTimeout: stopRequestTimeout,
  controlAnswerTimeout: controlAnswerTimeout,
  attachRetryDelay: attachRetryDelay,
  uncertainRetryDelay: uncertainRetryDelay,
  idleUnwatchedLimit: idleUnwatchedLimit,
  idleSweepInterval: idleSweepInterval,
  rotateOutBytes: rotateOutBytes,
  ownershipInterval: ownershipInterval,
  runCheckInterval: runCheckInterval,
  startTimers: startTimers,
  skipPermissions: skipPermissions,
  onLimits: onLimits,
);

SessionRef sessionRef(String nativeId) =>
    SessionRef(sessionHost, sessionHarness, nativeId);

ProjectRef projectRef(TestHarness harness) =>
    ProjectRef(sessionHost, harness.project.path);

final class FakeClaudeHistory implements ClaudeHistoryPages {
  final newestPages =
      <
        String,
        ({
          List<TimelineItem> items,
          String? olderCursor,
          SessionGoal? goal,
          String? title,
        })
      >{};
  final olderPages = <String, Map<String, ClaudeHistoryPage>>{};
  final newestCalls = <String>[];
  final olderCalls = <String>[];
  bool failNewest = false;

  /// Holds the next [newest] read until it completes.
  Completer<void>? holdNewest;

  void setNewest(
    String sessionId,
    List<TimelineItem> items, {
    String? olderCursor,
    SessionGoal? goal,
    String? title,
  }) {
    newestPages[sessionId] = (
      items: items,
      olderCursor: olderCursor,
      goal: goal,
      title: title,
    );
  }

  void setOlder(
    String sessionId,
    String cursor,
    List<TimelineItem> items, {
    String? olderCursor,
  }) {
    olderPages.putIfAbsent(sessionId, () => {})[cursor] = ClaudeHistoryPage(
      items: items,
      olderCursor: olderCursor == null ? null : HistoryCursor(olderCursor),
    );
  }

  @override
  Future<ClaudeHistoryPage?> newest(String sessionId) async {
    newestCalls.add(sessionId);
    final hold = holdNewest;
    holdNewest = null;
    await hold?.future;
    if (failNewest) throw StateError('history read failed');
    final page = newestPages[sessionId];
    if (page == null) return null;
    return ClaudeHistoryPage(
      items: page.items,
      olderCursor: page.olderCursor == null
          ? null
          : HistoryCursor(page.olderCursor!),
      goal: page.goal,
      title: page.title,
    );
  }

  @override
  Future<ClaudeHistoryPage> older(
    String sessionId,
    HistoryCursor cursor,
  ) async {
    olderCalls.add('$sessionId:${cursor.value}');
    final page = olderPages[sessionId]?.remove(cursor.value);
    return page ?? ClaudeHistoryPage(items: const []);
  }
}

Future<void> killAllRuns(TestHarness harness) async {
  try {
    final infos = await sessionsRuns(harness).listRuns();
    for (final info in infos) {
      final pid = info.meta?.pid;
      if (info.alive && pid != null) {
        try {
          Process.killPid(pid, ProcessSignal.sigkill);
        } on Object {
          // Already gone.
        }
      }
    }
  } on Object {
    // Best effort.
  }
  await Future<void>.delayed(const Duration(milliseconds: 150));
}

/// Canonical timeline items recovered from a run's `out.jsonl`, oldest first.
List<TimelineItem> historyItemsFromOut(Iterable<String> lines, SessionRef ref) {
  final reducer = ClaudeEvents(session: ref, version: '2.1.350');
  var seq = 0;
  final items = <String, TimelineItem>{};
  for (final line in lines) {
    if (line.trim().isEmpty) continue;
    final frame = ClaudeFrame.parse(line);
    if (frame is StreamDelta) continue;
    final events = reducer.project(
      frame,
      next: () => StreamPosition(
        id: 'history',
        epoch: 'history',
        seq: BigInt.from(++seq),
      ),
      receivedAt: DateTime.utc(2026, 1, 1),
    );
    for (final event in events) {
      if (event is ItemUpserted) items[event.item.id.value] = event.item;
    }
  }
  return items.values.toList();
}

Future<String> waitForStore(
  ClaudeSessions sessions,
  SessionRef ref,
  bool Function(SessionState state) condition, {
  Duration timeout = const Duration(seconds: 15),
  String reason = 'store state',
}) async {
  final deadline = DateTime.now().add(timeout);
  while (true) {
    final state = sessions.store.peek(ref);
    if (state != null && condition(state)) return 'ok';
    if (DateTime.now().isAfter(deadline)) {
      throw TimeoutException(
        'Timed out waiting for $reason; execution='
        '${state?.execution?.kind.value} timeline='
        '${state?.timeline.map((i) => i.runtimeType).toList()}',
      );
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

List<String> journalLines(ClaudeRun run) {
  final file = File('${run.runDir}/in.jsonl');
  if (!file.existsSync()) return const [];
  return file.readAsLinesSync();
}

List<String> _contextUsageLines(ClaudeRun run) => [
  for (final line in journalLines(run))
    if (line.contains('"subtype":"get_context_usage"')) line,
];

/// How many `get_context_usage` requests [run]'s journal holds.
int contextUsageRequests(ClaudeRun run) => _contextUsageLines(run).length;

/// How many `get_context_usage` requests follow the prompt [id] in [run]'s
/// journal; -1 when the prompt is not there.
int contextUsageRequestsAfter(ClaudeRun run, CommandId id) {
  final journal = journalLines(run);
  final uuid = claudeMessageUuid(id);
  final at = journal.indexWhere((line) => line.contains('"uuid":"$uuid"'));
  if (at < 0) return -1;
  return journal
      .skip(at + 1)
      .where((line) => line.contains('"subtype":"get_context_usage"'))
      .length;
}

/// Whether [run] asked for context usage and every request has its answer
/// in out.jsonl.
bool contextUsageAnswered(ClaudeRun run) {
  final asked = _contextUsageLines(run);
  if (asked.isEmpty) return false;
  final out = File('${run.runDir}/out.jsonl').readAsStringSync();
  return asked.every(
    (line) => out.contains(
      '"request_id":"${(jsonDecode(line) as Map)['request_id']}"',
    ),
  );
}

ClaudeRun? liveRunOf(ClaudeSessions sessions, SessionRef ref) =>
    sessions.liveRun(ref);

final class TrackingClaudeShell implements ClaudeShell {
  TrackingClaudeShell(this.inner);

  final ClaudeShell inner;
  final counts = <String, int>{};

  /// What was written to the runs, in the order asked.
  final lines = <String>[];
  final timeouts = <String, List<Duration?>>{};
  bool failAgents = false;
  bool failListRuns = false;
  bool timeoutAgents = false;
  String? agentsOverride;
  bool failAgentsBeforeLaunch = false;
  int launchCalls = 0;
  List<String>? launchArgs;
  int followStarts = 0;
  bool failStateOnce = false;
  Future<void> Function()? beforeListRuns;
  void Function(List<String> args)? beforeStop;

  /// One-shot gates: the next call of a script waits for its hook first.
  final beforeOnce = <String, Future<void> Function()>{};

  /// One-shot gates: the next call of a script has run, but returns only
  /// after its hook.
  final afterOnce = <String, Future<void> Function()>{};

  /// Calls that returned, per script.
  final finished = <String, int>{};

  @override
  Future<ClaudeProcess> start(String script, List<String> args) async {
    if (script == claudeFollowScript) followStarts++;
    await beforeOnce.remove(script)?.call();
    return inner.start(script, args);
  }

  @override
  Future<ClaudeShellResult> run(
    String script,
    List<String> args, {
    List<int>? stdin,
    Duration? timeout,
  }) async {
    counts[script] = (counts[script] ?? 0) + 1;
    timeouts.putIfAbsent(script, () => []).add(timeout);
    if (script == claudeWriteScript) lines.add(utf8.decode(stdin!));
    if (script == claudeLaunchScript) {
      launchCalls++;
      launchArgs = args;
    }
    if (script == claudeRunsScript && failListRuns) {
      throw StateError('runs failed');
    }
    if (script == claudeRunsScript) await beforeListRuns?.call();
    if (script == claudeAgentsScript) {
      if (failAgents || (failAgentsBeforeLaunch && launchCalls == 0)) {
        throw StateError('agents failed');
      }
      if (timeoutAgents) throw TimeoutException('agents timed out');
      final override = agentsOverride;
      if (override != null) {
        return ClaudeShellResult(
          exitCode: 0,
          stdout: utf8.encode(override),
          stderr: const [],
        );
      }
    }
    if (script == claudeStateScript && failStateOnce) {
      failStateOnce = false;
      throw StateError('state failed');
    }
    if (script == claudeStopScript && beforeStop != null) {
      beforeStop!(args);
    }
    await beforeOnce.remove(script)?.call();
    try {
      final after = afterOnce.remove(script);
      final result = await inner.run(
        script,
        args,
        stdin: stdin,
        timeout: timeout,
      );
      await after?.call();
      return result;
    } finally {
      finished[script] = (finished[script] ?? 0) + 1;
    }
  }
}

final class FlakyWriteShell implements ClaudeShell {
  FlakyWriteShell(
    this.inner, {
    required this.failFirstWrite,
    this.performWriteBeforeFailing = false,
    this.onWrite,
  });

  final ClaudeShell inner;
  bool failFirstWrite;
  final bool performWriteBeforeFailing;
  final void Function(String line)? onWrite;

  @override
  Future<ClaudeProcess> start(String script, List<String> args) =>
      inner.start(script, args);

  @override
  Future<ClaudeShellResult> run(
    String script,
    List<String> args, {
    List<int>? stdin,
    Duration? timeout,
  }) async {
    final text = utf8.decode(stdin ?? const [], allowMalformed: true);
    final isLineWrite =
        script == claudeWriteScript &&
        args.length >= 3 &&
        args[2] == 'line' &&
        text.startsWith('{"type":"user"');
    if (isLineWrite) {
      onWrite?.call(text);
      if (failFirstWrite) {
        failFirstWrite = false;
        if (performWriteBeforeFailing) {
          await inner.run(script, args, stdin: stdin, timeout: timeout);
        }
        throw StateError('channel dropped before exit code');
      }
    }
    return inner.run(script, args, stdin: stdin, timeout: timeout);
  }
}

String withSuffix(String value, String suffix) => '$value$suffix';
