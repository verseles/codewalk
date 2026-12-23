import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/foundation.dart';

import 'session_tool_details_dialog.dart';

/// One deduplicated shell row for the unified capsule pop-in.
///
/// Merges live harness-observed [ShellWork] with its matching timeline twin
/// (`ShellRun` or `ToolKind.shell` [ToolCall]) by canonical opaque `shellId`
/// so a running shell appears in Active only and never duplicates into
/// Completed.
final class CapsuleShellEntry {
  const CapsuleShellEntry({
    required this.key,
    required this.command,
    required this.isRunning,
    this.isUnconfirmed = false,
    this.shellId,
    this.shellWork,
    this.timelineItem,
    this.status,
    this.exitCode,
    this.exitToken,
    this.startedAt,
    this.completedAt,
  });

  final String key;
  final String command;
  final bool isRunning;

  /// True when the shell outcome is unrecognized/unconfirmed and must remain
  /// in Active with an unconfirmed status instead of being labeled Done.
  final bool isUnconfirmed;
  final String? shellId;
  final ShellWork? shellWork;
  final TimelineItem? timelineItem;
  final ShellStatus? status;
  final int? exitCode;
  final String? exitToken;
  final DateTime? startedAt;
  final DateTime? completedAt;

  /// Active tab includes both confirmed running shells and unconfirmed outcomes.
  bool get isActiveTab => isRunning || isUnconfirmed;

  bool get isFailed =>
      status == ShellStatus.timeout ||
      status == ShellStatus.killed ||
      (exitCode != null && exitCode != 0) ||
      (timelineItem != null && toolFailed(timelineItem!));
}

String? _timelineShellId(TimelineItem item) => switch (item) {
  ToolCall(:final runFacts) => runFacts?.shellId,
  ShellRun(:final shellId) => shellId,
  Notice(:final shellReport?) => shellReport.shellId,
  _ => null,
};

/// The redacted command of each item or live shell. Both are immutable, and
/// the entries are read again on every update of a conversation (#658).
final _redacted = Expando<String>();

String _redact(Object owner, String command) =>
    _redacted[owner] ??= redactCredentialText(command).trim();

String _timelineShellCommand(TimelineItem item) => switch (item) {
  ShellRun(:final command) => _redact(item, command),
  Notice(:final shellReport?) =>
    shellReport.command == null ? '' : _redact(item, shellReport.command!),
  ToolCall(:final input) => () {
    final map = input?.value;
    if (map is Map && map['command'] is String) {
      return _redact(item, map['command'] as String);
    }
    return '';
  }(),
  _ => '',
};

ShellStatus? _shellReportStatus(ShellReport report) {
  if (report.timedOut) return ShellStatus.timeout;
  if (report.killed || report.outcome == OutcomeKind.interrupted) {
    return ShellStatus.killed;
  }
  if (report.outcome == OutcomeKind.succeeded ||
      report.outcome == OutcomeKind.failed ||
      report.exitCode != null ||
      report.exitToken != null) {
    return ShellStatus.exited;
  }
  return null;
}

/// The timeline items [sessionShellEntries] reads (shell runs, shell tool
/// calls and shell report notices, oldest first), so a session records its
/// shells again only when one of them changes.
List<TimelineItem> sessionShellTimelineItems(List<TimelineItem> timeline) => [
  for (final item in timeline)
    if (item is ShellRun ||
        item is ToolCall && item.kind.known == ToolKind.shell ||
        item is Notice && item.shellReport != null)
      item,
];

