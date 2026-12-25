import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';

import 'claude_fork_scripts.dart';
import 'claude_images.dart';
import 'claude_runs.dart';
import 'claude_session_core.dart';
import 'claude_transcript_parser.dart';

/// Where a conversation is resumed so that a prompt and what follows it are
/// left out (#724).
final class ClaudeCutPoint {
  const ClaudeCutPoint({
    required this.boundary,
    required this.resumeAt,
    required this.dropped,
  });

  /// The prompt that goes, with all after it.
  final ItemId boundary;

  /// The transcript entry the conversation goes on from.
  final String resumeAt;

  /// The prompts that go.
  final List<ItemId> dropped;
}

/// A cut the next prompt makes. Claude Code writes nothing until then, and
/// keeps the dropped branch in the transcript, off the conversation.
final class ClaudeCut {
  ClaudeCut(this.point, this.anchor);
  final ClaudeCutPoint point;
  MessageAnchor anchor;

  /// The run started with the cut, which has not got the prompt yet.
  String? runId;

  /// Whether the dropped messages already left the resident timeline.
  bool gone = false;
}

/// The cut before the prompt [boundary] of the conversation in [transcript],
/// or null when there is nothing before it, or when the conversation was
/// compacted since: Claude Code only resumes at what it still reads.
ClaudeCutPoint? claudeCutPoint(
  List<int> transcript,
  ItemId boundary, {
  required HarnessRef harness,
  required String version,
}) {
  final chain = buildClaudeTranscriptChain(
    parseClaudeTranscriptLines(transcript).entries,
  );
  final at = chain.indexWhere(
    (entry) => entry.uuid == boundary.value && entry.type == 'user',
  );
  if (at < 1 ||
      chain.skip(at).any((entry) => entry.subtype == 'compact_boundary')) {
    return null;
  }
  for (final entry in chain.take(at).toList().reversed) {
    if (entry.subtype == 'compact_boundary') return null;
    if (entry.type != 'user' && entry.type != 'assistant') continue;
    return ClaudeCutPoint(
      boundary: boundary,
      resumeAt: entry.uuid,
      dropped: [
        for (final record in claudeTranscriptHistoryRecords(
          chain,
          harness: harness,
          version: version,
          selectedOffsets: {for (final entry in chain.skip(at)) entry.offset},
          rememberImage: claudeImagePlaceholder,
        ))
          if (record.item is UserInput) record.item.id,
      ],
    );
  }
  return null;
}

