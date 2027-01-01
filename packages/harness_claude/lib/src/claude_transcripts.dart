import 'dart:convert';
import 'dart:math' as math;

import 'package:codewalk_core/codewalk_core.dart';

import 'claude_history_pages.dart';
import 'claude_images.dart';
import 'claude_paths.dart';
import 'claude_scripts.dart';
import 'claude_shell.dart';
import 'claude_transcript_goal.dart';
import 'claude_transcript_parser.dart';
import 'claude_transcript_summary.dart';

/// A transcript read failed: the script refused the path or the shell failed.
final class ClaudeTranscriptException implements Exception {
  const ClaudeTranscriptException(this.message, {this.exitCode});

  final String message;
  final int? exitCode;

  @override
  String toString() =>
      'ClaudeTranscriptException($message${exitCode == null ? '' : ', exit $exitCode'})';
}

/// Reads Claude Code transcripts through the `sessions` and `read` scripts and
/// serves their history pages, newest first, with stable byte-offset cursors.
final class ClaudeTranscripts implements ClaudeHistoryPages {
  ClaudeTranscripts({
    required this.shell,
    required this.harness,
    required this.configRoot,
    required this.version,
    DateTime Function()? now,
    this.pageSize = claudeHistoryPageEntries,
    this.rememberImage,
  }) : _now = now ?? DateTime.now {
    if (!claudeIsAbsolute(configRoot)) {
      throw ArgumentError.value(configRoot, 'configRoot', 'Must be absolute');
    }
    if (pageSize <= 0) {
      throw ArgumentError.value(pageSize, 'pageSize', 'Must be positive');
    }
  }

  final ClaudeShell shell;
  final HarnessRef harness;

  /// The directory transcripts live under: `$CLAUDE_CONFIG_DIR` or
  /// `$HOME/.claude`, as the probe reports it.
  final String configRoot;
  final String version;
  final int pageSize;
  final ClaudeRememberImage? rememberImage;
  final DateTime Function() _now;

  Future<List<ClaudeTranscriptLite>> _listing(
    int limit, {
    DateTime? before,
    String? mode,
  }) async {
    final args = [configRoot, '$limit'];
    if (before != null || mode != null) {
      args.add(
        before == null ? '' : '${before.millisecondsSinceEpoch ~/ 1000}',
      );
    }
    if (mode != null) args.add(mode);
    Future<List<ClaudeTranscriptLite>> once() async {
      final result = await shell.run(claudeSessionsScript, args);
      if (result.exitCode != 0) {
        throw ClaudeTranscriptException(
          'sessions failed: ${result.stderrText.trim()}',
          exitCode: result.exitCode,
        );
      }
      return parseClaudeTranscriptsListing(result.stdout);
    }

    try {
      return await once();
    } on FormatException {
      // A transcript that changed while the page was framed made its declared
      // lengths stale; one fresh listing sees the settled files.
      return await once();
    }
  }

  /// Lists every transcript the `sessions` script reports.
  Future<List<ClaudeTranscriptLite>> list({int limit = 0, DateTime? before}) =>
      _listing(limit, before: before);

  /// The canonical summaries of all sessions under [configRoot].
  Future<List<SessionSummary>> summaries() async =>
      (await summaryPage(limit: 0)).rows;

  /// The project directories and recency of every transcript, reading only
  /// the start of each file and never its tail.
  Future<List<ClaudeTranscriptProject>> projects() async {
    final lites = await _listing(0, mode: 'projects');
    final result = <ClaudeTranscriptProject>[];
    for (final lite in lites) {
      final project = claudeTranscriptProject(lite);
      if (project != null) {
        result.add(project);
        continue;
      }
      if (!claudeTranscriptNeedsLargerHead(lite)) continue;
      final List<int> bytes;
      try {
        bytes = await _read(
          lite.path,
          0,
          math.min(lite.size, claudeTranscriptLiteBytes),
        );
      } on Object {
        continue;
      }
      final expanded = claudeTranscriptProject(
        ClaudeTranscriptLite(
          path: lite.path,
          size: lite.size,
          modifiedAt: lite.modifiedAt,
          head: utf8.decode(bytes, allowMalformed: true),
          tail: '',
        ),
      );
      if (expanded != null) result.add(expanded);
    }
    return result;
  }