/// Projects deduplicated shell entries for [state].
///
/// When [canObserveShells] is false, live [SessionState.shells] observations
/// and active/running timeline shell rows are omitted so harnesses without
/// `shell.observe` never surface live shell counts, timers, Stop controls, or
/// output paging; completed timeline shell records remain inspectable via
/// [showToolDetailsDialog].
///
/// When [canObserveShells] is true:
/// - If [state.shellsObserved] is false (initial `/api/shell` failed or has not
///   settled yet), settled background shell `ToolCall`s with running status
///   remain unconfirmed in Active instead of being inferred as Done.
/// - Once [state.shellsObserved] is true, settled background shell `ToolCall`s
///   whose `shellId` is absent from [SessionState.shells] move to Completed
///   without fabricating a clean Done outcome when no exit code is reported.
/// - Any shell ID in [confirmedRemovedShellIds] (previously observed live and
///   subsequently stopped/deleted) is immediately suppressed from Active even
///   if its timeline `ToolCall` is momentarily still streaming.
List<CapsuleShellEntry> sessionShellEntries(
  SessionState? state, {
  required bool canObserveShells,
  Set<String> confirmedRemovedShellIds = const {},
}) {
  if (state == null) return const [];
  final byKey = <String, CapsuleShellEntry>{};
  final order = <String>[];
  final liveById = canObserveShells
      ? {for (final shell in state.shells) shell.id: shell}
      : const <String, ShellWork>{};

  void put(String key, CapsuleShellEntry entry) {
    if (!byKey.containsKey(key)) order.add(key);
    byKey[key] = entry;
  }

  // First scan timeline shells (oldest to newest; newer updates same key).
  for (final item in state.timeline) {
    final isShellRun = item is ShellRun && item.shellStatus != null;
    final isShellTool = item is ToolCall && item.kind.known == ToolKind.shell;
    if (!isShellRun && !isShellTool) continue;
    final shellId = _timelineShellId(item);
    final key = shellId ?? item.id.value;
    final command = _timelineShellCommand(item);
    final rawRunning = toolProgress(item) == ToolProgress.running;
    final itemStreaming =
        item.status.known == ItemStatus.pending ||
        item.status.known == ItemStatus.streaming;
    final unknownShellRun = item is ShellRun && item.shellStatus?.known == null;
    // A user shell's own reported times, so its five seconds are measured
    // from them rather than from when an update arrived.
    final (startedAt, completedAt) = item is ShellRun
        ? (item.startedAt, item.completedAt)
        : (null, null);

    if (!canObserveShells) {
      // Without `shell.observe`, omit active/running timeline shell rows so
      // they never inflate active counts or mimic live observation.
      if (rawRunning || itemStreaming) continue;
      final status = switch (item) {
        ShellRun(:final shellStatus) => shellStatus?.known,
        ToolCall(:final runFacts) =>
          runFacts?.shellStatus?.known ?? ShellStatus.exited,
        _ => ShellStatus.exited,
      };
      final exitCode = switch (item) {
        ShellRun(:final exitCode) => exitCode,
        ToolCall(:final runFacts) => runFacts?.exitCode,
        _ => null,
      };
      final exitToken = switch (item) {
        ShellRun(:final exitToken) => exitToken,
        ToolCall(:final runFacts) => runFacts?.exitToken,
        _ => null,
      };
      put(
        key,
        CapsuleShellEntry(
          key: key,
          command: command,
          isRunning: false,
          isUnconfirmed: unknownShellRun,
          shellId: shellId,
          timelineItem: item,
          status: status == ShellStatus.running ? null : status,
          exitCode: exitCode,
          exitToken: exitToken,
          startedAt: completedAt != null || unknownShellRun ? startedAt : null,
          completedAt: completedAt,
        ),
      );
      continue;
    }

    final liveTwin = shellId == null ? null : liveById[shellId];
    final confirmedRemoved =
        liveTwin == null &&
        shellId != null &&
        confirmedRemovedShellIds.contains(shellId);
    final bool isRunning;
    final bool isUnconfirmed;
    if (liveTwin != null) {
      isRunning = liveTwin.isRunning;
      isUnconfirmed = liveTwin.status.known == null;
    } else if (confirmedRemoved) {
      isRunning = false;
      isUnconfirmed = false;
    } else if (unknownShellRun) {
      isRunning = false;
      isUnconfirmed = true;
    } else if (rawRunning && itemStreaming) {
      isRunning = true;
      isUnconfirmed = false;
    } else if (rawRunning && !state.shellsObserved) {
      // Shell observation has not succeeded yet: keep settled running-flagged
      // background shells unconfirmed rather than inferring completion.
      isRunning = false;
      isUnconfirmed = true;
    } else {
      isRunning = false;
      isUnconfirmed = false;
    }
    final rawStatus = switch (item) {
      ShellRun(:final shellStatus) => shellStatus?.known,
      ToolCall(:final runFacts) =>
        runFacts?.shellStatus?.known ??
            (isRunning ? ShellStatus.running : ShellStatus.exited),
      _ => null,
    };
    final effectiveStatus = !isRunning && rawStatus == ShellStatus.running
        ? null
        : rawStatus;
    final exitCode = switch (item) {
      ShellRun(:final exitCode) => exitCode,
      ToolCall(:final runFacts) => runFacts?.exitCode,
      _ => null,
    };
    final exitToken = switch (item) {
      ShellRun(:final exitToken) => exitToken,
      ToolCall(:final runFacts) => runFacts?.exitToken,
      _ => null,
    };
    put(
      key,
      CapsuleShellEntry(
        key: key,
        command: command,
        isRunning: isRunning,
        isUnconfirmed: isUnconfirmed,
        shellId: shellId,
        timelineItem: item,
        status: effectiveStatus,
        exitCode: exitCode,
        exitToken: exitToken,
        // A start alone tells an ended shell's run no length: it keeps the
        // fallback of a shell with no times rather than ending now.
        startedAt: isRunning || isUnconfirmed || completedAt != null
            ? startedAt
            : null,
        completedAt: isRunning ? null : completedAt,
      ),
    );
  }

  // Overlay completed background shell report notices so backgrounded tool
  // calls acquire their terminal outcome/output and detached reports stay
  // inspectable when their launch call is outside the resident window.
  for (final item in state.timeline) {
    if (item is! Notice || item.shellReport == null) continue;
    final report = item.shellReport!;
    final shellId = report.shellId;
    final key = shellId ?? item.id.value;
    final prior = byKey[key];
    if (prior?.timelineItem is ShellRun) continue;
    final reportCommand = _timelineShellCommand(item);
    final command = (prior?.command.isNotEmpty ?? false)
        ? prior!.command
        : reportCommand;
    final status = _shellReportStatus(report) ?? prior?.status;
    put(
      key,
      CapsuleShellEntry(
        key: key,
        command: command,
        isRunning: false,
        isUnconfirmed: false,
        shellId: shellId ?? prior?.shellId,
        timelineItem: item,
        status: status,
        exitCode: report.exitCode ?? prior?.exitCode,
        exitToken: report.exitToken ?? prior?.exitToken,
      ),
    );
  }

  // Overlay live harness-observed shells only when `shell.observe` is active.
  if (canObserveShells) {
    for (final shell in state.shells) {
      final prior = byKey[shell.id];
      final twin = prior?.timelineItem;
      final command = shell.command.trim().isNotEmpty
          ? _redact(shell, shell.command)
          : (twin != null ? _timelineShellCommand(twin) : '');
      final knownStatus = shell.status.known;
      // A reported end is final, whether its run, its tool call or its
      // report tells it: a live record that still says running or unknown
      // for the same shell lags behind it, and a run's own start and end
      // measure it even once that record catches up.
      final run = twin is ShellRun ? twin : null;
      final twinStatus = switch (twin) {
        ShellRun(:final shellStatus) => shellStatus?.known,
        ToolCall(:final runFacts) => runFacts?.shellStatus?.known,
        Notice(:final shellReport?) => _shellReportStatus(shellReport),
        _ => null,
      };
      final runEnded = twinStatus != null && twinStatus != ShellStatus.running;
      final lags =
          runEnded &&
          (knownStatus == null || knownStatus == ShellStatus.running);
      final runTimes = runEnded
          ? switch (run) {
              ShellRun(:final startedAt?, :final completedAt?) => (
                startedAt,
                completedAt,
              ),
              _ => null,
            }
          : null;
      final running = shell.isRunning && !lags;
      final unconfirmed = knownStatus == null && !lags;
      final completedAt =
          runTimes?.$2 ??
          (lags
              ? null
              : shell.completedAt ??
                    (shell.isRunning ? null : prior?.completedAt));
      final startedAt = runTimes?.$1 ?? shell.startedAt ?? prior?.startedAt;
      put(
        shell.id,
        CapsuleShellEntry(
          key: shell.id,
          command: command,
          isRunning: running,
          isUnconfirmed: unconfirmed,
          shellId: shell.id,
          shellWork: shell,
          timelineItem: twin,
          status: lags ? prior?.status : knownStatus,
          exitCode: shell.exitCode ?? prior?.exitCode,
          exitToken: shell.exitToken ?? prior?.exitToken,
          // As for a timeline row, a start alone gives no length.
          startedAt: running || unconfirmed || completedAt != null
              ? startedAt
              : null,
          completedAt: completedAt,
        ),
      );
    }
  }

  return [for (final key in order) byKey[key]!];
}

