import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_net/codewalk_net.dart';
import 'package:harness_opencode/harness_opencode.dart';

import '../../shared/sessions/session_live_source.dart';
import '../../shared/sessions/session_permission_reply.dart';
import '../../shared/sessions/session_stop.dart';
import '../../shared/sessions/session_unrestricted.dart';

SessionLivePhase openCodeConnectionPhase(ConnectionKind kind) => switch (kind) {
  ConnectionKind.hydrating => SessionLivePhase.hydrating,
  ConnectionKind.live => SessionLivePhase.live,
  ConnectionKind.reconnecting => SessionLivePhase.reconnecting,
  ConnectionKind.degraded => SessionLivePhase.degraded,
  ConnectionKind.authRequired => SessionLivePhase.authRequired,
  ConnectionKind.incompatible => SessionLivePhase.incompatible,
  _ => SessionLivePhase.connecting,
};

SessionLiveFailure? openCodePhaseFailure(SessionLivePhase phase) =>
    switch (phase) {
      SessionLivePhase.degraded => SessionLiveFailure.unavailable,
      SessionLivePhase.authRequired =>
        SessionLiveFailure.authenticationRequired,
      SessionLivePhase.incompatible => SessionLiveFailure.incompatibleResponse,
      _ => null,
    };

/// Internal per-session in-flight request records owned by
/// [OpenCodeProfileSlot].
final class OpenCodeStopRequest {
  final cancellation = RequestCancellation();
  bool inFlight = true;
  bool settled = false;
  Timer? timer;
  SessionStopState state = const SessionStopState(
    phase: SessionStopPhase.requesting,
  );

  void dispose() {
    timer?.cancel();
    cancellation.cancel();
  }
}

final class OpenCodeUnrestrictedEntry {
  final cancellation = RequestCancellation();
  bool needsRead = true;

  /// The slot's epoch when the operation in flight started.
  int epoch = 0;

  /// The current live period already retried a failed automatic read.
  bool retried = false;
  SessionUnrestrictedState state = const SessionUnrestrictedState();

  void dispose() => cancellation.cancel();
}

final class OpenCodeReplyRequest {
  OpenCodeReplyRequest(this.session);

  final SessionRef session;
  final cancellation = RequestCancellation();
  bool inFlight = true;
  Timer? timer;
  SessionPermissionReplyState state = const SessionPermissionReplyState(
    phase: SessionPermissionReplyPhase.requesting,
  );

  void dispose() {
    timer?.cancel();
    cancellation.cancel();
  }
}

/// The OpenCode version a probe lets this v2 runtime use; any other outcome
/// fails the way a live session reports it.
String openCodeUsableVersion(EndpointAssessment assessment) {
  switch (assessment.status) {
    case EndpointStatus.authenticationRequired:
      throw const SessionLiveException(
        SessionLiveFailure.authenticationRequired,
      );
    case EndpointStatus.unreachable:
      throw const SessionLiveException(SessionLiveFailure.timeout);
    case EndpointStatus.cancelled:
      throw const SessionLiveException(SessionLiveFailure.cancelled);
    default:
      break;
  }
  final observed = assessment.version;
  // Other major versions and prereleases do not use this v2 runtime.
  if (observed != null && !OpenCodeCompatibility.supportsV2(observed)) {
    throw const SessionLiveException(SessionLiveFailure.incompatibleResponse);
  }
  if (!assessment.canUse || observed == null) {
    throw const SessionLiveException(SessionLiveFailure.unavailable);
  }
  return observed;
}

/// Whether a session's unrestricted state is known either way.
bool openCodeUnrestrictedDecided(SessionUnrestrictedState state) =>
    state.phase != SessionUnrestrictedPhase.unknown &&
    state.phase != SessionUnrestrictedPhase.unavailable;

/// [path], the sessions from the one that asks up to the one shown, extended
/// to the highest conversation known above them. An ancestor [parentOf] knows
/// nothing about ends it.
List<SessionRef> openCodeTreePath(
  List<SessionRef> path,
  SessionRef? Function(SessionRef) parentOf,
) {
  final whole = [...path];
  while (true) {
    final parent = parentOf(whole.last);
    if (parent == null || whole.contains(parent)) return whole;
    whole.add(parent);
  }
}

