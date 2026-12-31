import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';

import 'claude_runs.dart';
import 'claude_session_core.dart';
import 'claude_session_engine.dart';
import 'claude_session_observed.dart';
import 'claude_session_support.dart';

/// When an owner read started: its epoch among reads and the run epoch.
typedef ClaudeOwnerClaim = ({int epoch, int runs});

/// The agents and our runs, each null when its listing failed.
typedef ClaudeOwnerListings = (List<ClaudeAgent>?, List<ClaudeRunInfo>?);

const claudeOwnerReadTimeout = Duration(seconds: 20);

/// What the listings say of a conversation [run] was just created for.
ClaudeOwnerListings claudeLaunchedListings(ClaudeRun run) => (
  const [],
  [
    ClaudeRunInfo(
      dir: run.runDir,
      sessionId: run.sessionId,
      runId: run.runId,
      meta: ClaudeMeta(
        pid: run.pid,
        bootId: run.bootId ?? '',
        sessionId: run.sessionId,
        runId: run.runId,
        started: '',
        mode: run.permissionMode ?? '',
      ),
      alive: true,
      outSize: 0,
    ),
  ],
);

/// Reads repeated because the run changed under them, per request.
const _maxOwnerRereads = 2;

/// Reads of who holds a session: `claude agents` and our run listing,
/// ordered by when they started, so an older listing never overrides a newer
/// observation or a run placed after it began.
extension ClaudeSessionOwners on ClaudeSessionEngine {
  Future<ClaudeOwnerListings> ownershipListings() async {
    Future<T?> read<T>(Future<T> Function() operation) async {
      try {
        return await operation();
      } on Object {
        return null;
      }
    }

    return await (
      read(() async => claudeParseAgents(await runs.agents(claudePath))),
      read(() => runs.listRuns(timeout: claudeOwnerReadTimeout)),
    ).wait;
  }

  /// Starts an owner read of [watch]: its place among reads and the run it
  /// sees.
  ClaudeOwnerClaim claimOwnerRead(ClaudeWatch watch) =>
      (epoch: ++watch.ownerEpoch, runs: watch.runEpoch);

  bool _ownersBlock(ClaudeWatch watch) =>
      watch.readOnly || watch.ownershipUnknown;

  /// The process other than our runs that holds [ref], per [listings].
  ClaudeExternalOwner? externalOwnerIn(
    SessionRef ref,
    ClaudeWatch watch,
    ClaudeOwnerListings listings,
  ) {
    final (agents, infos) = listings;
    if (agents == null || infos == null) return null;
    final ownPids = claudeOwnPids(
      ref,
      infos,
      watchRunPid: watch.runPid,
      hasRun: watch.run != null,
    );
    return claudeExternalOwner(ref, agents, ownPids);
  }

  /// Whether a launch is running, so a listing that shows [external] must be
  /// dropped; the launch reads the owners again when its script returns.
  bool dropDuringLaunch(ClaudeWatch watch, ClaudeExternalOwner? external) {
    if (!watch.launching) return false;
    watch.ownerReadDropped = true;
    if (external != null) watch.ownerSeenInLaunch = true;
    return true;
  }

  /// Reads [ref]'s owners and applies them; returns true when the session is
  /// read-only or its owners are unknown. [keepUnknown] keeps the previous
  /// ownershipUnknown when a background read fails.
  Future<bool> refreshOwnershipFor(
    SessionRef ref,
    ClaudeWatch watch, {
    bool adopt = true,
    bool keepUnknown = false,
  }) async {
    for (var read = 0; read <= _maxOwnerRereads; read++) {
      if (!isCurrentWatch(ref, watch)) return true;
      final blocked = await applyOwners(
        ref,
        watch,
        claimOwnerRead(watch),
        await ownershipListings(),
        adopt: adopt,
        keepUnknown: keepUnknown,
      );
      if (blocked != null) return blocked;
    }
    // The run keeps changing: refuse for now and let the background settle it.
    scheduleOwnershipRefresh(ref, watch);
    return true;
  }

  /// Applies [listings], read under [claim]. Returns whether the session is
  /// blocked, or null when its run changed meanwhile and the owners have to
  /// be read again. Never waits for a launch.
  Future<bool?> applyOwners(
    SessionRef ref,
    ClaudeWatch watch,
    ClaudeOwnerClaim claim,
    ClaudeOwnerListings listings, {
    bool adopt = true,
    bool keepUnknown = false,
  }) async {
    if (!isCurrentWatch(ref, watch)) return true;
    final (found, runInfos) = listings;
    final external = externalOwnerIn(ref, watch, listings);
    if (dropDuringLaunch(watch, external)) {
      return external != null || _ownersBlock(watch);
    }
    // A newer read already applied: its state stands.
    if (claim.epoch < watch.appliedOwnerEpoch) return _ownersBlock(watch);
    if (claim.runs != watch.runEpoch) return null;
    if (found == null || runInfos == null) {
      if (keepUnknown) return true;
      watch
        ..appliedOwnerEpoch = claim.epoch
        ..ownershipUnknown = true;
      return true;
    }
    watch.appliedOwnerEpoch = claim.epoch;
    final hadExternal = watch.externalOwner != null;
    final wasUnknown = watch.ownershipUnknown;
    watch
      ..ownershipUnknown = false
      ..externalOwner = external;
    if (external != null) {
      watch.readOnly = true;
      final ownership = claudeOwnership(
        now: now(),
        external: external,
        ownLive: watch.run != null,
        runId: watch.run?.runId,
      );
      setOwnership(ref, watch, ownership);
      if (watch.attached || watch.run != null) {
        resolveOpenInteractions(ref, watch, 'external.owner');
        watch
          ..run = null
          ..runPid = null
          ..cursor = null
          ..catchupBoundary = null
          ..attached = false
          ..refusals.clear()
          ..requests.clear();
        cancelStop(watch);
        failPendingControls(watch);
        await detach(ref, watch);
        mark(ref);
      }
      return true;
    }
    watch.readOnly = watch.isSubagent;
    if (watch.isSubagent) return true;
    if (adopt && watch.run == null && !watch.resyncing) {
      final info = claudeFindLiveRunInfo(ref, runInfos);
      if (info != null) {
        await adoptLiveRun(ref, watch, infos: runInfos);
        if (!isCurrentWatch(ref, watch)) return true;
        // Adopting took a while: a newer read or a launch may decide now.
        if (watch.appliedOwnerEpoch != claim.epoch ||
            watch.readOnly ||
            watch.launching) {
          return _ownersBlock(watch);
        }
      }
    }
    final ownLive = watch.run != null;
    final ownership = claudeOwnership(
      now: now(),
      external: null,
      ownLive: ownLive,
      runId: watch.run?.runId,
    );
    setOwnership(ref, watch, ownership);
    if (hadExternal && watch.run == null && !watch.resyncing) {
      scheduleResync(ref, watch, 'owner-ended');
    }
    if (wasUnknown &&
        watch.run != null &&
        !watch.attached &&
        !watch.reattachPending &&
        !watch.resyncing) {
      await startFollower(ref, watch, watch.run!, cursor: watch.cursor);
    }
    return false;
  }
}
