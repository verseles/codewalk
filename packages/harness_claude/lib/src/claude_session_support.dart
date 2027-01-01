import 'dart:convert';

import 'package:codewalk_core/codewalk_core.dart';

import 'claude_initialize.dart';
import 'claude_interactions.dart' show claudeGrant;
import 'claude_items.dart' show claudePlanRefused;
import 'claude_json.dart';
import 'claude_paths.dart';
import 'claude_protocol.dart';
import 'claude_runs.dart';
import 'claude_scripts.dart';

const idleTailBytes = 262144;

/// The title a Claude Code session shows until its transcript or the session
/// list names it.
const claudeUntitledSessionTitle = 'Claude Code';

/// Whether [objective] is a word `/goal` reserves (`clear`, `pause` or
/// `resume`, in any case) instead of an objective.
bool claudeGoalSubcommand(String objective) =>
    const {'clear', 'pause', 'resume'}.contains(objective.trim().toLowerCase());

/// Something a Claude Code session list shows changed.
enum ClaudeListChange {
  /// A session appeared, went away or changed its title.
  sessions,

  /// A run started, ended or was stopped.
  runs,

  /// A session started or stopped working, or waits for the user.
  activity,
}

enum ClaudeWatchPhase {
  /// The server is not connected.
  offline,
  reading,
  live,

  /// It answered the read with nothing usable.
  failed,
}

/// One process `claude agents --json --all` reports for a session.
///
/// Background agents omit `pid` and report `id`/`state` instead.
final class ClaudeAgent {
  const ClaudeAgent({
    this.pid,
    this.sessionId,
    this.cwd,
    this.status,
    this.kind,
    this.name,
  });

  static ClaudeAgent? fromJson(ClaudeJson json) {
    final hasPid = json.containsKey('pid');
    final pid = json['pid'];
    if (hasPid && (pid is! int || pid <= 0)) return null;
    final name = nonempty(json['name'] ?? json['title']);
    return ClaudeAgent(
      pid: hasPid ? pid as int : null,
      sessionId: nonempty(json['sessionId'] ?? json['session_id']),
      cwd: switch (nonempty(json['cwd'])) {
        final cwd? => claudeShownPath(cwd),
        null => null,
      },
      status: nonempty(json['status'] ?? json['state']),
      kind: nonempty(json['kind']),
      // It is shown as the session's title.
      name: name == null
          ? null
          : nonempty(safeText(sessionTitleText(name), 200)),
    );
  }

  final int? pid;
  final String? sessionId;
  final String? cwd;
  final String? status;
  final String? kind;
  final String? name;
}

/// A process CodeWalk did not start that holds a session.
final class ClaudeExternalOwner {
  const ClaudeExternalOwner({
    this.pid,
    this.sessionId,
    this.cwd,
    this.status,
    this.kind,
    this.name,
  });

  final int? pid;
  final String? sessionId;
  final String? cwd;
  final String? status;
  final String? kind;
  final String? name;

  String get reason {
    final where = cwd == null ? '' : ' in ${cwd!}';
    final pid = this.pid;
    if (pid == null) {
      return 'Another Claude Code process is using this session$where';
    }
    return 'Another Claude Code process (pid $pid) is using this session$where';
  }
}

/// What a sweep of idle runs stopped and pruned.
final class ClaudeSweepResult {
  const ClaudeSweepResult({required this.stoppedRunIds, required this.pruned});

  final List<String> stoppedRunIds;
  final List<String> pruned;
}

/// Result of reading a run's state: known (alive or dead) or unknown when
/// the read failed or timed out.
final class ClaudeRunStatus {
  const ClaudeRunStatus.known(ClaudeRunState this.state) : known = true;
  const ClaudeRunStatus.unknown() : state = null, known = false;

  final ClaudeRunState? state;
  final bool known;

  bool get alive => known && state != null && state!.alive;
  bool get dead => known && state != null && !state!.alive;
}

/// Result of creating a new Claude Code session.
final class ClaudeCreateResult {
  const ClaudeCreateResult({
    required this.ref,
    required this.receipt,
    this.project,
  });

  final SessionRef ref;
  final CommandReceipt receipt;
  final ProjectRef? project;
}

List<ClaudeAgent> claudeParseAgents(String text) {
  final trimmed = text.trim();
  if (trimmed.isEmpty) {
    throw const FormatException('agents returned nothing');
  }
  final decoded = jsonDecode(trimmed);
  if (decoded is! List) {
    throw const FormatException('agents returned a non-list');
  }
  final agents = <ClaudeAgent>[];
  for (final entry in decoded) {
    if (entry is! Map) {
      throw const FormatException('agents returned a non-object element');
    }
    final json = Map<String, Object?>.from(entry);
    final sessionId = json['sessionId'];
    final altId = json['session_id'];
    if (sessionId != null && sessionId is! String) {
      throw const FormatException('agents returned a non-string session id');
    }
    if (altId != null && altId is! String) {
      throw const FormatException('agents returned a non-string session id');
    }
    final id = nonempty(sessionId) ?? nonempty(altId);
    if (id == null) {
      throw const FormatException(
        'agents returned an entry without a session id',
      );
    }
    final agent = ClaudeAgent.fromJson({...json, 'sessionId': id});
    if (agent == null) {
      throw const FormatException(
        'agents returned an entry without a valid pid',
      );
    }
    agents.add(agent);
  }
  return agents;
}

