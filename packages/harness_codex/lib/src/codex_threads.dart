import 'package:codewalk_core/codewalk_core.dart';

import 'codex_items.dart';
import 'codex_json.dart';
import 'codex_media.dart';

/// The kinds of thread the app lists: the terminal's, the editors', `exec`
/// runs, every app's, and sub-agents, which lists hide and a parent shows.
const codexSourceKinds = ['cli', 'vscode', 'exec', 'appServer', 'subAgent'];

/// Codex offers one list of models without naming their provider. The one a
/// thread names is where its requests go, which the list does not follow.
const codexProvider = 'openai';

/// A `Thread` record as the session list and the conversation header read it.
SessionSummary codexSummary(
  HarnessRef harness,
  Json thread, {
  required String version,
  required DateTime readAt,
  Json? readState,
  bool archived = false,
}) {
  final id = jsonText(thread['id']);
  if (id == null) throw const FormatException('Thread without identity.');
  final updated =
      jsonSeconds(thread['recencyAt']) ?? jsonSeconds(thread['updatedAt']);
  return SessionSummary(
    info: codexInfo(harness, thread, version: version, readAt: readAt),
    execution: codexExecution(jsonObject(thread['status'])),
    updatedAt: updated,
    createdAt: jsonSeconds(thread['createdAt']),
    view: updated == null || readState == null
        ? null
        : SessionViewMarker(
            idleAt: updated,
            viewedAt: readState['firstUnread'] == null ? updated : null,
          ),
    archivedAt: archived ? updated : null,
  );
}

SessionInfo codexInfo(
  HarnessRef harness,
  Json thread, {
  required String version,
  required DateTime readAt,
}) {
  SessionRef? ref(Object? id) => switch (jsonText(id)) {
    final id? => SessionRef(harness.host, harness.harness, id),
    _ => null,
  };
  final self = ref(thread['id']);
  if (self == null) throw const FormatException('Thread without identity.');
  final parent = ref(codexParentThread(thread));
  final fork = ref(thread['forkedFromId']);
  final directory = jsonText(thread['cwd']);
  return SessionInfo(
    ref: self,
    title: codexTitle(thread),
    // The daemon holds the thread for the terminal and every other client.
    ownership: OwnershipInfo.known(
      OwnershipKind.liveShared,
      proof: OwnershipProof(
        source: 'codex.app-server/$version',
        observedAt: readAt,
      ),
    ),
    project: directory == null ? null : ProjectRef(harness.host, directory),
    lineage: SessionLineage(
      parent: parent == self ? null : parent,
      fork: fork == null || fork == self || parent != null
          ? null
          : ForkLineage(fork),
    ),
    metadata: safeValue({
      'agent': ?jsonText(thread['agentNickname']),
      'role': ?jsonText(thread['agentRole']),
      'branch': ?jsonText(jsonObject(thread['gitInfo'])?['branch']),
    }),
  );
}

/// The thread a sub-agent's [thread] works for. A list the server answers from
/// its index can leave `parentThreadId` out and name it only in the source
/// (seen on 0.173 and 0.180).
String? codexParentThread(Json thread) {
  final kind = jsonObject(jsonObject(thread['source'])?['subAgent']);
  return jsonText(thread['parentThreadId']) ??
      jsonText(jsonObject(kind?['thread_spawn'])?['parent_thread_id']);
}

/// The name the user gave it, a sub-agent's own, or how it began.
String codexTitle(Json thread) {
  final text =
      jsonText(thread['name']) ??
      (codexParentThread(thread) == null
          ? null
          : jsonText(thread['agentNickname'])) ??
      jsonText(thread['preview']) ??
      '';
  return safeText(
    sessionTitleText(text.replaceAll(RegExp(r'\s+'), ' ').trim()),
    200,
  );
}

ExecutionState? codexExecution(Json? status) {
  if (status == null) return null;
  final flags = jsonList(status['activeFlags']);
  final kind = switch (status['type']) {
    'active' when flags.contains('waitingOnApproval') =>
      ExecutionKind.waitingForApproval,
    'active' when flags.contains('waitingOnUserInput') =>
      ExecutionKind.waitingForInput,
    'active' => ExecutionKind.running,
    'idle' || 'notLoaded' || 'systemError' => ExecutionKind.idle,
    _ => null,
  };
  return kind == null ? null : ExecutionState(kind: OpenValue.known(kind));
}

/// Whether a thread with these [settings] runs without approvals and without
/// a sandbox; null when they do not tell.
bool? codexFullAccess(Json? settings) {
  final policy = settings?['approvalPolicy'];
  if (policy == null) return null;
  if (policy != 'never') return false;
  final sandbox =
      jsonObject(settings?['sandboxPolicy']) ??
      jsonObject(settings?['sandbox']);
  final type = sandbox?['type'];
  return type == null ? null : type == 'dangerFullAccess';
}