/// How long a shell runs before the chip counts and shows it (#544), so
/// quick commands never make the count jump.
const shellShownAfter = Duration(seconds: 5);

/// When each shell of a session was seen to start and end, for one whose
/// own times are not known (#544): a shell that reports no start counts
/// from when it was first seen running (or unconfirmed), and a quick one
/// never shows, even once its live record gives way to a timeline row
/// without times, its shell id arrives late or it leaves a settled list
/// before its row ends. A shell that had ended before it was ever seen
/// running, as in history or after only an unconfirmed listing, shows. It
/// tells its listeners when a running shell reaches [shellShownAfter].
final class ShellSightings extends ChangeNotifier {
  // Sightings outlive a shell's absence from one update to the next (a
  // retry, a live record gone before its row ends); past this many, those
  // of shells no longer listed go, oldest first.
  static const _kept = 512;

  // Each name's start and end, and whether the start is only a guess from
  // an unconfirmed listing (never seen running).
  final _times = <String, (DateTime, DateTime?, bool)>{};

  // The names each shell was ever listed under, shared by all of them.
  final _links = <String, Set<String>>{};

  /// Joins [names] and every name already joined with any of them.
  void _link(List<String> names) {
    final joined = <String>{...names};
    for (final name in names) {
      joined.addAll(_links[name] ?? const {});
    }
    for (final name in joined) {
      _links[name] = joined;
    }
  }