Set<int> claudeOwnPids(
  SessionRef ref,
  List<ClaudeRunInfo> infos, {
  int? watchRunPid,
  bool hasRun = false,
}) {
  final pids = <int>{};
  for (final info in infos) {
    if (!info.alive || info.sessionId != ref.nativeId) continue;
    final meta = info.meta;
    if (meta == null ||
        meta.sessionId != ref.nativeId ||
        meta.runId != info.runId) {
      continue;
    }
    if (meta.pid != null) pids.add(meta.pid!);
  }
  if (hasRun && watchRunPid != null) pids.add(watchRunPid);
  return pids;
}

ClaudeExternalOwner? claudeExternalOwner(
  SessionRef ref,
  List<ClaudeAgent> agents,
  Set<int> ownPids,
) {
  for (final agent in agents) {
    if (agent.sessionId != ref.nativeId) continue;
    final pid = agent.pid;
    // A pid-less agent (Claude Code background agent) can never be our run:
    // it holds the session externally.
    if (pid != null && ownPids.contains(pid)) continue;
    return ClaudeExternalOwner(
      pid: pid,
      sessionId: agent.sessionId,
      cwd: agent.cwd,
      status: agent.status,
      kind: agent.kind,
      name: agent.name,
    );
  }
  return null;
}

ClaudeRunInfo? claudeFindLiveRunInfo(
  SessionRef ref,
  List<ClaudeRunInfo> infos,
) {
  for (final info in infos) {
    if (!info.alive || info.sessionId != ref.nativeId) continue;
    final meta = info.meta;
    if (meta == null ||
        meta.sessionId != ref.nativeId ||
        meta.runId != info.runId) {
      continue;
    }
    return info;
  }
  return null;
}

OwnershipInfo claudeOwnership({
  required DateTime now,
  ClaudeExternalOwner? external,
  required bool ownLive,
  String? runId,
}) {
  if (external != null) {
    return OwnershipInfo.known(
      OwnershipKind.runningElsewhere,
      proof: OwnershipProof(
        source: 'claude-agents',
        observedAt: now,
        reference: external.pid?.toString() ?? external.kind ?? 'external',
      ),
    );
  }
  return OwnershipInfo.known(
    ownLive ? OwnershipKind.liveShared : OwnershipKind.savedHistory,
    proof: OwnershipProof(
      source: ownLive ? 'claude-runs' : 'claude-history',
      observedAt: now,
      reference: runId,
    ),
  );
}

String? claudeAnswerLine(
  PermissionRequest request,
  InteractionResponse? response,
) {
  final id = request.requestId;
  if (response == null) return null;
  if (request.elicitation case final form?) {
    return switch (response) {
      FormResponse(:final answers) when form.validate(answers).isEmpty =>
        elicitationLine(
          id,
          'accept',
          content: request.request['mode'] == 'url'
              ? null
              : mcpFormContent(form, answers),
        ),
      ApprovalResponse(choiceId: 'deny') => elicitationLine(id, 'decline'),
      _ => null,
    };
  }
  if (request.toolName == 'AskUserQuestion') {
    if (response is FormResponse) {
      return answerQuestionLine(id, request.input, response.answers.toJson());
    }
    if (response is ApprovalResponse) {
      if (response.choiceId == 'allow') return allowLine(id, request.input);
      return denyLine(id, response.note ?? 'Declined');
    }
    return null;
  }
  if (response is ApprovalResponse) {
    final deny = response.choiceId == 'deny';
    final grant = claudeGrant(request, response.choiceId);
    if (!deny && grant == null) return null;
    if (request.toolName == 'ExitPlanMode' && deny) {
      return denyLine(id, response.note ?? claudePlanRefused);
    }
    if (!deny) {
      return allowLine(
        id,
        request.input,
        permissions: grant!.isEmpty ? null : grant,
      );
    }
    if (response.note != null && response.note!.isNotEmpty) {
      return denyLine(id, response.note!);
    }
    return denyLine(id, 'Denied');
  }
  if (response is FormResponse && request.toolName == 'ExitPlanMode') {
    return allowLine(id, request.input);
  }
  return null;
}