/// The settings a thread runs with. Plan is a mode of Codex, not an agent.
Selection codexSelection(Json settings) => Selection(
  modelId: jsonText(settings['model']),
  modelProviderId: settings['model'] == null ? null : codexProvider,
  modelVariant:
      jsonText(settings['effort']) ?? jsonText(settings['reasoningEffort']),
  modeId: jsonText(jsonObject(settings['collaborationMode'])?['mode']),
);

/// The goal of a thread. Codex gives it no id of its own; a thread has one at
/// a time, told apart by when it was set.
SessionGoal? codexGoal(Object? value) {
  final goal = jsonObject(value);
  final thread = jsonText(goal?['threadId']);
  if (goal == null || thread == null) return null;
  final status = jsonText(goal['status']) ?? 'unknown';
  return SessionGoal(
    id: '$thread@${jsonInt(goal['createdAt']) ?? 0}',
    objective: safeText(
      goal['objective'] is String ? goal['objective']! as String : '',
      4000,
    ),
    status: switch (status) {
      'active' => const OpenValue.known(GoalStatus.active),
      'paused' => const OpenValue.known(GoalStatus.paused),
      'blocked' => const OpenValue.known(GoalStatus.blocked),
      'usageLimited' ||
      'budgetLimited' => const OpenValue.known(GoalStatus.limited),
      'complete' => const OpenValue.known(GoalStatus.complete),
      _ => OpenValue.unknown(safeText(status, 200)),
    },
    updatedAt: jsonSeconds(goal['updatedAt']),
  );
}

/// What one thread used so far and how full its context is.
UsageObservation? codexUsage(
  SessionRef session,
  Object? value, {
  required SourceProvenance source,
  required DateTime observedAt,
  String? modelId,
}) {
  final usage = jsonObject(value);
  final total = jsonObject(usage?['total']);
  if (usage == null || total == null) return null;
  final last = jsonObject(usage['last']);
  return UsageObservation(
    id: 'thread-usage',
    owner: SessionOwner(session),
    scope: const OpenValue.known(UsageScope.session),
    source: const OpenValue.known(UsageSource.native),
    observedAt: observedAt,
    tokens: codexTokens(total),
    context: ContextMeter(
      used: jsonCount(last?['totalTokens']),
      limit: jsonCount(usage['modelContextWindow']),
      measurement: const OpenValue.known(ContextMeasurement.measured),
      modelId: modelId,
      tokens: last == null ? null : codexTokens(last),
    ),
    cumulative: true,
    aggregationKey: 'thread',
    provenance: source,
  );
}

/// Codex counts the cached part inside the input and the reasoning inside the
/// output; the canonical parts never overlap.
TokenBreakdown codexTokens(Json usage) {
  int? minus(int? whole, int? part) =>
      whole == null ? null : (whole - (part ?? 0)).clamp(0, whole);
  final cached = jsonCount(usage['cachedInputTokens']);
  final written = jsonCount(usage['cacheWriteInputTokens']);
  final reasoning = jsonCount(usage['reasoningOutputTokens']);
  return TokenBreakdown(
    input: minus(minus(jsonCount(usage['inputTokens']), cached), written),
    output: minus(jsonCount(usage['outputTokens']), reasoning),
    reasoning: reasoning,
    cacheRead: cached,
    cacheWrite: written,
  );
}

/// The steps of `update_plan`, a whole level-set each time.
PlanSnapshot codexPlan(
  SessionRef session,
  Json params, {
  required SourceProvenance source,
  required DateTime at,
}) {
  final turn = jsonText(params['turnId']) ?? 'unknown';
  // Later than anything the user wrote before it, also in the middle of the
  // turn: user messages carry a time-ordered id in the same place.
  final stamp = at.millisecondsSinceEpoch.toRadixString(16).padLeft(12, '0');
  final key = '${stamp.substring(0, 8)}-${stamp.substring(8)}-7fff';
  var index = 0;
  return PlanSnapshot(
    owner: SessionOwner(session),
    source: source,
    anchor: MessageAnchor(
      message: MessageRef('$turn#plan'),
      orderKey: '$turn|$key',
    ),
    entries: [
      for (final step in jsonObjects(params['plan']))
        PlanEntry(
          id: 'step-${index++}',
          title: safeText(jsonText(step['step']) ?? '', 2000),
          status: OpenValue.known(switch (step['status']) {
            'pending' => PlanStatus.pending,
            'inProgress' => PlanStatus.inProgress,
            'completed' => PlanStatus.completed,
            _ => PlanStatus.unknown,
          }),
        ),
    ],
  );
}

/// The messages still waiting in the thread's queue.
List<PendingInput> codexQueue(Object? data) => [
  for (final entry in jsonObjects(data))
    if (jsonText(entry['id']) case final id?)
      PendingInput(
        id: codexUserItemId(id, jsonText(entry['clientUserMessageId'])),
        text: safeText(codexInputText(jsonObjects(entry['input'])), 64 * 1024),
        delivery: const OpenValue.known(Delivery.queue),
      ),
];