/// What the gate may trust of the rules of a session other than the watched
/// one (#495). A session this slot holds no view of is unknown. One it holds
/// is trusted only while that view is live and current and its rules were
/// read for this live period: otherwise it reports busy, so nothing is
/// answered from a word that may have changed since.
SessionUnrestrictedState openCodeTrustedRules(
  SessionLiveView? view,
  OpenCodeUnrestrictedEntry? entry,
) {
  if (view == null) return const SessionUnrestrictedState();
  final state = entry?.state ?? const SessionUnrestrictedState();
  final current = view.phase == SessionLivePhase.live && !view.stale;
  if (current &&
      entry != null &&
      !entry.needsRead &&
      state.phase != SessionUnrestrictedPhase.unknown) {
    return state;
  }
  return SessionUnrestrictedState(
    phase: state.phase,
    inEffect: state.inEffect,
    busy: true,
  );
}

/// Whether readable session rules let a request be answered without the user
/// (ADR-059, amended for #494 and #495). [shown] is the watched session, [own]
/// the one that asked and [top] the conversation at the top of its tree, null
/// when the asking session is that top.
///
/// A rule in effect answers and its absence answers nothing; nothing is
/// answered while the rules are unread or being read again. A sub-conversation
/// has no switch of its own: the top of its tree decides for it, on or off,
/// whatever the sub-conversation's own rules say or while they are read. Only
/// while the top's rules are not known (no view of it, or they cannot be
/// read) does the child's own word decide, and only rules that cannot be read
/// leave the local mode ([localAnswering]).
bool openCodeRulesAnswer({
  required SessionUnrestrictedState shown,
  required SessionUnrestrictedState own,
  required SessionUnrestrictedState? top,
  required bool localAnswering,
}) {
  if (top != null && (top.busy || openCodeUnrestrictedDecided(top))) {
    return !top.busy && top.inEffect;
  }
  if (shown.phase == SessionUnrestrictedPhase.unknown || shown.busy) {
    return false;
  }
  if (own.busy) return false;
  if (openCodeUnrestrictedDecided(own)) return own.inEffect;
  if (openCodeUnrestrictedDecided(shown)) return false;
  return localAnswering;
}

bool openCodeStateLive(SessionState? state) =>
    state?.connection.kind.known == ConnectionKind.live;

/// The view of a session whose state changed, on a stream in phase [stream].
SessionLiveView openCodeSessionView(
  SessionLiveView previous,
  SessionState state, {
  required SessionLivePhase stream,
  required String? version,
  required DateTime now,
}) {
  // A disconnect snapshot arrives before the reconnecting update.
  final live = stream == SessionLivePhase.live && openCodeStateLive(state);
  return SessionLiveView(
    session: previous.session,
    phase: previous.phase == SessionLivePhase.degraded && !live
        ? SessionLivePhase.degraded
        : stream == SessionLivePhase.live && !live
        ? SessionLivePhase.hydrating
        : stream,
    failure: live ? null : previous.failure,
    version: version,
    lastSyncedAt: live ? now : previous.lastSyncedAt,
    // Stale means it was current once; a first hydration is not.
    stale: !live && previous.lastSyncedAt != null,
    state: state,
  );
}

/// The view of a session after its connection, or the whole [stream], moved
/// to [phase]. A live stream makes no session live: each one is once its own
/// state caught up with it (#567), and one set aside stays aside until then.
SessionLiveView openCodeConnectionView(
  SessionLiveView previous,
  SessionLivePhase phase, {
  required bool stream,
  required String? version,
  required DateTime now,
}) {
  final live =
      phase == SessionLivePhase.live && openCodeStateLive(previous.state);
  final aside =
      stream &&
      !live &&
      phase == SessionLivePhase.live &&
      previous.phase == SessionLivePhase.degraded;
  return SessionLiveView(
    session: previous.session,
    phase: aside
        ? SessionLivePhase.degraded
        : phase == SessionLivePhase.live && !live
        ? SessionLivePhase.hydrating
        : phase,
    failure: aside ? previous.failure : openCodePhaseFailure(phase),
    version: version,
    lastSyncedAt: live ? now : previous.lastSyncedAt,
    stale: !live && previous.lastSyncedAt != null,
    state: previous.state,
  );
}

/// The shown session catches up first after a (re)connect (#562); only the
/// lease that asked can withdraw it.
final class OpenCodeLeasePriority {
  OpenCodeLeasePriority(this._owner);
  final OpenCodeStreamOwner? Function() _owner;
  Object? _by;

  void ask(Object lease, SessionRef session) {
    _by = lease;
    _owner()?.prioritize(session);
  }

  void withdraw(Object lease, SessionRef session) {
    if (!identical(_by, lease)) return;
    _by = null;
    _owner()?.deprioritize(session);
  }
}