bool claudeIsIdleTail(String tail, int outSize, int tailBytes) {
  if (tail.isEmpty) return false;
  final lines = const LineSplitter().convert(tail);
  var start = 0;
  if (outSize > tailBytes && lines.isNotEmpty) start = 1;
  var lastIdle = false;
  final queued = <String>{};
  final open = <String>{};
  for (var index = start; index < lines.length; index++) {
    final line = lines[index].trim();
    if (line.isEmpty) continue;
    final frame = ClaudeFrame.parse(line);
    if (frame is ControlAnswer) {
      if (!frame.answersRequest) {
        // Answers to usage, model, mode and initialize requests do not make
        // an idle run busy.
        continue;
      }
    } else if (frame is Unknown && frame.type == 'control_request') {
      continue;
    }
    if (frame is CommandLifecycle) {
      switch (frame.state) {
        case 'queued':
          queued.add(frame.commandUuid);
        case 'started' || 'completed' || 'cancelled':
          queued.remove(frame.commandUuid);
      }
      lastIdle = frame.state == 'completed' || frame.state == 'cancelled';
    } else if (frame is Result) {
      lastIdle = true;
    } else {
      lastIdle = false;
    }
    if (frame is PermissionRequest) {
      open.add(frame.requestId);
    } else if (frame is ControlCancel) {
      open.remove(frame.requestId);
    } else if (frame is ControlAnswer) {
      if (frame.answersRequest) {
        open.remove(frame.requestId);
      }
    }
  }
  return lastIdle && queued.isEmpty && open.isEmpty;
}

Selection claudeNormalizeSelection(Selection? selection) {
  if (selection == null) {
    return const Selection(permissionMode: 'default');
  }
  return Selection(
    permissionMode: selection.permissionMode ?? 'default',
    modelId: selection.modelId,
    modelProviderId: selection.modelProviderId,
    modelVariant: selection.modelVariant,
    agentId: selection.agentId,
    effort: selection.effort,
    modeId: selection.modeId,
    metadata: selection.metadata,
  );
}

Selection claudeWithSelection(
  Selection now, {
  String? permissionMode,
  String? modelId,
  String? effort,
  bool clearEffort = false,
  String? agentId,
}) => Selection(
  permissionMode: permissionMode ?? now.permissionMode,
  modelId: modelId ?? now.modelId,
  modelProviderId: now.modelProviderId,
  modelVariant: now.modelVariant,
  agentId: agentId ?? now.agentId,
  effort: clearEffort ? null : effort ?? now.effort,
  modeId: now.modeId,
  metadata: now.metadata,
);

bool claudeSameSelection(Selection a, Selection b) =>
    a.permissionMode == b.permissionMode &&
    a.modelId == b.modelId &&
    a.agentId == b.agentId &&
    a.effort == b.effort &&
    a.modeId == b.modeId;

String? claudeValidateLaunchSelection(Selection selection) {
  final mode = selection.permissionMode ?? 'default';
  if (!claudeLaunchModes.contains(mode)) {
    return 'The permission mode is not offered';
  }
  if (selection.modelId != null && !isClaudeLaunchToken(selection.modelId!)) {
    return 'The model is not allowed at launch';
  }
  if (selection.effort != null &&
      !claudeLaunchEfforts.contains(selection.effort)) {
    return 'The effort level is not offered at launch';
  }
  if (selection.agentId != null && !isClaudeLaunchToken(selection.agentId!)) {
    return 'The agent is not allowed at launch';
  }
  return null;
}

String? claudeLaunchModel(String? model) {
  if (model == null || model.isEmpty) return null;
  return isClaudeLaunchToken(model) ? model : null;
}

bool claudeModelOffered(String model) => isClaudeLaunchToken(model);

/// The entry of [catalog] that [id] names: its own value, or the full id a run
/// reports for it, preferring a named model over the account's default. No
/// [id] is that default.
ClaudeModel? claudeCatalogModel(ClaudeInitialize? catalog, String? id) {
  final models = catalog?.models ?? const <ClaudeModel>[];
  final byValue = models.where((entry) => entry.value == (id ?? 'default'));
  if (id == null || byValue.isNotEmpty) return byValue.firstOrNull;
  final byId = models.where((entry) => entry.resolvedModel == id);
  final found =
      byId.where((entry) => entry.value != 'default').firstOrNull ??
      byId.firstOrNull;
  // `opus[1m]` is that model with a larger context.
  final size = id.indexOf('[');
  return found == null && size > 0 && id.endsWith(']')
      ? claudeCatalogModel(catalog, id.substring(0, size))
      : found;
}

bool claudeModelSupportsAuto(Selection selection, ClaudeInitialize? catalog) {
  if (catalog == null || catalog.models.isEmpty) return false;
  return claudeCatalogModel(catalog, selection.modelId)?.supportsAutoMode ==
      true;
}