  /// Every name [entry] is known by.
  Iterable<String> _names(CapsuleShellEntry entry) => {
    for (final key in _keys(entry)) ...(_links[key] ?? {key}),
  };
  Timer? _timer;
  DateTime? _timerAt;
  bool _disposed = false;

  /// Whether [state]'s shells are known well enough that one missing from
  /// them has ended: read, and with the server's shell list read where it
  /// is observed.
  static bool settledFor(SessionState? state, {required bool observed}) =>
      state != null && (!observed || state.shellsObserved);

  /// The shells of [entries], all the session's, that ran long enough by
  /// [now] to show. Only a [settled] list ends the shells it no longer
  /// holds.
  List<CapsuleShellEntry> shown(
    List<CapsuleShellEntry> entries,
    DateTime now, {
    bool settled = true,
  }) {
    final listed = <String>{};
    final shown = [
      for (final entry in entries)
        if (_shown(entry, now, listed)) entry,
    ];
    // A shell seen running that is gone from a settled list ended then; a
    // list being read again tells nothing, and a name gone while another
    // name of the same shell is listed ends nothing either.
    if (settled) {
      for (final MapEntry(:key, :value) in _times.entries.toList()) {
        if (value.$2 != null || listed.contains(key)) continue;
        if (_links[key]?.any(listed.contains) ?? false) continue;
        _times[key] = (value.$1, now, value.$3);
      }
    }
    if (_times.length > _kept) {
      for (final key in _times.keys.toList()) {
        if (_times.length <= _kept) break;
        if (!listed.contains(key)) {
          _times.remove(key);
          _links.remove(key);
        }
      }
    }
    _arm(entries, now);
    return shown;
  }