  Future<
    ({
      List<SessionSummary> rows,
      List<ClaudeTranscriptProject> projects,
      int count,
      DateTime? oldest,
    })
  >
  summaryPage({required int limit, DateTime? before}) async {
    final readAt = _now();
    final result = <SessionSummary>[];
    final lites = await _listing(limit, before: before);
    for (final lite in lites) {
      final summary = claudeTranscriptSummary(
        lite,
        harness: harness,
        version: version,
        readAt: readAt,
      );
      if (summary != null) result.add(summary);
    }
    return (
      rows: result,
      projects: [for (final lite in lites) ?claudeTranscriptProject(lite)],
      count: lites.length,
      oldest: lites.lastOrNull?.modifiedAt,
    );
  }

  Future<({String path, int size})?> _locateKind(
    String sessionId,
    String kind,
  ) async {
    final result = await shell.run(claudeLocateScript, [
      configRoot,
      sessionId,
      kind,
    ]);
    if (result.exitCode == 4) return null;
    if (result.exitCode != 0) {
      throw ClaudeTranscriptException(
        'locate ${result.stderrText.trim()}',
        exitCode: result.exitCode,
      );
    }
    final decoded = jsonDecode(result.stdoutText.trim());
    if (decoded is! Map) return null;
    final path = decoded['path'];
    final size = decoded['size'];
    if (path is! String || size is! int) return null;
    return (path: path, size: size);
  }

  Future<({String path, int size})?> _locate(String sessionId) async {
    if (!isClaudeUuid(sessionId)) {
      // Subagent transcripts use short agent ids, not session UUIDs.
      if (!isClaudeToken(sessionId) || RegExp(r'^\.+$').hasMatch(sessionId)) {
        return null;
      }
      return _locateKind(sessionId, 'subagent');
    }
    final main = await _locateKind(sessionId, 'main');
    if (main != null) return main;
    return _locateKind(sessionId, 'subagent');
  }

  Future<List<int>> _read(String path, int offset, int length) async {
    if (length <= 0) return const [];
    final result = await shell.run(claudeReadScript, [
      configRoot,
      path,
      '$offset',
      '$length',
    ]);
    if (result.exitCode != 0) {
      throw ClaudeTranscriptException(
        'read ${result.stderrText.trim()}',
        exitCode: result.exitCode,
      );
    }
    return result.stdout;
  }

  @override
  Future<ClaudeHistoryPage?> newest(String sessionId) async {
    final located = await _locate(sessionId);
    if (located == null) return null;
    return _page(located.path, located.size, located.size, sessionId);
  }

  @override
  Future<ClaudeHistoryPage> older(
    String sessionId,
    HistoryCursor cursor,
  ) async {
    final end = int.tryParse(cursor.value);
    if (end == null || end < 0) {
      throw FormatException('Invalid Claude history cursor', cursor.value);
    }
    final located = await _locate(sessionId);
    if (located == null) return const ClaudeHistoryPage(items: []);
    final cut = end > located.size ? located.size : end;
    if (cut == 0) return const ClaudeHistoryPage(items: []);
    return _page(located.path, located.size, cut, sessionId);
  }

