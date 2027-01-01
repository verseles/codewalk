import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/foundation.dart';

/// CodeWalk's permission policy for authored v2 (ADR-059). Only [allowAll]
/// answers a request by itself; every other value keeps the manual cards.
/// Unrestricted belongs to V2-047B and is never emulated here.
enum PermissionMode { ask, allowAll }

/// Where the effective value comes from; never a harness identity.
enum PermissionModeSource { session, global, defaultOn }

/// The acknowledged effective policy for one session. An unknown, unreadable or
/// unsupported policy is never emulated as a mode: [mode] stays null and
/// [reason] says why, so nothing automatic happens.
final class SessionPermissionModeState {
  const SessionPermissionModeState({this.mode, this.source}) : reason = null;
  const SessionPermissionModeState.unavailable(this.reason)
    : mode = null,
      source = null;

  final PermissionMode? mode;
  final PermissionModeSource? source;
  final String? reason;

  /// The single predicate the automatic responder may consult.
  bool get answering => mode == PermissionMode.allowAll;
}

/// The read-only policy the live slot consults. The settings store implements
/// it for the app graph; a fake implements it in tests.
abstract class PermissionModePolicy extends ChangeNotifier {
  /// False until the persisted policy has been read. Nothing automatic happens
  /// before that: a cold failure grants no standing approval authority.
  bool get loaded;

  /// The acknowledged policy for [session]; overrides win over the global
  /// default, and unknown or unreadable values stay explicit.
  SessionPermissionModeState effectiveFor(SessionRef session);

  /// Reads the policy again where another tab may have changed it since, for
  /// what is about to act on Allow all (#788); null where none can. False when
  /// it could not be read: then nothing may be approved.
  Future<bool>? refresh() => null;

  /// Each choice the user made, once it is in force: the conversation it is
  /// for, or null for the default of all. Any other change of the effective
  /// policy, such as a read or a late lineage, is none.
  Stream<SessionRef?> get choices => const Stream.empty();
}

/// The acknowledged policy plus the writes the live surface may request.
/// The automatic responder keeps reading [PermissionModePolicy] only, so a
/// wider write port never widens what the responder consults.
abstract class EditablePermissionModePolicy extends PermissionModePolicy {
  bool get hasPersistenceError;

  /// True when stored overrides cannot be read; writes are refused so the
  /// unread blob is preserved.
  bool get overridesUnreadable;
  Future<bool> setSessionMode(SessionRef session, PermissionMode mode);
  Future<bool> clearSessionMode(SessionRef session);
  Future<void> clearPersistenceError();
}

/// Knows the conversations that were set to Ask while a harness still had a
/// second switch, Unrestricted, that could be on beside it (up to #745).
abstract interface class SeparateUnrestrictedPolicy {
  bool askedBesideUnrestricted(SessionRef session);

  /// Joins the two: with Unrestricted on, the conversation becomes Allow all.
  Future<void> joinUnrestricted(SessionRef session, {required bool wasOn});
}

extension ChildPermissionModePolicy on PermissionModePolicy {
  /// The acknowledged effective policy for a child request shown in [parent].
  SessionPermissionModeState effectiveForChild({
    required SessionRef child,
    required SessionRef parent,
  }) => effectiveAlong([child, parent]);

  /// The acknowledged effective policy for a request of the first session of
  /// [path], which goes from it up to the conversation at the top of its tree
  /// (#679).
  ///
  /// Precedence (ADR-059 §8):
  /// 1. Fail-closed: if the policy is not loaded or any session is unavailable,
  ///    returns unavailable.
  /// 2. Explicit Ask floor: an explicit per-session Ask on any of them always
  ///    wins.
  /// 3. Explicit override: otherwise the per-session override nearest to the one
  ///    that asks applies.
  /// 4. Inherited mode: otherwise the top's effective mode, its global default.
  SessionPermissionModeState effectiveAlong(List<SessionRef> path) {
    if (!loaded) {
      return const SessionPermissionModeState.unavailable('loading');
    }
    final states = path.map(effectiveFor).toList();
    for (final state in states) {
      if (state.reason != null) return state;
    }
    final own = states.where(
      (state) => state.source == PermissionModeSource.session,
    );
    if (own.any((state) => state.mode == PermissionMode.ask)) {
      return const SessionPermissionModeState(
        mode: PermissionMode.ask,
        source: PermissionModeSource.session,
      );
    }
    return own.firstOrNull ?? states.last;
  }
}