  // The names a shell goes by: its entry's, and its timeline row's, which
  // stays when its shell id arrives later.
  static List<String> _keys(CapsuleShellEntry entry) => [
    entry.key,
    if (entry.timelineItem case final item?) 'item:${item.id.value}',
  ];

  static bool _active(CapsuleShellEntry entry) =>
      entry.isRunning || entry.isUnconfirmed;

  /// The earliest start any name of [entry] was seen with, an end seen
  /// with it, and whether that start is only a guess.
  (DateTime, DateTime?, bool)? _seen(CapsuleShellEntry entry) {
    (DateTime, DateTime?, bool)? seen;
    for (final key in _names(entry)) {
      final times = _times[key];
      if (times == null) continue;
      if (seen == null || times.$1.isBefore(seen.$1)) {
        seen = (times.$1, times.$2 ?? seen?.$2, times.$3 && (seen?.$3 ?? true));
      } else {
        seen = (seen.$1, seen.$2 ?? times.$2, seen.$3 && times.$3);
      }
    }
    return seen;
  }

  /// When [entry] started and ended, as its harness reported or else as it
  /// was seen, to list the pop-in newest first (#580).
  (DateTime?, DateTime?) timesOf(CapsuleShellEntry entry) {
    final seen = _seen(entry);
    return (entry.startedAt ?? seen?.$1, entry.completedAt ?? seen?.$2);
  }

  bool _shown(CapsuleShellEntry entry, DateTime now, Set<String> listed) {
    final seen = _seen(entry);
    // An unconfirmed listing only guesses a start; a shell never seen
    // running that turns out ended is history, and shows.
    final guess = entry.startedAt == null && (seen?.$3 ?? !entry.isRunning);
    final start = entry.startedAt ?? seen?.$1 ?? (_active(entry) ? now : null);
    if (start == null) return true;
    final end = _active(entry) ? null : entry.completedAt ?? seen?.$2 ?? now;
    _link(_keys(entry));
    for (final key in _names(entry)) {
      // Rewritten as the newest, so a listed shell is the last to go.
      _times
        ..remove(key)
        ..[key] = (start, end, guess && !entry.isRunning);
      listed.add(key);
    }
    if (end != null && guess && !entry.isRunning) return true;
    return (end ?? now).difference(start) >= shellShownAfter;
  }

  /// Tells the listeners when the next active shell of [entries] reaches
  /// [shellShownAfter].
  void _arm(List<CapsuleShellEntry> entries, DateTime now) {
    DateTime? next;
    for (final entry in entries) {
      if (!_active(entry)) continue;
      final started = entry.startedAt ?? _seen(entry)?.$1;
      if (started == null) continue;
      final at = started.add(shellShownAfter);
      if (!at.isAfter(now)) continue;
      if (next == null || at.isBefore(next)) next = at;
    }
    if (next == null) {
      // Nothing left to wait for.
      _timer?.cancel();
      _timer = null;
      _timerAt = null;
      return;
    }
    final pending = _timerAt;
    if (_disposed || (pending != null && !next.isBefore(pending))) return;
    _timer?.cancel();
    _timerAt = next;
    _timer = Timer(next.difference(now), () {
      _timer = null;
      _timerAt = null;
      if (!_disposed) notifyListeners();
    });
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    super.dispose();
  }
}

/// [items] newest first by [at] (#580): those with a time first, the
/// latest on top, then those without; ties and the rest in the reverse of
/// their order, which puts the latest listed on top.
List<T> newestFirst<T>(List<T> items, DateTime? Function(T item) at) {
  final keyed = [
    for (var i = 0; i < items.length; i++) (i, items[i], at(items[i])),
  ];
  keyed.sort((a, b) {
    final (ai, _, aAt) = a;
    final (bi, _, bAt) = b;
    if (aAt != null && bAt != null) {
      final byTime = bAt.compareTo(aAt);
      if (byTime != 0) return byTime;
    } else if (aAt != null) {
      return -1;
    } else if (bAt != null) {
      return 1;
    }
    return bi.compareTo(ai);
  });
  return [for (final (_, item, _) in keyed) item];
}
