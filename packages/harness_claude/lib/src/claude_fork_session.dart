import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';

import 'claude_events.dart';
import 'claude_fork.dart';
import 'claude_fork_transform.dart';
import 'claude_history_pages.dart';
import 'claude_images.dart';
import 'claude_runs.dart';
import 'claude_scripts.dart';
import 'claude_session_core.dart';
import 'claude_session_support.dart';
import 'claude_shell.dart';

/// Transcript-level forking of a Claude Code session without starting a run.
mixin ClaudeSessionFork {
  ClaudeRuns get runs;
  ClaudeHistoryPages get history;
  ClaudeRememberImage? get rememberImage;
  HarnessRef get harness;
  String get version;
  Map<SessionRef, ClaudeWatch> get watches;
  SessionStore get store;
  Map<String, String> get projectDirs;
  StreamController<ClaudeListChange> get lists;
  bool get closed;
  StreamPosition nextPosition();
  DateTime now();
  void mark(SessionRef ref);

  /// Copies [source]'s transcript into a new session with fresh UUIDs and
  /// [title], optionally only through the entry of [upTo]. No process starts;
  /// the copy's [selection] is stored for its next launch.
  Future<ClaudeCreateResult> fork(
    SessionRef source, {
    required String title,
    ItemId? upTo,
    String? directory,
    Selection? selection,
    CommandId? id,
  }) async {
    final commandId = id ?? CommandId(claudeNewId());
    if (closed) {
      return ClaudeCreateResult(
        ref: source,
        receipt: claudeUnavailable(commandId, source, 'session.fork', 'closed'),
      );
    }
    if (source.harnessRef != harness || !isClaudeUuid(source.nativeId)) {
      return ClaudeCreateResult(
        ref: source,
        receipt: claudeUnavailable(
          commandId,
          source,
          'session.fork',
          'sourceUnavailable',
        ),
      );
    }
    final cleanTitle = claudeForkNormalizeTitle(title);
    if (cleanTitle == null) {
      return ClaudeCreateResult(
        ref: source,
        receipt: claudeRejected(
          commandId,
          source,
          'invalidTitle',
          'The title is empty',
        ),
      );
    }
    final chosen = claudeNormalizeSelection(selection);
    final invalid = claudeValidateLaunchSelection(chosen);
    if (invalid != null) {
      return ClaudeCreateResult(
        ref: source,
        receipt: claudeRejected(commandId, source, 'invalidSelection', invalid),
      );
    }
    final hinted =
        directory ?? watches[source]?.directory ?? projectDirs[source.nativeId];
    if (hinted != null &&
        (!claudeIsAbsolute(hinted) || hinted.contains('\u0000'))) {
      return ClaudeCreateResult(
        ref: source,
        receipt: claudeUnavailable(
          commandId,
          source,
          'session.fork',
          'sourceUnavailable',
        ),
      );
    }
    final outcome = await claudeForkTranscriptFile(
      shell: runs.shell,
      harness: harness,
      version: version,
      sourceSessionId: source.nativeId,
      title: cleanTitle,
      directory: hinted,
      upTo: upTo,
      now: now(),
      newUuid: claudeNewId,
    );
    if (!outcome.ok) {
      if (outcome.code == 'sourceUnavailable') {
        return ClaudeCreateResult(
          ref: source,
          receipt: claudeUnavailable(
            commandId,
            source,
            'session.fork',
            'sourceUnavailable',
          ),
        );
      }
      return ClaudeCreateResult(
        ref: source,
        receipt: claudeRejected(
          commandId,
          source,
          outcome.code ?? 'forkFailed',
          outcome.message ?? 'The session could not be copied',
        ),
      );
    }
    final sessionId = outcome.sessionId!;
    final dir = hinted ?? outcome.sourceCwd;
    if (dir == null || !claudeIsAbsolute(dir) || dir.contains('\u0000')) {
      await claudeRemoveForkedTranscript(runs.shell, sessionId);
      await claudeRemoveForkedUploads(runs.shell, sessionId);
      return ClaudeCreateResult(
        ref: source,
        receipt: claudeUnavailable(
          commandId,
          source,
          'session.fork',
          'sourceUnavailable',
        ),
      );
    }
    final ref = SessionRef(harness.host, harness.harness, sessionId);
    var opened = false;
    Future<void> discardCopy() async {
      watches.remove(ref);
      if (opened) {
        try {
          store.close(ref);
        } on Object {
          // The store may already be closed.
        }
      }
      projectDirs.remove(sessionId);
      await claudeRemoveForkedTranscript(runs.shell, sessionId);
      await claudeRemoveForkedUploads(runs.shell, sessionId);
    }

    if (closed) {
      await discardCopy();
      return ClaudeCreateResult(
        ref: source,
        receipt: claudeUnavailable(commandId, source, 'session.fork', 'closed'),
      );
    }
    try {
      projectDirs[sessionId] = dir;
      final watch = ClaudeWatch(ref, dir)
        ..title = cleanTitle
        ..selection = chosen;
      watches[ref] = watch;
      store.open(ref);
      opened = true;
      final observedAt = now();
      final ownership = claudeOwnership(
        now: observedAt,
        external: null,
        ownLive: false,
        runId: null,
      );
      ClaudeHistoryPage? page;
      try {
        page = await history.newest(sessionId);
      } on Object {
        page = null;
      }
      if (closed) {
        await discardCopy();
        return ClaudeCreateResult(
          ref: source,
          receipt: claudeUnavailable(
            commandId,
            source,
            'session.fork',
            'closed',
          ),
        );
      }
      const generation = 'fork';
      final readStart = nextPosition();
      store.startHydration(ref, generation: generation, readStart: readStart);
      final boundary = SnapshotBoundary(
        owner: SessionOwner(ref),
        hydrationGeneration: generation,
        readStart: readStart,
        readStartedAt: observedAt,
        source: SourceProvenance(
          harness: harness,
          version: version,
          nativeType: 'fork',
        ),
        authority: const OpenValue.known(SnapshotAuthority.authoritative),
      );
      store.applySnapshot(
        ref,
        SessionSnapshot(
          ref: ref,
          hydrationGeneration: generation,
          info: SnapshotValue(
            value: SessionInfo(
              ref: ref,
              title: cleanTitle,
              ownership: ownership,
              project: ProjectRef(ref.host, dir),
              lineage: const SessionLineage(),
            ),
            boundary: boundary,
          ),
          execution: SnapshotValue(
            value: ExecutionState(
              kind: const OpenValue.known(ExecutionKind.idle),
            ),
            boundary: boundary,
          ),
          timeline: SnapshotCollection(
            values: page?.items ?? const <TimelineItem>[],
            boundary: boundary,
            complete: true,
          ),
          interactions: SnapshotCollection(
            values: const <InteractionRequest>[],
            boundary: boundary,
            complete: true,
          ),
          selection: SnapshotValue(value: chosen, boundary: boundary),
          plan: page?.plan == null
              ? null
              : SnapshotValue(value: page!.plan!, boundary: boundary),
          nextHistoryCursor: page?.olderCursor,
          hasMoreHistory: page?.olderCursor != null,
        ),
      );
      watch
        ..ownership = ownership
        ..externalOwner = null
        ..readOnly = false
        ..run = null
        ..runPid = null
        ..events = ClaudeEvents(
          session: ref,
          resident: () => store.peek(ref)?.timeline,
          version: version,
          rememberImage: rememberImage,
          plan: page?.plan,
        )
        ..syncedAt = now()
        ..phase = ClaudeWatchPhase.live;
      lists.add(ClaudeListChange.sessions);
      mark(ref);
      return ClaudeCreateResult(
        ref: ref,
        receipt: claudeAccepted(commandId, ref, nativeRef: sessionId),
      );
    } on Object catch (error) {
      await discardCopy();
      if (closed) {
        return ClaudeCreateResult(
          ref: source,
          receipt: claudeUnavailable(
            commandId,
            source,
            'session.fork',
            'closed',
          ),
        );
      }
      return ClaudeCreateResult(
        ref: source,
        receipt: claudeRejected(commandId, source, 'forkFailed', '$error'),
      );
    }
  }
}
