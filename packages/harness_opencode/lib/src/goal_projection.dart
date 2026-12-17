import 'package:codewalk_core/codewalk_core.dart';

import 'version_policy.dart';

/// The RPC of OpenCode's `/goal` plugin and the event it publishes on every
/// change (`packages/schema/src/goal.ts`, 2.5.1).
const openCodeGoalRpc = 'opencode.goal';
const openCodeGoalChanged = 'rpc.opencode.goal.changed';

/// The longest objective `/goal` takes, and the words it reads as commands.
const openCodeGoalObjectiveLimit = 4000;
const openCodeGoalControls = {'pause', 'resume', 'clear'};

/// What the plugin reads of [text]: trimmed, without one pair of quotes.
String openCodeGoalArgument(String text) {
  final trimmed = text.trim();
  if (trimmed.length < 2) return trimmed;
  const pairs = {'"': '"', "'": "'", '“': '”', '‘': '’'};
  return pairs[trimmed[0]] == trimmed[trimmed.length - 1]
      ? trimmed.substring(1, trimmed.length - 1).trim()
      : trimmed;
}

const _reasonLimit = 2000;

/// The actions a server that answered for its goals takes. The plugin's
/// version is the server's own, so nothing is offered before that answer.
Map<String, Capability> openCodeGoalCapabilities({required bool observed}) => {
  for (final key in GoalCapabilities.keys)
    key: Capability(
      support: const OpenValue.known(Support.native),
      verified: observed,
      reason: observed ? null : 'goalPluginUnverified',
      semantics: 'OpenCode /goal via POST /api/session/:id/command',
    ),
};

/// Whether a message is one the goal plugin wrote for the model: its first
/// instructions, a continuation or a reminder. Never user text.
bool openCodeIsGoalMessage(Object? metadata) =>
    metadata is Map && metadata['source'] == 'goal';

/// Reads one `Goal.State`; throws a [FormatException] on another shape. An
/// unknown status is kept as such, and both texts are redacted before any cut.
SessionGoal openCodeGoal(Object? value) {
  if (value is! Map<String, Object?>) throw const FormatException('goal');
  final id = value['id'];
  final objective = value['objective'];
  final status = value['status'];
  final reason = value['reason'];
  final updatedAt = value['updatedAt'];
  if (id is! String ||
      id.isEmpty ||
      id.length > 256 ||
      objective is! String ||
      status is! String ||
      status.isEmpty ||
      status.length > 64 ||
      (reason != null && reason is! String)) {
    throw const FormatException('goal');
  }
  String cut(String text, int limit) => redactCredentialSlice(text, 0, limit);
  return SessionGoal(
    id: id,
    objective: cut(objective, openCodeGoalObjectiveLimit),
    status: switch (status) {
      'active' => const OpenValue.known(GoalStatus.active),
      'paused' => const OpenValue.known(GoalStatus.paused),
      'complete' => const OpenValue.known(GoalStatus.complete),
      _ => OpenValue.unknown(status),
    },
    reason: switch (reason) {
      final String text when text.trim().isNotEmpty => cut(text, _reasonLimit),
      _ => null,
    },
    rounds: _count(value['rounds']),
    maxRounds: _count(value['maxRounds']),
    updatedAt: openCodeInstant(updatedAt),
  );
}

int? _count(Object? value) =>
    value is num && value.isFinite && value >= 0 ? value.toInt() : null;

/// A server time in epoch milliseconds; null for anything else.
DateTime? openCodeInstant(Object? value) =>
    value is num && value.isFinite && value.abs() <= 8640000000000000
    ? DateTime.fromMillisecondsSinceEpoch(value.toInt(), isUtc: true)
    : null;

/// Projects one `rpc.opencode.goal.changed` frame. The plugin is optional:
/// a frame it cannot read says nothing and never asks for a repair.
List<SessionEvent> projectOpenCodeGoalEvent(
  Object? value,
  SessionState current, {
  required String sourceVersion,
  required StreamPosition position,
  required DateTime receivedAt,
}) {
  if (value is! Map<String, Object?> ||
      value['type'] != openCodeGoalChanged ||
      !OpenCodeCompatibility.supportsV2(sourceVersion)) {
    return const [];
  }
  final data = value['data'];
  if (data is! Map<String, Object?> ||
      data['sessionID'] != current.ref.nativeId ||
      !data.containsKey('goal')) {
    return const [];
  }
  final id = value['id'];
  try {
    final goal = data['goal'];
    return [
      openCodeGoalChangedEvent(
        GoalObservation(goal == null ? null : openCodeGoal(goal)),
        current.ref,
        sourceVersion: sourceVersion,
        position: position,
        receivedAt: receivedAt,
        eventId: id is String && id.startsWith('evt_') && id.length <= 256
            ? id
            : null,
      ),
    ];
  } on FormatException {
    return const [];
  }
}

GoalChanged openCodeGoalChangedEvent(
  GoalObservation? observation,
  SessionRef ref, {
  required String sourceVersion,
  required StreamPosition position,
  required DateTime receivedAt,
  String? eventId,
}) => GoalChanged(
  meta: EventMeta(
    owner: SessionOwner(ref),
    position: position,
    receivedAt: receivedAt,
    source: SourceProvenance(
      harness: ref.harnessRef,
      version: sourceVersion,
      nativeType: eventId == null
          ? '$openCodeGoalRpc.get'
          : openCodeGoalChanged,
      nativeEventId: eventId,
      durability: const OpenValue.known(Durability.ephemeral),
    ),
  ),
  observation: observation,
);