  Future<ClaudeHistoryPage> _page(
    String path,
    int size,
    int endOffset,
    String sessionId,
  ) async {
    if (size == 0 || endOffset == 0) {
      return const ClaudeHistoryPage(items: []);
    }
    final List<ClaudeTranscriptEntry> entries;
    final List<ClaudeTranscriptEntry> chain;
    final int skipped;
    final bool complete;
    final List<int> head;
    final List<int> tail;
    if (size <= claudeTranscriptWholeReadLimit) {
      final bytes = await _read(path, 0, size);
      final parsed = parseClaudeTranscriptLines(bytes, baseOffset: 0);
      entries = parsed.entries;
      chain = buildClaudeTranscriptChain(parsed.entries);
      skipped = parsed.skippedLines;
      complete = true;
      head = bytes.sublist(
        0,
        math.min(bytes.length, claudeTranscriptLiteBytes),
      );
      tail = bytes.sublist(
        math.max(0, bytes.length - claudeTranscriptLiteBytes),
      );
    } else {
      final loaded = await _readChunked(path, size, endOffset);
      entries = loaded.entries;
      chain = loaded.chain;
      skipped = loaded.skipped;
      complete = loaded.complete;
      head = endOffset == size
          ? await _read(path, 0, math.min(size, claudeTranscriptLiteBytes))
          : const [];
      tail = loaded.tail;
    }
    // Only the newest page describes the session as it is now.
    final newest = endOffset == size;
    final candidates = chain
        .where((entry) => entry.offset < endOffset)
        .toList();
    if (candidates.isEmpty) {
      return ClaudeHistoryPage(items: const [], skippedLines: skipped);
    }
    final start = candidates.length > pageSize
        ? candidates.length - pageSize
        : 0;
    final selected = candidates.sublist(start);
    final selectedOffsets = {for (final entry in selected) entry.offset};
    PlanSnapshot? plan;
    final records = claudeTranscriptHistoryRecords(
      chain,
      harness: harness,
      version: version,
      selectedOffsets: selectedOffsets,
      rememberImage: rememberImage,
      planOwner: complete
          ? SessionOwner(SessionRef(harness.host, harness.harness, sessionId))
          : null,
      onPlan: (snapshot) => plan = snapshot,
    );
    final byOffset = <int, List<TimelineItem>>{};
    for (final record in records) {
      byOffset.putIfAbsent(record.offset, () => []).add(record.item);
    }
    final items = <TimelineItem>[
      for (final entry in selected) ...?byOffset[entry.offset],
    ];
    final summary = newest ? _summary(path, size, head, tail) : null;
    return ClaudeHistoryPage(
      items: items,
      directory:
          summary?.info.project?.canonicalDirectory ??
          candidates.reversed
              .map((entry) => entry.json['cwd'])
              .whereType<String>()
              .where(claudeIsAbsolute)
              .map(claudeShownPath)
              .firstOrNull,
      olderCursor: start > 0 ? HistoryCursor('${selected.first.offset}') : null,
      skippedLines: skipped,
      plan: plan,
      goal: newest ? claudeTranscriptGoal(entries, chain) : null,
      title: summary?.info.title,
    );
  }

  /// Use the same title and initial project as the session list.
  SessionSummary? _summary(
    String path,
    int size,
    List<int> head,
    List<int> tail,
  ) {
    final readAt = _now();
    return claudeTranscriptSummary(
      ClaudeTranscriptLite(
        path: path,
        size: size,
        modifiedAt: readAt,
        head: utf8.decode(head, allowMalformed: true),
        tail: utf8.decode(tail, allowMalformed: true),
      ),
      harness: harness,
      version: version,
      readAt: readAt,
    );
  }

  /// Reads bytes backwards from [cut] (with a bounded lookahead past it so
  /// results pair with the page's calls) until the page at [cut] and its
  /// chain prefix are known. [complete] is false when the chain still does
  /// not reach its root and only the page cut was satisfied.
  Future<
    ({
      List<ClaudeTranscriptEntry> entries,
      List<ClaudeTranscriptEntry> chain,
      int skipped,
      bool complete,
      List<int> tail,
    })
  >
  _readChunked(String path, int size, int cut) async {
    const chunk = 256 * 1024;
    const lookahead = 256 * 1024;
    final end = cut + lookahead < size ? cut + lookahead : size;
    var rawStart = end;
    var raw = <int>[];
    while (true) {
      if (rawStart > 0) {
        final from = rawStart > chunk ? rawStart - chunk : 0;
        final bytes = await _read(path, from, rawStart - from);
        raw = [...bytes, ...raw];
        rawStart = from;
      }
      var parseFrom = 0;
      if (rawStart > 0) {
        final newline = raw.indexOf(0x0a);
        if (newline < 0) {
          // One line longer than a chunk: keep reading earlier bytes.
          continue;
        }
        parseFrom = newline + 1;
      }
      final parsed = parseClaudeTranscriptLines(
        raw.sublist(parseFrom),
        baseOffset: rawStart + parseFrom,
      );
      final byUuid = <String, ClaudeTranscriptEntry>{
        for (final entry in parsed.entries) entry.uuid: entry,
      };
      final chain = buildClaudeTranscriptChain(parsed.entries);
      final rootParent = chain.isEmpty
          ? null
          : claudeTranscriptChainParent(chain.first);
      final rootKnown =
          rawStart == 0 ||
          (chain.isNotEmpty &&
              (rootParent == null || byUuid.containsKey(rootParent)));
      final beforeCut = chain.where((entry) => entry.offset < cut).length;
      if (rootKnown || beforeCut > pageSize) {
        return (
          entries: parsed.entries,
          chain: chain,
          skipped: parsed.skippedLines,
          complete: rootKnown,
          tail: end == size
              ? raw.sublist(math.max(0, raw.length - claudeTranscriptLiteBytes))
              : const <int>[],
        );
      }
    }
  }
}