/// Taking prompts back out of a conversation (#724).
mixin ClaudeSessionCuts {
  ClaudeRuns get runs;
  HarnessRef get harness;
  String get version;
  SessionStore get store;
  Map<SessionRef, ClaudeWatch> get watches;
  EventMeta meta(SessionRef ref, String nativeType);
  void reduceEvent(SessionRef ref, SessionEvent event);
  void mark(SessionRef ref);
  Future<void> refresh(SessionRef ref, {bool replace = false});
  Future<bool> stopForRelaunch(
    SessionRef ref,
    ClaudeWatch watch,
    ClaudeRun run, {
    int? expectedInSize,
  });

  /// The cuts waiting for a prompt. The owner may keep them longer than this.
  Map<SessionRef, ClaudeCut> cuts = {};

  /// How many prompts of each conversation are on their way to its run.
  final _sends = <SessionRef, int>{};

  /// Whether a prompt is on its way: what it goes on from must not change.
  bool isSending(SessionRef ref) => _sends.containsKey(ref);

  /// The change of a cut under way: a prompt waits for it, and it never begins
  /// while a prompt is on its way.
  final _changing = <SessionRef, Future<void>>{};

  Future<bool> _change(SessionRef ref, Future<bool> Function() work) async {
    if (isSending(ref) || _changing.containsKey(ref)) return false;
    final done = Completer<void>();
    _changing[ref] = done.future;
    try {
      return await work();
    } finally {
      _changing.remove(ref);
      done.complete();
    }
  }

  /// The prompts of the conversation when it was found to have gone on, until
  /// the send that found it takes them.
  final _moved = <SessionRef, Set<String>>{};
  Set<String>? takeMoved(SessionRef ref) => _moved.remove(ref);

  Future<T> whileSending<T>(SessionRef ref, Future<T> Function() send) async {
    while (_changing[ref] != null) {
      await _changing[ref];
    }
    _sends[ref] = (_sends[ref] ?? 0) + 1;
    try {
      return await send();
    } finally {
      final left = _sends[ref]! - 1;
      left == 0 ? _sends.remove(ref) : _sends[ref] = left;
    }
  }

  /// The cut before [boundary], or null when there is none. Throws when the
  /// conversation could not be read, which says nothing of it.
  Future<ClaudeCutPoint?> findCut(SessionRef ref, ItemId boundary) async =>
      _pointIn(await _transcript(ref), boundary);

  Future<List<int>> _transcript(SessionRef ref) async {
    final read = await runs.shell.run(claudeForkReadScript, [ref.nativeId]);
    if (read.exitCode != 0) {
      throw ClaudeRunException(
        'the conversation could not be read',
        exitCode: read.exitCode,
      );
    }
    return read.stdout;
  }

  ClaudeCutPoint? _pointIn(List<int> transcript, ItemId boundary) =>
      claudeCutPoint(transcript, boundary, harness: harness, version: version);

  /// Leaves [point] to the next prompt; false when it is not on the screen.
  Future<bool> stageCut(SessionRef ref, ClaudeCutPoint point) =>
      _change(ref, () => _stage(ref, point));

  Future<bool> _stage(SessionRef ref, ClaudeCutPoint point) async {
    if (!await _freeRun(ref)) return false;
    final gone = cuts[ref]?.gone ?? false;
    if (gone) await refresh(ref);
    final anchor = store
        .peek(ref)
        ?.timeline
        .where((item) => item.id == point.boundary)
        .firstOrNull
        ?.meta
        .anchor;
    if (anchor == null || !watches.containsKey(ref)) return false;
    cuts[ref] = ClaudeCut(point, anchor);
    showCut(ref);
    mark(ref);
    return true;
  }

  /// Takes the cut back: the conversation is whole again. False when it could
  /// not, and the cut stays.
  Future<bool> dropCut(SessionRef ref) => _change(ref, () async {
    if (!await _freeRun(ref)) return false;
    final cut = cuts[ref];
    if (cut != null) await _forget(ref, cut);
    return true;
  });

  Future<void> _forget(SessionRef ref, ClaudeCut cut) async {
    cuts.remove(ref);
    showCut(ref);
    mark(ref);
    if (cut.gone) await refresh(ref);
  }

  /// Ends the run that started with the cut of [ref] and got no prompt: it
  /// knows nothing of what was cut, and its log never says that it is idle.
  Future<bool> _freeRun(SessionRef ref) async {
    final watch = watches[ref];
    final run = watch?.run;
    if (run == null || cuts[ref]?.runId != run.runId) return true;
    return stopForRelaunch(ref, watch!, run);
  }

  /// Tells the state of [ref] about its cut, or that there is none anymore.
  void showCut(SessionRef ref) {
    final cut = cuts[ref];
    final shown = store.peek(ref)?.revert;
    if (store.peek(ref) == null || cut == null && shown == null) return;
    // A conversation read again may place its messages elsewhere.
    final now = store.peek(ref)!.item(cut?.point.boundary ?? const ItemId('-'));
    if (now?.meta.anchor case final anchor?) cut!.anchor = anchor;
    reduceEvent(
      ref,
      RevertChanged(
        meta: meta(ref, 'revert'),
        state: cut == null
            ? const RevertState(kind: OpenValue.known(RevertKind.none))
            : RevertState(
                kind: const OpenValue.known(RevertKind.staged),
                boundary: cut.point.boundary,
                anchor: cut.anchor,
              ),
      ),
    );
  }

  /// Whether [run] still has what the cut of [ref] takes out.
  bool cutOwed(SessionRef ref, ClaudeRun run) =>
      cuts[ref] != null && cuts[ref]!.runId != run.runId;

  /// Where the next run of [ref] resumes. The conversation is read again: one
  /// that went on meanwhile, here or elsewhere, is never cut.
  Future<String?> resumePoint(SessionRef ref, ClaudeWatch watch) async {
    final cut = cuts[ref];
    if (cut == null) return null;
    final List<int> transcript;
    try {
      transcript = await _transcript(ref);
    } on Object {
      watch.launchRefusal = 'conversationUnread';
      rethrow;
    }
    final now = _pointIn(transcript, cut.point.boundary);
    if (identical(cuts[ref], cut) &&
        now != null &&
        now.resumeAt == cut.point.resumeAt &&
        now.dropped.join('\n') == cut.point.dropped.join('\n')) {
      return now.resumeAt;
    }
    _moved[ref] = {
      for (final entry in parseClaudeTranscriptLines(transcript).entries)
        if (entry.type == 'user') entry.uuid,
    };
    await _forget(ref, cut);
    throw const ClaudeRunException('the conversation went on');
  }

  void noteCutRun(SessionRef ref, ClaudeRun run) =>
      cuts[ref]?.runId = run.runId;

  /// Before the prompt that makes the cut goes to the run that has it.
  ClaudeCut? beginCut(SessionRef ref) {
    final cut = cuts[ref];
    if (cut == null) return null;
    final boundary = cut.point.boundary;
    if (store.peek(ref)?.timeline.any((item) => item.id == boundary) ?? false) {
      reduceEvent(
        ref,
        ItemsRemoved(meta: meta(ref, 'revert.commit'), fromItemId: boundary),
      );
      cut.gone = true;
    }
    return cut;
  }

  /// A prompt that shows in the run that has the cut made it, whatever its
  /// sender heard.
  void noteArrived(SessionRef ref, SessionEvent event) {
    final cut = cuts[ref];
    if (cut != null &&
        cut.gone &&
        event is ItemUpserted &&
        event.item is UserInput &&
        watches[ref]?.run?.runId == cut.runId) {
      endCut(ref, cut);
    }
  }

  /// The prompt reached the run: the cut is made.
  void endCut(SessionRef ref, ClaudeCut? cut) {
    if (cut == null || !identical(cuts[ref], cut)) return;
    cuts.remove(ref);
    showCut(ref);
    mark(ref);
  }
}