String claudeDefaultPermissionMode(
  Selection selection,
  ClaudeInitialize? catalog,
) => claudeModelSupportsAuto(selection, catalog) ? 'auto' : 'default';

bool claudeEffortOffered(
  Selection selection,
  ClaudeInitialize? catalog,
  String effort,
) {
  final modelId = selection.modelId;
  final chosen = claudeCatalogModel(catalog, modelId);
  if (catalog != null) {
    for (final model in catalog.models) {
      if (modelId != null && model != chosen) continue;
      if (model.supportedEffortLevels.isNotEmpty) {
        return model.supportedEffortLevels.contains(effort);
      }
    }
  }
  return claudeLaunchEfforts.contains(effort);
}

bool claudeAgentOffered(ClaudeInitialize? catalog, String agent) {
  if (!isClaudeLaunchToken(agent)) return false;
  if (catalog != null && catalog.agents.isNotEmpty) {
    return catalog.agents.any((entry) => entry.name == agent);
  }
  return true;
}

CommandReceipt claudeAccepted(
  CommandId id,
  SessionRef ref, {
  String? nativeRef,
}) => CommandReceipt.accepted(
  id: id,
  owner: SessionOwner(ref),
  nativeRef: nativeRef,
);

CommandReceipt claudeRejected(
  CommandId id,
  SessionRef ref,
  String rawType,
  String message,
) => CommandReceipt.rejected(
  id: id,
  owner: SessionOwner(ref),
  error: ErrorInfo(
    kind: const OpenValue.known(ErrorKind.protocol),
    rawType: rawType,
    rawMessage: message,
  ),
);

CommandReceipt claudeUnavailable(
  CommandId id,
  SessionRef ref,
  String capability,
  String reason,
) => CommandReceipt.unavailable(
  id: id,
  owner: SessionOwner(ref),
  unavailable: CapabilityUnavailable(capability, reason: reason),
);

CommandReceipt claudeUncertain(CommandId id, SessionRef ref, String reason) =>
    CommandReceipt.uncertain(id: id, owner: SessionOwner(ref), reason: reason);

CommandReceipt claudeSendReceipt(
  CommandId id,
  SessionRef ref,
  ClaudeSendOutcome outcome, {
  String? nativeRef,
}) {
  switch (outcome) {
    case ClaudeSendOutcome.written:
      return claudeAccepted(id, ref, nativeRef: nativeRef);
    case ClaudeSendOutcome.alreadyAnswered:
      return claudeRejected(
        id,
        ref,
        'AlreadyAnswered',
        'This request was already answered',
      );
    case ClaudeSendOutcome.rejected:
      return claudeRejected(id, ref, 'writeRejected', 'The line was refused');
    case ClaudeSendOutcome.dead:
      return claudeUnavailable(id, ref, 'session.live', 'runDead');
    case ClaudeSendOutcome.uncertain:
      return claudeUncertain(id, ref, 'channelDropped');
  }
}

/// A UUID derived deterministically from a canonical [CommandId].
String claudeMessageUuid(CommandId id) {
  final text = id.value;
  var a = 0x811c9dc5;
  var b = 0x9e3779b9;
  var c = 0x85ebca6b;
  var d = 0xc2b2ae35;
  for (final unit in text.codeUnits) {
    a = ((a ^ unit) * 0x01000193) & 0xffffffff;
    b = ((b + unit) * 0x7feb352d) & 0xffffffff;
    c = ((c ^ unit) * 0x846ca68b) & 0xffffffff;
    d = ((d + unit) * 0x27d4eb2f) & 0xffffffff;
  }
  a = ((a ^ (a >>> 16)) * 0x45d9f3b) & 0xffffffff;
  b = ((b ^ (b >>> 15)) * 0x2c1b3c6d) & 0xffffffff;
  c = ((c ^ (c >>> 16)) * 0x297a2d39) & 0xffffffff;
  d = ((d ^ (d >>> 15)) * 0x85ebca6b) & 0xffffffff;
  final bytes = <int>[
    (a >>> 24) & 0xff,
    (a >>> 16) & 0xff,
    (a >>> 8) & 0xff,
    a & 0xff,
    (b >>> 24) & 0xff,
    (b >>> 16) & 0xff,
    (b >>> 8) & 0xff,
    b & 0xff,
    (c >>> 24) & 0xff,
    (c >>> 16) & 0xff,
    (c >>> 8) & 0xff,
    c & 0xff,
    (d >>> 24) & 0xff,
    (d >>> 16) & 0xff,
    (d >>> 8) & 0xff,
    d & 0xff,
  ];
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  String hex(int from, int to) => [
    for (var index = from; index < to; index++)
      bytes[index].toRadixString(16).padLeft(2, '0'),
  ].join();
  return '${hex(0, 4)}-${hex(4, 6)}-${hex(6, 8)}-${hex(8, 10)}-${hex(10, 16)}';
}
